import Darwin
import Foundation

package enum IPCClientResult: Sendable {
    case response(IPCResponse)
    case appNotRunning
}

package struct IPCClient: Sendable {
    package let paths: FlashNotePaths
    package let timeoutSeconds: Double

    package init(paths: FlashNotePaths, timeoutSeconds: Double = 3.0) {
        self.paths = paths
        self.timeoutSeconds = timeoutSeconds
    }

    /// 向运行中的 FlashNote App 发送单条 IPC 请求。
    /// - 仅在 connect 阶段明确返回 ENOENT / ECONNREFUSED 时返回 `.appNotRunning` 允许调用方降级；
    /// - 对写操作，一旦连接成功并已开始发送数据后发生断链/超时，一律抛出 OUTCOME_UNKNOWN，严禁降级重复写入。
    package func send(_ request: IPCRequest) throws -> IPCClientResult {
        let pathBytes = try paths.validatedSocketPathBytes()
        let frame = try IPCProtocol.encodeLine(request, limitCode: "REQUEST_TOO_LARGE")

        let fd: Int32
        switch try SocketTransport.connectUnixSocket(pathBytes: pathBytes, timeoutSeconds: timeoutSeconds) {
        case .unavailable:
            return .appNotRunning
        case .connected(let connectedFD):
            fd = connectedFD
        }
        defer { _ = close(fd) }

        do {
            try SocketTransport.writeAll(fd, data: frame)
        } catch let failure {
            switch failure {
            case .failedBeforeAnyByte(let err):
                if err == EAGAIN || err == EWOULDBLOCK {
                    throw FlashNoteError.ipcTimeout("向 FlashNote 发送请求超时")
                }
                throw FlashNoteError.ipcProtocolError("向 FlashNote 发送请求失败（errno=\(err)）")
            case .failedAfterBytesSent(let err):
                if request.command.isMutating {
                    throw FlashNoteError.outcomeUnknown("写请求已发送但传输中断（errno=\(err)），结果未知，请先查询确认后再决定是否重试")
                }
                throw FlashNoteError.ipcProtocolError("发送查询请求中途中断（errno=\(err)）")
            }
        }

        let responseLine: Data
        do {
            responseLine = try SocketTransport.readLine(fd, maxBytes: IPCProtocol.maxFrameBytes)
        } catch let failure {
            switch failure {
            case .tooLarge:
                throw FlashNoteError.responseTooLarge("FlashNote 响应超过 \(IPCProtocol.maxFrameBytes) 字节上限")
            case .timedOut:
                if request.command.isMutating {
                    throw FlashNoteError.outcomeUnknown("写请求已发送但等待响应超时，结果未知，请先查询确认后再决定是否重试")
                }
                throw FlashNoteError.ipcTimeout("等待 FlashNote 响应超时")
            case .prematureEOF:
                if request.command.isMutating {
                    throw FlashNoteError.outcomeUnknown("写请求已发送但连接在返回响应前断开，结果未知，请先查询确认后再决定是否重试")
                }
                throw FlashNoteError.ipcProtocolError("FlashNote 在返回完整响应前断开了连接")
            case .ioError(let err):
                if request.command.isMutating {
                    throw FlashNoteError.outcomeUnknown("写请求已发送但读取响应失败（errno=\(err)），结果未知，请先查询确认后再决定是否重试")
                }
                throw FlashNoteError.ipcProtocolError("读取 FlashNote 响应失败（errno=\(err)）")
            }
        }

        let response = try IPCProtocol.decodeLine(IPCResponse.self, from: responseLine)
        return .response(response)
    }
}
