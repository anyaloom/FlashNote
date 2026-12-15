import FlashNoteCore
import Foundation

/// 串行事务协调器：
/// - 所有阻塞的 flock 文件读写均在后台线程执行，不阻塞 @MainActor；
/// - 使用 FIFO 任务链 + 单调版本号严格串行化“落盘 -> 回写 @MainActor UI 状态”，杜绝乱序回退；
/// - 支持退出时异步 drain()，彻底避免主线程同步等待死锁。
actor PlainStoreCoordinator {
    private let storage: PlainStorageService
    private let ioQueue = DispatchQueue(label: "com.aurora.flashnote.plain-storage-io", qos: .userInitiated)
    private var tailTask: Task<Void, Never>?
    private var revision: UInt64 = 0
    private var isStopping = false

    init(storage: PlainStorageService) {
        self.storage = storage
    }

    func beginStopping() {
        isStopping = true
    }

    /// 等待所有已经排队的事务（含磁盘落盘与 MainActor 状态发布）彻底完成
    func drain() async {
        while let current = tailTask {
            await current.value
            if tailTask == current {
                break
            }
        }
    }

    /// 串行执行一次只读查询（同样排队在已提交写事务之后，确保读到最新落盘状态）
    func read<Result: Sendable>(
        _ reader: @escaping @Sendable (PlainDataBundle) throws -> Result
    ) async throws -> Result {
        if isStopping {
            throw FlashNoteError.appBusy("FlashNote 正在退出，暂停接收新请求")
        }
        let previous = tailTask
        let box = Task<Swift.Result<Result, Error>, Never> {
            await previous?.value
            return await self.runOnIOQueue {
                let bundle = try self.storage.loadPlainData()
                return try reader(bundle)
            }
        }
        tailTask = Task { _ = await box.value }
        return try await box.value.get()
    }

    /// 串行执行一次写事务：持 .data.lock 读改写原子落盘成功后，立即有序发布新快照到 @MainActor
    func mutate<Result: Sendable>(
        _ mutation: @escaping @Sendable (inout PlainDataBundle) throws -> Result,
        publishToUI: @escaping @MainActor @Sendable (PlainDataBundle, UInt64) -> Void
    ) async throws -> Result {
        if isStopping {
            throw FlashNoteError.appBusy("FlashNote 正在退出，暂停接收写入")
        }
        let previous = tailTask
        revision &+= 1
        let assignedRevision = revision

        let box = Task<Swift.Result<Result, Error>, Never> {
            await previous?.value
            let ioOutcome: Swift.Result<(PlainDataBundle, Result), Error> = await self.runOnIOQueue {
                let (bundle, value) = try self.storage.mutatePlainData(mutation)
                return (bundle, value)
            }
            switch ioOutcome {
            case .success(let (bundle, value)):
                await MainActor.run {
                    publishToUI(bundle, assignedRevision)
                }
                return .success(value)
            case .failure(let error):
                return .failure(error)
            }
        }
        tailTask = Task { _ = await box.value }
        return try await box.value.get()
    }

    private func runOnIOQueue<T: Sendable>(
        _ work: @escaping @Sendable () throws -> T
    ) async -> Swift.Result<T, Error> {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                do {
                    continuation.resume(returning: .success(try work()))
                } catch {
                    continuation.resume(returning: .failure(error))
                }
            }
        }
    }
}
