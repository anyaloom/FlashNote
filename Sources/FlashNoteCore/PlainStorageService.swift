import Darwin
import Foundation

/// 负责普通数据 data.json 的加锁事务读写（仅任务 + 随手记，物理不接触私密区 vault.enc）
package final class PlainStorageService: Sendable {
    package let paths: FlashNotePaths

    package init(paths: FlashNotePaths) {
        self.paths = paths
    }

    /// 在 .data.lock 排他锁保护下读取当前 data.json
    /// - 文件不存在返回空数据；文件损坏、空文件或权限异常一律抛错，绝不静默返回空数据
    package func loadPlainData() throws -> PlainDataBundle {
        try paths.ensureBaseDirectory()
        return try FileLock.withExclusiveLock(at: paths.dataLockURL) {
            try readPlainDataUnlocked()
        }
    }

    /// 唯一写事务入口：持 .data.lock -> 读最新文件 -> 执行业务变更 -> 编码 -> 0600 临时文件 fsync 原子替换 -> 返回新快照
    @discardableResult
    package func mutatePlainData<Result>(
        _ mutation: (inout PlainDataBundle) throws -> Result
    ) throws -> (bundle: PlainDataBundle, result: Result) {
        try paths.ensureBaseDirectory()
        return try FileLock.withExclusiveLock(at: paths.dataLockURL) {
            var bundle = try readPlainDataUnlocked()
            let result = try mutation(&bundle)
            try writePlainDataAtomicUnlocked(bundle)
            return (bundle, result)
        }
    }

    // MARK: - Unlocked Helpers (Caller must hold .data.lock)

    private func readPlainDataUnlocked() throws -> PlainDataBundle {
        let path = paths.plainFileURL.path
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let err = errno
            if err == ENOENT {
                return PlainDataBundle()
            }
            if err == ELOOP {
                throw FlashNoteError.unsafePath("拒绝读取符号链接数据文件：\(path)")
            }
            throw FlashNoteError.storageReadFailed("无法读取数据文件：\(path)（errno=\(err)）")
        }
        defer { close(fd) }

        var st = stat()
        if fstat(fd, &st) != 0 {
            throw FlashNoteError.storageReadFailed("无法获取数据文件状态：\(path)（errno=\(errno)）")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw FlashNoteError.unsafePath("数据文件路径不是普通文件：\(path)")
        }
        guard st.st_uid == geteuid() else {
            throw FlashNoteError.unsafePath("数据文件属主与当前用户不一致：\(path)")
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = buffer.withUnsafeMutableBytes { rawBuf in
                Darwin.read(fd, rawBuf.baseAddress, rawBuf.count)
            }
            if n > 0 {
                data.append(buffer, count: n)
            } else if n == 0 {
                break
            } else {
                let err = errno
                if err == EINTR { continue }
                throw FlashNoteError.storageReadFailed("读取数据文件失败：\(path)（errno=\(err)）")
            }
        }

        guard !data.isEmpty else {
            throw FlashNoteError.corruptedData("数据文件为空且无法解析（已拒绝覆盖以保护历史记录）：\(path)")
        }

        do {
            return try Self.makeDecoder().decode(PlainDataBundle.self, from: data)
        } catch {
            throw FlashNoteError.corruptedData("数据文件 JSON 已损坏或字段不兼容（已拒绝覆盖以保护历史记录）：\(path)（\(error.localizedDescription)）")
        }
    }

    private func writePlainDataAtomicUnlocked(_ bundle: PlainDataBundle) throws {
        let encoded: Data
        do {
            encoded = try Self.makeEncoder().encode(bundle)
        } catch {
            throw FlashNoteError.storageWriteFailed("编码数据失败：\(error.localizedDescription)")
        }

        let targetPath = paths.plainFileURL.path
        let tmpName = ".data.json.tmp.\(getpid()).\(UUID().uuidString)"
        let tmpURL = paths.baseDir.appendingPathComponent(tmpName, isDirectory: false)
        let tmpPath = tmpURL.path

        let fd = open(tmpPath, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if fd < 0 {
            throw FlashNoteError.storageWriteFailed("无法创建临时写入文件：\(tmpPath)（errno=\(errno)）")
        }

        var committed = false
        var fdOpen = true
        defer {
            if fdOpen {
                _ = close(fd)
            }
            if !committed {
                _ = unlink(tmpPath)
            }
        }

        try encoded.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    throw FlashNoteError.storageWriteFailed("写入临时数据文件失败（errno=\(err)）")
                } else {
                    throw FlashNoteError.storageWriteFailed("写入临时数据文件返回 0 字节")
                }
            }
        }
        if fchmod(fd, 0o600) != 0 {
            throw FlashNoteError.storageWriteFailed("设置临时数据文件权限失败（errno=\(errno)）")
        }
        if fsync(fd) != 0 {
            throw FlashNoteError.storageWriteFailed("同步数据文件到磁盘失败（errno=\(errno)）")
        }
        fdOpen = false
        if close(fd) != 0 {
            throw FlashNoteError.storageWriteFailed("关闭临时数据文件失败（errno=\(errno)）")
        }

        if rename(tmpPath, targetPath) != 0 {
            throw FlashNoteError.storageWriteFailed("原子替换 data.json 失败（errno=\(errno)）")
        }
        committed = true
    }

    private static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }

    private static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }
}
