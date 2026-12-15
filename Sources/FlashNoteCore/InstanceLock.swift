import Darwin
import Foundation

/// App 与离线 CLI 之间的生命周期协作锁（.instance.lock）
/// 规则：
/// - App 全生命周期持有 LOCK_EX（绑定前获取、退出清理完 Socket 后释放）
/// - CLI 离线降级期间持有 LOCK_SH
/// - 固定加锁顺序永远为：.instance.lock -> .data.lock
package enum InstanceLock {
    /// App 启动时获取实例排他锁；若遇到短暂的 CLI 离线事务（LOCK_SH），有限等待直至成功或超时
    package static func acquireAppExclusive(
        paths: FlashNotePaths,
        timeoutSeconds: Double = 3.0
    ) throws -> HeldFileLock {
        try paths.ensureBaseDirectory()
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while true {
            if let lock = try FileLock.acquire(at: paths.instanceLockURL, exclusive: true, nonBlocking: true) {
                return lock
            }
            if Date() >= deadline {
                throw FlashNoteError.instanceAlreadyRunning("同一数据目录已有另一个 FlashNote 实例正在运行或占用锁：\(paths.baseDir.path)")
            }
            Thread.sleep(forTimeInterval: 0.025)
        }
    }

    /// CLI 离线降级时尝试非阻塞获取共享锁；若返回 nil 说明有 App 正在运行或处于启停过渡期
    package static func tryAcquireCLIShared(paths: FlashNotePaths) throws -> HeldFileLock? {
        try paths.ensureBaseDirectory()
        return try FileLock.acquire(at: paths.instanceLockURL, exclusive: false, nonBlocking: true)
    }
}
