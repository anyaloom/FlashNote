import Foundation
import CryptoKit
import Security

final class StorageService: Sendable {
    private let baseDir: URL
    private let plainFileURL: URL
    private let vaultFileURL: URL
    private let fallbackKeyURL: URL
    private let keychainService = "com.aurora.flashnote.vaultkey"
    private let keychainAccount = "master-aes256-key"

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.baseDir = appSupport.appendingPathComponent("FlashNote", isDirectory: true)
        self.plainFileURL = baseDir.appendingPathComponent("data.json")
        self.vaultFileURL = baseDir.appendingPathComponent("vault.enc")
        self.fallbackKeyURL = baseDir.appendingPathComponent(".vault.key")
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
    }

    // MARK: - 普通数据（任务 + 随手记）
    func loadPlainData() -> PlainDataBundle {
        guard let data = try? Data(contentsOf: plainFileURL),
              let bundle = try? JSONDecoder.iso8601.decode(PlainDataBundle.self, from: data) else {
            return PlainDataBundle(tasks: [], notes: [])
        }
        return bundle
    }

    func savePlainData(_ bundle: PlainDataBundle) {
        guard let data = try? JSONEncoder.iso8601Pretty.encode(bundle) else { return }
        try? data.write(to: plainFileURL, options: .atomic)
    }

    // MARK: - 加密私密数据（AES-GCM 256）
    func loadVaultItems() -> [VaultItem] {
        guard let encrypted = try? Data(contentsOf: vaultFileURL),
              let key = loadOrCreateSymmetricKey(),
              let sealedBox = try? AES.GCM.SealedBox(combined: encrypted),
              let decrypted = try? AES.GCM.open(sealedBox, using: key),
              let items = try? JSONDecoder.iso8601.decode([VaultItem].self, from: decrypted) else {
            return []
        }
        return items
    }

    func saveVaultItems(_ items: [VaultItem]) {
        guard let key = loadOrCreateSymmetricKey(),
              let plaintext = try? JSONEncoder.iso8601Pretty.encode(items),
              let sealedBox = try? AES.GCM.seal(plaintext, using: key),
              let combined = sealedBox.combined else {
            return
        }
        try? combined.write(to: vaultFileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultFileURL.path)
    }

    // MARK: - 密钥管理（优先 Keychain，不可用时降级为 0600 本地密钥文件）
    private func loadOrCreateSymmetricKey() -> SymmetricKey? {
        if let keyData = readKeyFromKeychain() {
            return SymmetricKey(data: keyData)
        }
        if let keyData = try? Data(contentsOf: fallbackKeyURL), keyData.count == 32 {
            return SymmetricKey(data: keyData)
        }
        let newKey = SymmetricKey(size: .bits256)
        let rawData = newKey.withUnsafeBytes { Data($0) }
        if !saveKeyToKeychain(rawData) {
            try? rawData.write(to: fallbackKeyURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackKeyURL.path)
        }
        return newKey
    }

    private func readKeyFromKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else {
            return nil
        }
        return data
    }

    private func saveKeyToKeychain(_ data: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        SecItemDelete(query as CFDictionary)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }
}

private extension JSONEncoder {
    static var iso8601Pretty: JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }
}

private extension JSONDecoder {
    static var iso8601: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }
}
