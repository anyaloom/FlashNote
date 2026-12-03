import Foundation

// MARK: - 任务模型
struct TaskItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var text: String
    var isDone: Bool = false
    /// 任务所属日期，格式 yyyy-MM-dd
    var dayKey: String
    var createdAt: Date = Date()
    var completedAt: Date? = nil
}

// MARK: - 随手记模型
struct NoteItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var content: String
    var tag: String
    var isPinned: Bool = false
    var updatedAt: Date = Date()
}

// MARK: - 私密/密码条目（自由多行文本）
struct VaultItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var content: String
    var updatedAt: Date = Date()
}

// MARK: - 解析私密行（如 "密码：QaAdmin@8848"）
struct ParsedSecretLine: Identifiable, Equatable {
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

// MARK: - 普通数据持久化包
struct PlainDataBundle: Codable {
    var tasks: [TaskItem]
    var notes: [NoteItem]
}

// MARK: - 日期与标签工具
enum DateKeyHelper {
    private static let dayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "zh_CN")
        return df
    }()

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        df.locale = Locale(identifier: "zh_CN")
        return df
    }()

    private static let displayDayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "M月d日 · E"
        df.locale = Locale(identifier: "zh_CN")
        return df
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "M月d日 HH:mm"
        df.locale = Locale(identifier: "zh_CN")
        return df
    }()

    static func todayKey() -> String {
        dayFormatter.string(from: Date())
    }

    static func key(for date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func formatTime(_ date: Date?) -> String {
        guard let date else { return "" }
        return timeFormatter.string(from: date)
    }

    static func formatMonthDayTime(_ date: Date) -> String {
        monthDayTimeFormatter.string(from: date)
    }

    static func formatDayLabel(_ dayKey: String) -> String {
        let cal = Calendar.current
        guard let date = dayFormatter.date(from: dayKey) else { return dayKey }
        if cal.isDateInToday(date) {
            return "今天 · \(displayDayFormatter.string(from: date))"
        }
        if cal.isDateInYesterday(date) {
            return "昨天 · \(displayDayFormatter.string(from: date))"
        }
        return displayDayFormatter.string(from: date)
    }

    static func formatRelativeTime(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return "今天 \(timeFormatter.string(from: date))"
        }
        if cal.isDateInYesterday(date) {
            return "昨天 \(timeFormatter.string(from: date))"
        }
        let df = DateFormatter()
        df.dateFormat = "MM-dd"
        return df.string(from: date)
    }
}

enum AutoTagger {
    /// 支持手动 "#标签 内容"，否则自动识别 #地址 / #命令 / #备忘
    static func extractTagAndContent(_ raw: String) -> (tag: String, content: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("#") {
            let parts = trimmed.dropFirst().split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            if parts.count == 2 {
                let customTag = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let body = String(parts[1]).trimmingCharacters(in: .whitespaces)
                if !customTag.isEmpty && !body.isEmpty {
                    return (customTag, body)
                }
            }
        }

        let lower = trimmed.lowercased()
        if lower.contains("http://") || lower.contains("https://") || lower.contains("localhost:") {
            return ("地址", trimmed)
        }

        let commandPrefixes = [
            "ssh ", "git ", "docker ", "kubectl ", "curl ", "brew ",
            "npm ", "pnpm ", "yarn ", "python", "swift ", "mvn ",
            "gradle", "select ", "sudo ", "chmod ", "lsof ", "tar ", "scp "
        ]
        if commandPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return ("命令", trimmed)
        }

        return ("备忘", trimmed)
    }
}
