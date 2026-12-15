import FlashNoteCore
import Foundation

struct CommandRunner {
    let paths: FlashNotePaths
    let ipcTimeoutSeconds: Double
    let busyRetryWindowSeconds: Double

    init(
        paths: FlashNotePaths,
        ipcTimeoutSeconds: Double = 3.0,
        busyRetryWindowSeconds: Double = 2.0
    ) {
        self.paths = paths
        self.ipcTimeoutSeconds = ipcTimeoutSeconds
        self.busyRetryWindowSeconds = busyRetryWindowSeconds
    }

    func execute(_ command: IPCCommand) throws -> IPCResponseData {
        let client = IPCClient(paths: paths, timeoutSeconds: ipcTimeoutSeconds)
        let request = IPCRequest(command: command)
        let deadline = Date().addingTimeInterval(busyRetryWindowSeconds)

        while true {
            // 1. 优先通过 Unix Socket 与运行中的 App 通信
            switch try client.send(request) {
            case .response(let response):
                if response.ok, let data = response.data {
                    return data
                }
                if let err = response.error {
                    throw FlashNoteError(code: err.code, message: err.message)
                }
                throw FlashNoteError.ipcProtocolError("服务端返回了无效响应")

            case .appNotRunning:
                // 2. 仅当 connect 返回 ENOENT / ECONNREFUSED 时，尝试获取 .instance.lock 共享锁进入安全离线降级
                if let sharedLock = try InstanceLock.tryAcquireCLIShared(paths: paths) {
                    defer { sharedLock.release() }
                    return try executeOffline(command)
                }

                // 拿不到 LOCK_SH 说明 App 正在启动或退出过渡期，短退避后重试 IPC 连接
                if Date() >= deadline {
                    throw FlashNoteError.appBusy("FlashNote 正在启动或退出中，暂无法完成请求，请稍后重试")
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
    }

    /// 离线降级路径（调用前已持有 .instance.lock LOCK_SH，此处按固定顺序再获取 .data.lock LOCK_EX）
    private func executeOffline(_ command: IPCCommand) throws -> IPCResponseData {
        let storage = PlainStorageService(paths: paths)
        switch command {
        case .ping:
            return IPCResponseData(pong: true, version: FlashNoteVersion.current)

        case .taskAdd(let texts, let dayKey, let done):
            let (_, payload) = try storage.mutatePlainData { bundle in
                let created = try PlainDataEngine.addTasks(to: &bundle, texts: texts, dayKey: dayKey, done: done)
                let data = IPCResponseData(count: created.count, tasks: created)
                try IPCProtocol.validateResponseFits(data)
                return data
            }
            return payload

        case .taskList(let scope, let doneOnly):
            let bundle = try storage.loadPlainData()
            let items = try PlainDataEngine.listTasks(from: bundle, scope: scope, doneOnly: doneOnly)
            return IPCResponseData(count: items.count, tasks: items)

        case .taskDone(let idQuery):
            let (_, payload) = try storage.mutatePlainData { bundle in
                let outcome = try PlainDataEngine.markTaskDone(in: &bundle, idQuery: idQuery)
                let data = IPCResponseData(task: outcome.task, alreadyDone: outcome.wasAlreadyDone)
                try IPCProtocol.validateResponseFits(data)
                return data
            }
            return payload

        case .noteAdd(let content, let tag, let pinned):
            let (_, payload) = try storage.mutatePlainData { bundle in
                let created = try PlainDataEngine.addNote(to: &bundle, content: content, tag: tag, pinned: pinned)
                let data = IPCResponseData(note: created)
                try IPCProtocol.validateResponseFits(data)
                return data
            }
            return payload

        case .noteList(let tag):
            let bundle = try storage.loadPlainData()
            let items = try PlainDataEngine.listNotes(from: bundle, tag: tag)
            return IPCResponseData(count: items.count, notes: items)
        }
    }
}
