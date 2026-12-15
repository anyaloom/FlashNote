import Darwin
import Foundation
import os

/// 已持有的 POSIX flock 文件锁句柄；锁文件永久保留不删除，释放时仅解锁并关闭 FD
package final class HeldFileLock: Sendable {
    private let fdState: OSAllocatedUnfairLock<Int32>

    fileprivate init(fd: Int32) {
        self.fdState = OSAllocatedUnfairLock(initialState: fd)
    }

    package func release() {
        let fd = fdState.withLock { current -> Int32 in
            let prev = current
            current = -1
            return prev
        }
        guard fd >= 0 else { return }
        _ = flock(fd, LOCK_UN)
        _ = close(fd)
    }

    deinit {
        release()
    }
}

package enum FileLock {
    /// 打开或创建锁文件（O_NOFOLLOW | O_CLOEXEC，0600），校验为本用户普通文件
    private static func openLockDescriptor(at url: URL) throws -> Int32 {
        let path = url.path
        let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if fd < 0 {
            let err = errno
            if err == ELOOP {
                throw FlashNoteError.unsafePath("拒绝使用符号链接作为锁文件：\(path)")
            }
            throw FlashNoteError.storageWriteFailed("无法打开锁文件：\(path)（errno=\(err)）")
        }

        var st = stat()
        if fstat(fd, &st) != 0 {
            let err = errno
            close(fd)
            throw FlashNoteError.storageWriteFailed("无法检查锁文件属性：\(path)（errno=\(err)）")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            throw FlashNoteError.unsafePath("锁文件路径不是普通文件：\(path)")
        }
        guard st.st_uid == geteuid() else {
            close(fd)
            throw FlashNoteError.unsafePath("锁文件属主与当前用户不一致：\(path)")
        }
        if (st.st_mode & 0o077) != 0 {
            _ = fchmod(fd, 0o600)
        }
        return fd
    }

    /// 阻塞获取排他锁并执行临界区（自动处理 EINTR）
    package static func withExclusiveLock<T>(at url: URL, _ body: () throws -> T) throws -> T {
        let lock = try acquire(at: url, exclusive: true, nonBlocking: false)!
        defer { lock.release() }
        return try body()
    }

    /// 获取共享锁或排他锁；nonBlocking=true 且锁被占用时返回 nil
    package static func acquire(at url: URL, exclusive: Bool, nonBlocking: Bool) throws -> HeldFileLock? {
        let fd = try openLockDescriptor(at: url)
        var op = exclusive ? LOCK_EX : LOCK_SH
        if nonBlocking {
            op |= LOCK_NB
        }
        while true {
            if flock(fd, op) == 0 {
                return HeldFileLock(fd: fd)
            }
            let err = errno
            if err == EINTR {
                continue
            }
            close(fd)
            if nonBlocking && (err == EWOULDBLOCK || err == EAGAIN) {
                return nil
            }
            throw FlashNoteError.storageWriteFailed("获取文件锁失败：\(url.path)（errno=\(err)）")
        }
    }
}
