import CryptoKit
import Darwin
import FlashNoteCore
import Foundation
import os
import Security

enum VaultLoadResult: Sendable {
    case loaded([VaultItem])
    case failed(String)
}

enum VaultStorageError: Error, LocalizedError, Sendable {
    case vaultLockedInErrorState(String)
    case keyUnavailable(String)
    case readFailed(String)
    case decryptFailed(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .vaultLockedInErrorState(let msg),
             .keyUnavailable(let msg),
             .readFailed(let msg),
             .decryptFailed(let msg),
             .writeFailed(let msg):
            return msg
        }
    }
}

/// 私密区加密存储（AES-GCM 256），仅存在于 GUI target 中，与 CLI/IPC 隔离。
/// 关键安全约束：
/// - 当 vault.enc 已存在时，读取路径严禁自动创建或覆盖 Keychain/本地密钥；
/// - 密钥读取失败、解密失败或 JSON 损坏时返回 `.failed` 进入只读保护态，保留原文件与密钥；
/// - 自定义数据目录（FLASHNOTE_DATA_DIR）下跳过系统 Keychain，仅使用隔离目录的 .vault.key（0600）。
final class VaultStorageService: Sendable {
    private let paths: FlashNotePaths
    private let vaultFileURL: URL
    private let fallbackKeyURL: URL
    private let loadedKeyBytes = OSAllocatedUnfairLock<Data?>(initialState: nil)
    private let keychainService = "com.aurora.flashnote.vaultkey"
    private let keychainAccount = "master-aes256-key"

    init(paths: FlashNotePaths) {
        self.paths = paths
        self.vaultFileURL = paths.baseDir.appendingPathComponent("vault.enc", isDirectory: false)
        self.fallbackKeyURL = paths.baseDir.appendingPathComponent(".vault.key", isDirectory: false)
    }

    func loadVaultItems() -> VaultLoadResult {
        do {
            try paths.ensureBaseDirectory()
            guard let encrypted = try readRegularFileIfExists(at: vaultFileURL) else {
                return .loaded([])
            }
            guard !encrypted.isEmpty else {
                return .failed("私密区文件 vault.enc 为空或已损坏，已暂停写入以保护原数据")
            }

            guard let key = try loadExistingKeyOnly() else {
                return .failed("检测到已有加密文件 vault.enc，但未找到对应主密钥，已暂停写入以保护原数据")
            }

            let sealedBox: AES.GCM.SealedBox
            let decrypted: Data
            do {
                sealedBox = try AES.GCM.SealedBox(combined: encrypted)
                decrypted = try AES.GCM.open(sealedBox, using: key)
            } catch {
                return .failed("私密区解密失败（密钥不匹配或文件损坏），已暂停写入以保护原数据")
            }

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            do {
                let items = try decoder.decode([VaultItem].self, from: decrypted)
                let keyData = key.withUnsafeBytes { Data($0) }
                loadedKeyBytes.withLock { $0 = keyData }
                return .loaded(items)
            } catch {
                return .failed("私密区数据解码失败，已暂停写入以保护原数据")
            }
        } catch let error as VaultStorageError {
            return .failed(error.localizedDescription)
        } catch {
            return .failed("读取私密区失败：\(error.localizedDescription)")
        }
    }

    func saveVaultItems(_ items: [VaultItem]) throws {
        try paths.ensureBaseDirectory()

        let existingEncrypted = try readRegularFileIfExists(at: vaultFileURL)
        let key: SymmetricKey
        if let existingKey = try loadExistingKeyOnly() {
            key = existingKey
        } else {
            // 仅当 vault.enc 确实不存在（首次初始化）时才允许生成新密钥
            if existingEncrypted != nil {
                throw VaultStorageError.keyUnavailable("已存在 vault.enc 但主密钥不可用，拒绝生成新密钥覆盖原数据")
            }
            key = try createAndStoreNewKey()
        }

        let currentKeyData = key.withUnsafeBytes { Data($0) }
        if let existingEncrypted {
            // 双重防错密钥覆写保护：
            // 1) 若启动时曾用某把密钥成功解密，本次必须仍是同一把密钥；
            // 2) 无论如何都必须验证当前密钥能成功解密磁盘上现有的 vault.enc。
            if let expected = loadedKeyBytes.withLock({ $0 }), expected != currentKeyData {
                throw VaultStorageError.keyUnavailable("当前读取到的私密区密钥与已加载密钥不一致，已拒绝覆盖原密文")
            }
            do {
                let sealed = try AES.GCM.SealedBox(combined: existingEncrypted)
                _ = try AES.GCM.open(sealed, using: key)
            } catch {
                throw VaultStorageError.decryptFailed("当前密钥无法解密现有 vault.enc，已拒绝覆盖以保护原数据")
            }
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let plaintext: Data
        let combined: Data
        do {
            plaintext = try encoder.encode(items)
            let sealedBox = try AES.GCM.seal(plaintext, using: key)
            guard let bytes = sealedBox.combined else {
                throw VaultStorageError.writeFailed("AES-GCM 封装失败")
            }
            combined = bytes
        } catch let error as VaultStorageError {
            throw error
        } catch {
            throw VaultStorageError.writeFailed("加密私密区数据失败：\(error.localizedDescription)")
        }

        try writeAtomicPrivateFile(combined, to: vaultFileURL)
        loadedKeyBytes.withLock { $0 = currentKeyData }
    }

    // MARK: - 密钥管理（读路径严禁建新或覆写）

    private enum KeychainReadStatus {
        case found(Data)
        case notFound
        case unavailable(OSStatus)
    }

    private func loadExistingKeyOnly() throws -> SymmetricKey? {
        if !paths.isCustomDataDir {
            switch readKeyFromKeychain() {
            case .found(let data):
                return SymmetricKey(data: data)
            case .notFound:
                break
            case .unavailable(let status):
                // Keychain 存在错误/拒绝访问/锁定等暂时不可用情况：严禁静默切到本地历史 .vault.key，防止双密钥错写覆盖原密文！
                throw VaultStorageError.keyUnavailable("系统钥匙串暂不可访问（OSStatus=\(status)），已暂停私密区写入以保护原密钥与密文")
            }
        }

        if let fallback = try readFallbackKeyIfExists() {
            return SymmetricKey(data: fallback)
        }
        return nil
    }

    private func createAndStoreNewKey() throws -> SymmetricKey {
        let newKey = SymmetricKey(size: .bits256)
        let rawData = newKey.withUnsafeBytes { Data($0) }

        if paths.isCustomDataDir {
            try writeAtomicPrivateFile(rawData, to: fallbackKeyURL)
            return newKey
        }

        let status = addKeyToKeychainWithoutOverwrite(rawData)
        if status == errSecSuccess {
            return newKey
        }
        if status == errSecDuplicateItem {
            throw VaultStorageError.keyUnavailable("钥匙串中已存在主密钥，拒绝覆盖现有密钥")
        }
        // 仅在无 Keychain 环境降级写入 0600 本地密钥文件
        try writeAtomicPrivateFile(rawData, to: fallbackKeyURL)
        return newKey
    }

    private func readFallbackKeyIfExists() throws -> Data? {
        guard let data = try readRegularFileIfExists(at: fallbackKeyURL) else {
            return nil
        }
        guard data.count == 32 else {
            throw VaultStorageError.keyUnavailable("本地降级密钥文件长度异常（\(data.count) 字节），已拒绝覆盖")
        }
        return data
    }

    private func readKeyFromKeychain() -> KeychainReadStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            if let data = result as? Data, data.count == 32 {
                return .found(data)
            }
            return .unavailable(errSecDecode)
        }
        if status == errSecItemNotFound {
            return .notFound
        }
        return .unavailable(status)
    }

    private func addKeyToKeychainWithoutOverwrite(_ data: Data) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        return SecItemAdd(query as CFDictionary, nil)
    }

    // MARK: - 私有文件安全读写（O_NOFOLLOW + 0600 + 原子替换）

    private func readRegularFileIfExists(at url: URL) throws -> Data? {
        let path = url.path
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let err = errno
            if err == ENOENT { return nil }
            throw VaultStorageError.readFailed("无法读取文件：\(path)（errno=\(err)）")
        }
        defer { _ = close(fd) }

        var st = stat()
        if fstat(fd, &st) != 0 {
            throw VaultStorageError.readFailed("无法获取文件状态：\(path)（errno=\(errno)）")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == geteuid() else {
            throw VaultStorageError.readFailed("拒绝读取非本用户普通文件：\(path)")
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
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
                throw VaultStorageError.readFailed("读取文件失败：\(path)（errno=\(err)）")
            }
        }
        return data
    }

    private func writeAtomicPrivateFile(_ data: Data, to targetURL: URL) throws {
        let tmpURL = paths.baseDir.appendingPathComponent(".\(targetURL.lastPathComponent).tmp.\(getpid()).\(UUID().uuidString)")
        let tmpPath = tmpURL.path
        let fd = open(tmpPath, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if fd < 0 {
            throw VaultStorageError.writeFailed("创建临时私密文件失败（errno=\(errno)）")
        }

        var committed = false
        var fdOpen = true
        defer {
            if fdOpen { _ = close(fd) }
            if !committed { _ = unlink(tmpPath) }
        }

        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    throw VaultStorageError.writeFailed("写入私密文件失败（errno=\(err)）")
                } else {
                    throw VaultStorageError.writeFailed("写入私密文件返回 0 字节")
                }
            }
        }

        _ = fchmod(fd, 0o600)
        if fsync(fd) != 0 {
            throw VaultStorageError.writeFailed("同步私密文件失败（errno=\(errno)）")
        }
        fdOpen = false
        if close(fd) != 0 {
            throw VaultStorageError.writeFailed("关闭私密文件失败（errno=\(errno)）")
        }
        if rename(tmpPath, targetURL.path) != 0 {
            throw VaultStorageError.writeFailed("原子替换私密文件失败（errno=\(errno)）")
        }
        committed = true
    }
}
