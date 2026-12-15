import Foundation

// MARK: - 私密/密码条目（仅限 GUI App 内部，严禁暴露给 FlashNoteCore 或 CLI/IPC）
struct VaultItem: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var title: String
    var content: String
    var updatedAt: Date = Date()
}

// MARK: - 解析私密行（如 "密码：QaAdmin@8848"）
struct ParsedSecretLine: Identifiable, Equatable, Sendable {
    let id: Int
    let label: String
    let value: String
    let hasLabel: Bool
    let isSensitiveKey: Bool

    static func parseAll(_ content: String) -> [ParsedSecretLine] {
        let rawLines = content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let sensitiveKeywords = ["密码", "pass", "pwd", "token", "secret", "key", "私钥", "密钥"]

        return rawLines.enumerated().map { idx, line in
            let lower = line.lowercased()
            if !lower.hasPrefix("http://"), !lower.hasPrefix("https://"),
               let colonRange = line.rangeOfCharacter(from: CharacterSet(charactersIn: ":：")) {
                let prefix = String(line[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let suffix = String(line[colonRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !prefix.isEmpty, prefix.count <= 12, !suffix.isEmpty {
                    let prefixLower = prefix.lowercased()
                    let isSens = sensitiveKeywords.contains { prefixLower.contains($0) }
                    return ParsedSecretLine(id: idx, label: prefix, value: suffix, hasLabel: true, isSensitiveKey: isSens)
                }
            }
            return ParsedSecretLine(id: idx, label: "", value: line, hasLabel: false, isSensitiveKey: false)
        }
    }
}
