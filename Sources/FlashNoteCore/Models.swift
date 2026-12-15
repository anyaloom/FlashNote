import Foundation

// MARK: - 任务模型
package struct TaskItem: Identifiable, Codable, Equatable, Sendable {
    package var id: UUID
    package var text: String
    package var isDone: Bool
    /// 任务所属日期，格式 yyyy-MM-dd
    package var dayKey: String
    package var createdAt: Date
    package var completedAt: Date?

    package init(
        id: UUID = UUID(),
        text: String,
        isDone: Bool = false,
        dayKey: String,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.text = text
        self.isDone = isDone
        self.dayKey = dayKey
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}

// MARK: - 随手记模型
package struct NoteItem: Identifiable, Codable, Equatable, Sendable {
    package var id: UUID
    package var content: String
    package var tag: String
    package var isPinned: Bool
    package var updatedAt: Date

    package init(
        id: UUID = UUID(),
        content: String,
        tag: String,
        isPinned: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.content = content
        self.tag = tag
        self.isPinned = isPinned
        self.updatedAt = updatedAt
    }
}

// MARK: - 普通数据持久化包
package struct PlainDataBundle: Codable, Equatable, Sendable {
    package var tasks: [TaskItem]
    package var notes: [NoteItem]

    package init(tasks: [TaskItem] = [], notes: [NoteItem] = []) {
        self.tasks = tasks
        self.notes = notes
    }
}

// MARK: - 日期与标签工具
package enum DateKeyHelper {
    /// 存储日期统一使用公历 + en_US_POSIX + 本机时区 + 非宽松解析
    private static let dayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.autoupdatingCurrent
        df.isLenient = false
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "zh_CN")
        df.timeZone = TimeZone.autoupdatingCurrent
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let displayDayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "zh_CN")
        df.timeZone = TimeZone.autoupdatingCurrent
        df.dateFormat = "M月d日 · E"
        return df
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "zh_CN")
        df.timeZone = TimeZone.autoupdatingCurrent
        df.dateFormat = "M月d日 HH:mm"
        return df
    }()

    private static let monthDayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.autoupdatingCurrent
        df.dateFormat = "MM-dd"
        return df
    }()

    /// 严格校验 10 位 ASCII YYYY-MM-DD 格式及真实公历存在性（拒绝 2026-02-30 等非法日期）
    package static func isValidDayKey(_ raw: String) -> Bool {
        let bytes = Array(raw.utf8)
        guard bytes.count == 10 else { return false }
        for idx in 0..<10 {
            if idx == 4 || idx == 7 {
                guard bytes[idx] == 0x2D else { return false } // '-'
            } else {
                guard bytes[idx] >= 0x30 && bytes[idx] <= 0x39 else { return false } // '0'-'9'
            }
        }
        guard let date = dayFormatter.date(from: raw) else { return false }
        return dayFormatter.string(from: date) == raw
    }

    package static func todayKey(now: Date = Date()) -> String {
        dayFormatter.string(from: now)
    }

    package static func key(for date: Date) -> String {
        dayFormatter.string(from: date)
    }

    package static func formatTime(_ date: Date?) -> String {
        guard let date else { return "" }
        return timeFormatter.string(from: date)
    }

    package static func formatMonthDayTime(_ date: Date) -> String {
        monthDayTimeFormatter.string(from: date)
    }

    package static func formatDayLabel(_ dayKey: String) -> String {
        let cal = Calendar.current
        guard isValidDayKey(dayKey), let date = dayFormatter.date(from: dayKey) else { return dayKey }
        if cal.isDateInToday(date) {
            return "今天 · \(displayDayFormatter.string(from: date))"
        }
        if cal.isDateInYesterday(date) {
            return "昨天 · \(displayDayFormatter.string(from: date))"
        }
        return displayDayFormatter.string(from: date)
    }

    package static func formatRelativeTime(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return "今天 \(timeFormatter.string(from: date))"
        }
        if cal.isDateInYesterday(date) {
            return "昨天 \(timeFormatter.string(from: date))"
        }
        return monthDayFormatter.string(from: date)
    }
}

package enum AutoTagger {
    /// 支持手动 "#标签 内容"，否则自动识别 #地址 / #命令 / #备忘
    package static func extractTagAndContent(_ raw: String) -> (tag: String, content: String) {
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
