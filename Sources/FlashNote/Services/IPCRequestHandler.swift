import FlashNoteCore
import Foundation

/// 官方 IPC 请求执行器：直接协调 PlainStoreCoordinator 与 PlainDataEngine，仅通过快照回调通知 AppStore 刷新 UI，彻底解耦 AppStore 与 IPC 协议
struct IPCRequestHandler: Sendable {
    typealias SnapshotPublisher = @MainActor @Sendable (PlainDataBundle, UInt64) -> Void

    private let coordinator: PlainStoreCoordinator
    private let publishSnapshot: SnapshotPublisher

    init(coordinator: PlainStoreCoordinator, publishSnapshot: @escaping SnapshotPublisher) {
        self.coordinator = coordinator
        self.publishSnapshot = publishSnapshot
    }

    func handle(_ request: IPCRequest) async -> IPCResponse {
        do {
            switch request.command {
            case .ping:
                return IPCResponse(data: IPCResponseData(pong: true, version: FlashNoteVersion.current))

            case .taskAdd(let texts, let dayKey, let done):
                let responseData = try await coordinator.mutate(
                    { bundle in
                        let created = try PlainDataEngine.addTasks(to: &bundle, texts: texts, dayKey: dayKey, done: done)
                        let payload = IPCResponseData(count: created.count, tasks: created)
                        // 落盘提交前预先验证响应帧不会超限，杜绝“磁盘已写入却返回 RESPONSE_TOO_LARGE”
                        try IPCProtocol.validateResponseFits(payload)
                        return payload
                    },
                    publishToUI: publishSnapshot
                )
                return IPCResponse(data: responseData)

            case .taskList(let scope, let doneOnly):
                let items = try await coordinator.read { bundle in
                    try PlainDataEngine.listTasks(from: bundle, scope: scope, doneOnly: doneOnly)
                }
                return IPCResponse(data: IPCResponseData(count: items.count, tasks: items))

            case .taskDone(let idQuery):
                let responseData = try await coordinator.mutate(
                    { bundle in
                        let outcome = try PlainDataEngine.markTaskDone(in: &bundle, idQuery: idQuery)
                        let payload = IPCResponseData(task: outcome.task, alreadyDone: outcome.wasAlreadyDone)
                        try IPCProtocol.validateResponseFits(payload)
                        return payload
                    },
                    publishToUI: publishSnapshot
                )
                return IPCResponse(data: responseData)

            case .noteAdd(let content, let tag, let pinned):
                let responseData = try await coordinator.mutate(
                    { bundle in
                        let created = try PlainDataEngine.addNote(to: &bundle, content: content, tag: tag, pinned: pinned)
                        let payload = IPCResponseData(note: created)
                        try IPCProtocol.validateResponseFits(payload)
                        return payload
                    },
                    publishToUI: publishSnapshot
                )
                return IPCResponse(data: responseData)

            case .noteList(let tag):
                let items = try await coordinator.read { bundle in
                    try PlainDataEngine.listNotes(from: bundle, tag: tag)
                }
                return IPCResponse(data: IPCResponseData(count: items.count, notes: items))
            }
        } catch let error as FlashNoteError {
            return IPCResponse.failure(error)
        } catch {
            return IPCResponse.failure(.storageWriteFailed(error.localizedDescription))
        }
    }
}
