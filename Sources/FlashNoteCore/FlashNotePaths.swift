import Darwin
import Foundation

package struct FlashNotePaths: Sendable, Equatable {
    package static let dataDirEnvKey = "FLASHNOTE_DATA_DIR"
    package static let headlessEnvKey = "FLASHNOTE_HEADLESS"
    package static let maxSunPathBytes = MemoryLayout.size(ofValue: sockaddr_un().sun_path) // 104 on macOS

    package let baseDir: URL
    package let isCustomDataDir: Bool

    package init(baseDir: URL, isCustomDataDir: Bool) {
        self.baseDir = baseDir.standardizedFileURL
        self.isCustomDataDir = isCustomDataDir
    }

    package var plainFileURL: URL {
        baseDir.appendingPathComponent("data.json", isDirectory: false)
    }

    package var dataLockURL: URL {
        baseDir.appendingPathComponent(".data.lock", isDirectory: false)
    }

    package var instanceLockURL: URL {
        baseDir.appendingPathComponent(".instance.lock", isDirectory: false)
    }

    package var socketURL: URL {
        baseDir.appendingPathComponent("ipc.sock", isDirectory: false)
    }

    package static func defaultBaseDir() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("FlashNote", isDirectory: true).standardizedFileURL
    }

    package static func resolve(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> FlashNotePaths {
        let defaultDir = defaultBaseDir()
        if let raw = environment[dataDirEnvKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            let candidate = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
            let sameAsDefault = canonicalPathForComparison(candidate) == canonicalPathForComparison(defaultDir)
            return FlashNotePaths(baseDir: candidate, isCustomDataDir: !sameAsDefault)
        }
        return FlashNotePaths(baseDir: defaultDir, isCustomDataDir: false)
    }

    package static func isHeadlessRequested(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        let raw = environment[headlessEnvKey]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return raw == "1" || raw == "true"
    }

    /// 校验数据目录存在、不是符号链接、属主为当前有效用户且权限收紧为 0700
    package func ensureBaseDirectory() throws {
        let path = baseDir.path
        var st = stat()
        if lstat(path, &st) == 0 {
            let fileType = st.st_mode & S_IFMT
            guard fileType != S_IFLNK else {
                throw FlashNoteError.unsafePath("拒绝使用符号链接作为数据目录：\(path)")
            }
            guard fileType == S_IFDIR else {
                throw FlashNoteError.unsafePath("数据目录路径不是文件夹：\(path)")
            }
            guard st.st_uid == geteuid() else {
                throw FlashNoteError.unsafePath("数据目录属主与当前用户不一致：\(path)")
            }
            if (st.st_mode & 0o077) != 0 {
                if chmod(path, 0o700) != 0 {
                    throw FlashNoteError.unsafePath("无法收紧数据目录权限为 0700：\(path)（errno=\(errno)）")
                }
            }
            return
        }

        if errno != ENOENT {
            throw FlashNoteError.storageWriteFailed("无法检查数据目录：\(path)（errno=\(errno)）")
        }

        do {
            try FileManager.default.createDirectory(
                at: baseDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw FlashNoteError.storageWriteFailed("无法创建数据目录：\(path)（\(error.localizedDescription)）")
        }

        if lstat(path, &st) != 0 || (st.st_mode & S_IFMT) != S_IFDIR || st.st_uid != geteuid() {
            throw FlashNoteError.unsafePath("新建数据目录校验失败：\(path)")
        }
        if (st.st_mode & 0o077) != 0 {
            _ = chmod(path, 0o700)
        }
    }

    /// 按底层文件系统字节严格校验 Unix Domain Socket sun_path 长度（必须 <= 103 字节，预留 NUL）
    package func validatedSocketPathBytes() throws -> [CChar] {
        let rawPath = socketURL.path
        let fsRep = FileManager.default.fileSystemRepresentation(withPath: rawPath)
        let length = strlen(fsRep)
        let maxContentBytes = Self.maxSunPathBytes - 1
        guard length > 0 else {
            throw FlashNoteError.unsafePath("Socket 路径为空")
        }
        guard length <= maxContentBytes else {
            throw FlashNoteError.socketPathTooLong(rawPath, byteCount: length, maxBytes: maxContentBytes)
        }
        var bytes = [CChar](repeating: 0, count: length + 1)
        for i in 0..<length {
            bytes[i] = fsRep[i]
        }
        return bytes
    }

    private static func canonicalPathForComparison(_ url: URL) -> String {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        if resolved.count > 1 && resolved.hasSuffix("/") {
            return String(resolved.dropLast())
        }
        return resolved
    }
}
