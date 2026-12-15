import Darwin
import FlashNoteCore
import Foundation
import os

/// App 内置 Unix Domain Socket 服务端（仅监听本机 0600 Socket，双向校验 getpeereid，绝不暴露私密区）
final class IPCServer: Sendable {
    typealias RequestHandler = @Sendable (IPCRequest) async -> IPCResponse

    private struct State: Sendable {
        var listenFD: Int32 = -1
        var socketDev: dev_t = 0
        var socketIno: ino_t = 0
        var hasSocketIdentity = false
        var isStopping = false
        var activeConnections = 0
        var drainWaiters: [CheckedContinuation<Void, Never>] = []
    }

    private let paths: FlashNotePaths
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let acceptQueue = DispatchQueue(label: "com.aurora.flashnote.ipc.accept", qos: .userInitiated)
    private let workerQueue = DispatchQueue(label: "com.aurora.flashnote.ipc.worker", qos: .userInitiated, attributes: .concurrent)
    private let sourceHolder = OSAllocatedUnfairLock<DispatchSourceRead?>(initialState: nil)
    private let maxConcurrentConnections = 16
    private let ioTimeoutSeconds: Double = 3.0

    init(paths: FlashNotePaths) {
        self.paths = paths
    }

    /// 必须在已取得 .instance.lock 排他锁后调用：安全清理 stale socket，创建非阻塞监听 FD 并 bind/chmod 0600/listen
    func prepareAndBind() throws {
        try paths.ensureBaseDirectory()
        let pathBytes = try paths.validatedSocketPathBytes()
        let socketPath = paths.socketURL.path

        try removeStaleSocketIfPresent(at: socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw FlashNoteError.ipcProtocolError("创建监听 Unix Socket 失败（errno=\(errno)）")
        }

        var bound = false
        defer {
            if !bound {
                _ = close(fd)
            }
        }

        let fdFlags = fcntl(fd, F_GETFD)
        if fdFlags >= 0 {
            _ = fcntl(fd, F_SETFD, fdFlags | FD_CLOEXEC)
        }
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let statusFlags = fcntl(fd, F_GETFL)
        if statusFlags >= 0 {
            _ = fcntl(fd, F_SETFL, statusFlags | O_NONBLOCK)
        }

        var (addr, addrLen) = SocketTransport.makeUnixAddress(pathBytes: pathBytes)
        let bindResult: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, addrLen)
            }
        }
        guard bindResult == 0 else {
            throw FlashNoteError.ipcProtocolError("绑定 Unix Socket 失败：\(socketPath)（errno=\(errno)）")
        }

        guard chmod(socketPath, 0o600) == 0 else {
            _ = unlink(socketPath)
            throw FlashNoteError.ipcPermissionDenied("设置 Unix Socket 权限 0600 失败（errno=\(errno)）")
        }

        guard listen(fd, 16) == 0 else {
            _ = unlink(socketPath)
            throw FlashNoteError.ipcProtocolError("监听 Unix Socket 失败（errno=\(errno)）")
        }

        var st = stat()
        guard lstat(socketPath, &st) == 0 else {
            _ = unlink(socketPath)
            throw FlashNoteError.ipcProtocolError("读取已绑定 Socket 属性失败（errno=\(errno)）")
        }

        let socketDev = st.st_dev
        let socketIno = st.st_ino
        bound = true
        state.withLock { s in
            s.listenFD = fd
            s.socketDev = socketDev
            s.socketIno = socketIno
            s.hasSocketIdentity = true
            s.isStopping = false
        }
    }

    /// 在 AppStore 完成初始数据加载后开始接收连接（使用 DispatchSourceRead 非阻塞监听，cancelHandler 安全关 FD）
    func startAccepting(handler: @escaping RequestHandler) {
        let listenFD = state.withLock { $0.listenFD }
        guard listenFD >= 0 else { return }

        let source = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: acceptQueue)
        source.setEventHandler { [weak self] in
            self?.drainAcceptLoop(listenFD: listenFD, handler: handler)
        }
        source.setCancelHandler { [weak self] in
            _ = close(listenFD)
            self?.state.withLock { s in
                if s.listenFD == listenFD {
                    s.listenFD = -1
                }
            }
        }
        sourceHolder.withLock { $0 = source }
        source.resume()
    }

    /// 优雅停止：停止接受新请求 -> cancel DispatchSource 关闭监听 FD -> 异步等待在途连接结束 -> 核对 dev/ino 后删除本实例 Socket
    func stopAndDrain(timeoutSeconds: Double = 5.0) async {
        state.withLock { $0.isStopping = true }

        let source = sourceHolder.withLock { current -> DispatchSourceRead? in
            let prev = current
            current = nil
            return prev
        }
        if let source {
            source.cancel()
        } else {
            let orphanFD = state.withLock { s -> Int32 in
                let fd = s.listenFD
                s.listenFD = -1
                return fd
            }
            if orphanFD >= 0 {
                _ = close(orphanFD)
            }
        }

        await waitForConnectionsToDrain(timeoutSeconds: timeoutSeconds)
        unlinkOwnedSocketIfMatches()
    }

    /// 兜底同步清理（仅用于未能走 applicationShouldTerminate 的异常退出路径）
    func cleanupSocketSync() {
        state.withLock { $0.isStopping = true }
        let source = sourceHolder.withLock { current -> DispatchSourceRead? in
            let prev = current
            current = nil
            return prev
        }
        source?.cancel()
        unlinkOwnedSocketIfMatches()
    }

    // MARK: - Accept & Connection Handling

    private func drainAcceptLoop(listenFD: Int32, handler: @escaping RequestHandler) {
        while true {
            let stopping = state.withLock { $0.isStopping }
            if stopping { return }

            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK { return }
                return
            }

            let admitted = state.withLock { s -> Bool in
                if s.isStopping || s.activeConnections >= maxConcurrentConnections {
                    return false
                }
                s.activeConnections += 1
                return true
            }

            guard admitted else {
                // 超过并发上限或正在退出：仅当连接配置成功时快速返回 BUSY 后关闭，配置失败直接关闭
                if (try? SocketTransport.configureConnectedSocket(clientFD, timeoutSeconds: 0.5)) != nil,
                   let payload = try? IPCProtocol.encodeLine(
                       IPCResponse.failure(.appBusy("FlashNote 正在退出或连接繁忙，请稍后重试")),
                       limitCode: "RESPONSE_TOO_LARGE"
                   ) {
                    try? SocketTransport.writeAll(clientFD, data: payload)
                }
                _ = close(clientFD)
                continue
            }

            workerQueue.async { [weak self] in
                guard let self else {
                    _ = close(clientFD)
                    return
                }
                Task.detached(priority: .userInitiated) {
                    await self.handleConnection(clientFD: clientFD, handler: handler)
                }
            }
        }
    }

    private func handleConnection(clientFD: Int32, handler: @escaping RequestHandler) async {
        defer {
            _ = close(clientFD)
            finishConnection()
        }

        // 读取和验证在独立 I/O 队列上执行，避免占用 Swift 并发协作线程池
        let readOutcome: Swift.Result<IPCRequest, FlashNoteError> = await runBlockingIO {
            do {
                try SocketTransport.configureConnectedSocket(clientFD, timeoutSeconds: self.ioTimeoutSeconds)
                try SocketTransport.verifyPeerUID(clientFD)
            } catch let err as FlashNoteError {
                return .failure(err)
            } catch {
                return .failure(.ipcPermissionDenied("连接校验失败：\(error.localizedDescription)"))
            }

            let lineData: Data
            do {
                lineData = try SocketTransport.readLine(clientFD, maxBytes: IPCProtocol.maxFrameBytes)
            } catch let failure as SocketTransport.ReadLineFailure {
                switch failure {
                case .tooLarge:
                    return .failure(.requestTooLarge("请求超过 \(IPCProtocol.maxFrameBytes) 字节上限"))
                case .timedOut:
                    return .failure(.ipcTimeout("服务端等待客户端请求超时"))
                case .prematureEOF:
                    return .failure(.ipcProtocolError("客户端在发送完整请求行前已断开连接"))
                case .ioError(let err):
                    return .failure(.ipcProtocolError("读取客户端请求失败（errno=\(err)）"))
                }
            } catch {
                return .failure(.ipcProtocolError("读取客户端请求失败：\(error.localizedDescription)"))
            }

            do {
                let req = try IPCProtocol.decodeLine(IPCRequest.self, from: lineData)
                guard req.version == IPCProtocol.currentVersion else {
                    return .failure(.ipcProtocolError("不支持的 IPC 协议版本：\(req.version)"))
                }
                return .success(req)
            } catch let err as FlashNoteError {
                return .failure(err)
            } catch {
                return .failure(.ipcProtocolError("请求解析失败：\(error.localizedDescription)"))
            }
        }

        let response: IPCResponse
        switch readOutcome {
        case .success(let request):
            response = await handler(request)
        case .failure(let error):
            response = IPCResponse.failure(error)
        }

        let encodedResponse: Data
        do {
            encodedResponse = try IPCProtocol.encodeLine(response, limitCode: "RESPONSE_TOO_LARGE")
        } catch let err as FlashNoteError {
            encodedResponse = (try? IPCProtocol.encodeLine(IPCResponse.failure(err), limitCode: "RESPONSE_TOO_LARGE")) ?? Data()
        } catch {
            encodedResponse = (try? IPCProtocol.encodeLine(
                IPCResponse.failure(.ipcProtocolError("响应编码失败")),
                limitCode: "RESPONSE_TOO_LARGE"
            )) ?? Data()
        }

        guard !encodedResponse.isEmpty else { return }
        _ = await runBlockingIO { () -> Bool in
            try? SocketTransport.writeAll(clientFD, data: encodedResponse)
            return true
        }
    }

    private func runBlockingIO<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            workerQueue.async {
                continuation.resume(returning: work())
            }
        }
    }

    private func finishConnection() {
        let waiters = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            s.activeConnections = max(0, s.activeConnections - 1)
            if s.activeConnections == 0 {
                let list = s.drainWaiters
                s.drainWaiters.removeAll()
                return list
            }
            return []
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func waitForConnectionsToDrain(timeoutSeconds: Double) async {
        let alreadyEmpty = state.withLock { $0.activeConnections == 0 }
        if alreadyEmpty { return }

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0.1, timeoutSeconds) * 1_000_000_000))
            let pending = self.state.withLock { s -> [CheckedContinuation<Void, Never>] in
                let list = s.drainWaiters
                s.drainWaiters.removeAll()
                return list
            }
            for waiter in pending {
                waiter.resume()
            }
        }
        defer { timeoutTask.cancel() }

        await withCheckedContinuation { continuation in
            let shouldResumeImmediately = self.state.withLock { s -> Bool in
                if s.activeConnections == 0 {
                    return true
                }
                s.drainWaiters.append(continuation)
                return false
            }
            if shouldResumeImmediately {
                continuation.resume()
            }
        }
    }

    // MARK: - Socket File Safety

    private func removeStaleSocketIfPresent(at socketPath: String) throws {
        var st = stat()
        if lstat(socketPath, &st) != 0 {
            if errno == ENOENT { return }
            throw FlashNoteError.ipcProtocolError("无法检查已有 Socket 路径：\(socketPath)（errno=\(errno)）")
        }

        let fileType = st.st_mode & S_IFMT
        guard fileType == S_IFSOCK else {
            throw FlashNoteError.unsafePath("拒绝删除非 Socket 类型的已有路径（保护普通文件/符号链接）：\(socketPath)")
        }
        guard st.st_uid == geteuid() else {
            throw FlashNoteError.unsafePath("拒绝删除非当前用户的 Socket 文件：\(socketPath)")
        }

        if unlink(socketPath) != 0 && errno != ENOENT {
            throw FlashNoteError.ipcProtocolError("清理残留 Socket 失败：\(socketPath)（errno=\(errno)）")
        }
    }

    private func unlinkOwnedSocketIfMatches() {
        let identity = state.withLock { s -> (dev_t, ino_t)? in
            guard s.hasSocketIdentity else { return nil }
            s.hasSocketIdentity = false
            return (s.socketDev, s.socketIno)
        }
        guard let (expectedDev, expectedIno) = identity else { return }

        let socketPath = paths.socketURL.path
        var st = stat()
        guard lstat(socketPath, &st) == 0 else { return }
        guard (st.st_mode & S_IFMT) == S_IFSOCK,
              st.st_uid == geteuid(),
              st.st_dev == expectedDev,
              st.st_ino == expectedIno else {
            return
        }
        _ = unlink(socketPath)
    }
}
