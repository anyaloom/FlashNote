import Darwin
import Foundation

/// 公共 POSIX Unix Domain Socket 收发、安全校验与超时辅助
package enum SocketTransport {
    /// 构造清零后的 sockaddr_un 及精确地址长度（pathBytes 必须已校验 <= 104 且以 NUL 结尾）
    package static func makeUnixAddress(pathBytes: [CChar]) -> (sockaddr_un, socklen_t) {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathLen = min(pathBytes.count, MemoryLayout.size(ofValue: addr.sun_path))
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            dest.initializeMemory(as: UInt8.self, repeating: 0)
            pathBytes.withUnsafeBytes { src in
                guard let srcBase = src.baseAddress, let destBase = dest.baseAddress else { return }
                memcpy(destBase, srcBase, pathLen)
            }
        }
        let pathOffset = MemoryLayout<sockaddr_un>.offset(of: \.sun_path) ?? 2
        let actualLen = pathOffset + pathLen
        addr.sun_len = UInt8(actualLen)
        return (addr, socklen_t(actualLen))
    }

    /// 设置 FD_CLOEXEC、清除继承的 O_NONBLOCK（BSD accept 会继承监听 FD 的非阻塞标志）、SO_NOSIGPIPE 与读写超时
    package static func configureConnectedSocket(_ fd: Int32, timeoutSeconds: Double) throws {
        let flags = fcntl(fd, F_GETFD)
        guard flags >= 0, fcntl(fd, F_SETFD, flags | FD_CLOEXEC) == 0 else {
            throw FlashNoteError.ipcProtocolError("设置 Socket FD_CLOEXEC 失败（errno=\(errno)）")
        }
        let statusFlags = fcntl(fd, F_GETFL)
        guard statusFlags >= 0 else {
            throw FlashNoteError.ipcProtocolError("读取 Socket 状态标志失败（errno=\(errno)）")
        }
        if (statusFlags & O_NONBLOCK) != 0 {
            guard fcntl(fd, F_SETFL, statusFlags & ~O_NONBLOCK) == 0 else {
                throw FlashNoteError.ipcProtocolError("清除 Socket O_NONBLOCK 失败（errno=\(errno)）")
            }
        }
        var noSigPipe: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw FlashNoteError.ipcProtocolError("设置 Socket SO_NOSIGPIPE 失败（errno=\(errno)）")
        }

        let clamped = max(0.1, timeoutSeconds)
        let sec = Int(clamped)
        let usec = Int32((clamped - Double(sec)) * 1_000_000)
        var tv = timeval(tv_sec: sec, tv_usec: usec)
        guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            throw FlashNoteError.ipcProtocolError("设置 Socket SO_RCVTIMEO 失败（errno=\(errno)）")
        }
        guard setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            throw FlashNoteError.ipcProtocolError("设置 Socket SO_SNDTIMEO 失败（errno=\(errno)）")
        }
    }

    /// 双向内核对端 UID 校验：只允许当前有效用户（geteuid）建立的本地进程通信
    package static func verifyPeerUID(_ fd: Int32) throws {
        var euid: uid_t = 0
        var egid: gid_t = 0
        if getpeereid(fd, &euid, &egid) != 0 {
            throw FlashNoteError.ipcPermissionDenied("无法验证本地连接对端身份（errno=\(errno)）")
        }
        guard euid == geteuid() else {
            throw FlashNoteError.ipcPermissionDenied("拒绝非当前用户的本地 IPC 连接（peer euid=\(euid)）")
        }
    }

    /// 使用非阻塞 connect + poll 实现真实连接超时，连接成功后恢复阻塞模式并设超时
    package enum ConnectAttemptResult: Sendable {
        case connected(Int32)
        case unavailable // ENOENT 或 ECONNREFUSED
    }

    package static func connectUnixSocket(
        pathBytes: [CChar],
        timeoutSeconds: Double
    ) throws -> ConnectAttemptResult {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw FlashNoteError.ipcProtocolError("创建 Unix Socket 失败（errno=\(errno)）")
        }

        var transferOwnership = false
        defer {
            if !transferOwnership {
                _ = close(fd)
            }
        }

        let fdFlags = fcntl(fd, F_GETFD)
        if fdFlags >= 0 {
            _ = fcntl(fd, F_SETFD, fdFlags | FD_CLOEXEC)
        }
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        // 临时置为非阻塞以实现可控 connect 超时
        let origStatusFlags = fcntl(fd, F_GETFL)
        if origStatusFlags >= 0 {
            _ = fcntl(fd, F_SETFL, origStatusFlags | O_NONBLOCK)
        }

        var (addr, addrLen) = makeUnixAddress(pathBytes: pathBytes)
        let connectResult: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }

        if connectResult != 0 {
            let err = errno
            if err == ENOENT || err == ECONNREFUSED {
                return .unavailable
            }
            if err == EACCES || err == EPERM {
                throw FlashNoteError.ipcPermissionDenied("无权连接 FlashNote Socket（errno=\(err)）")
            }
            if err == EINPROGRESS || err == EINTR {
                let deadline = Date().addingTimeInterval(max(0.1, min(timeoutSeconds, 30.0)))
                var pollRes: Int32 = 0
                while true {
                    let remainingMs = Int32(max(1, ceil(deadline.timeIntervalSinceNow * 1000.0)))
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    pollRes = Darwin.poll(&pfd, 1, remainingMs)
                    if pollRes < 0 && errno == EINTR {
                        if Date() >= deadline {
                            pollRes = 0
                            break
                        }
                        continue
                    }
                    break
                }
                if pollRes == 0 {
                    throw FlashNoteError.ipcTimeout("连接 FlashNote Socket 超时")
                }
                if pollRes < 0 {
                    throw FlashNoteError.ipcProtocolError("等待 Socket 连接失败（errno=\(errno)）")
                }
                var soError: Int32 = 0
                var soLen = socklen_t(MemoryLayout<Int32>.size)
                if getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &soLen) != 0 {
                    throw FlashNoteError.ipcProtocolError("读取 Socket 连接状态失败（errno=\(errno)）")
                }
                if soError == ENOENT || soError == ECONNREFUSED {
                    return .unavailable
                }
                if soError == EACCES || soError == EPERM {
                    throw FlashNoteError.ipcPermissionDenied("无权连接 FlashNote Socket（errno=\(soError)）")
                }
                if soError != 0 {
                    throw FlashNoteError.ipcProtocolError("连接 FlashNote Socket 失败（errno=\(soError)）")
                }
            } else {
                throw FlashNoteError.ipcProtocolError("连接 FlashNote Socket 失败（errno=\(err)）")
            }
        }

        // 恢复阻塞模式并配置读写超时
        if origStatusFlags >= 0 {
            _ = fcntl(fd, F_SETFL, origStatusFlags & ~O_NONBLOCK)
        }
        try configureConnectedSocket(fd, timeoutSeconds: timeoutSeconds)
        try verifyPeerUID(fd)

        transferOwnership = true
        return .connected(fd)
    }

    package enum WriteFailure: Error, Sendable {
        case failedBeforeAnyByte(Int32)
        case failedAfterBytesSent(Int32)
    }

    /// 循环写出全部字节（处理 EINTR 和短写），严格区分是否已发送过字节
    package static func writeAll(_ fd: Int32, data: Data) throws(WriteFailure) {
        var totalSent = 0
        let count = data.count
        while totalSent < count {
            let n: Int = data.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return 0 }
                return Darwin.send(fd, base.advanced(by: totalSent), count - totalSent, 0)
            }
            if n > 0 {
                totalSent += n
            } else if n < 0 {
                let err = errno
                if err == EINTR { continue }
                if totalSent == 0 {
                    throw .failedBeforeAnyByte(err)
                } else {
                    throw .failedAfterBytesSent(err)
                }
            } else {
                if totalSent == 0 {
                    throw .failedBeforeAnyByte(EPIPE)
                } else {
                    throw .failedAfterBytesSent(EPIPE)
                }
            }
        }
    }

    package enum ReadLineFailure: Error, Sendable {
        case tooLarge
        case timedOut
        case prematureEOF
        case ioError(Int32)
    }

    /// 循环读取单行 NDJSON（直至遇到 0x0A LF），超过 maxBytes 立即拒绝
    package static func readLine(_ fd: Int32, maxBytes: Int) throws(ReadLineFailure) -> Data {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)

        while true {
            let n = chunk.withUnsafeMutableBytes { rawBuf in
                Darwin.recv(fd, rawBuf.baseAddress, rawBuf.count, 0)
            }
            if n > 0 {
                if let lfIdx = chunk[0..<n].firstIndex(of: 0x0A) {
                    let needed = lfIdx + 1
                    if buffer.count + needed > maxBytes {
                        throw .tooLarge
                    }
                    if lfIdx > 0 {
                        buffer.append(chunk, count: lfIdx)
                    }
                    return buffer
                }
                if buffer.count + n > maxBytes {
                    throw .tooLarge
                }
                buffer.append(chunk, count: n)
            } else if n == 0 {
                throw .prematureEOF
            } else {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK {
                    throw .timedOut
                }
                throw .ioError(err)
            }
        }
    }
}
