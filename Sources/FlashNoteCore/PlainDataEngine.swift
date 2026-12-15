import Foundation

package enum TaskListScope: Codable, Equatable, Sendable {
    case today
    case day(String)
    case all
}

package enum TaskDoneOutcome: Equatable, Sendable {
    case updated(TaskItem)
    case alreadyDone(TaskItem)

    package var task: TaskItem {
        switch self {
        case .updated(let item), .alreadyDone(let item):
            return item
        }
    }

    package var wasAlreadyDone: Bool {
        if case .alreadyDone = self { return true }
        return false
    }
}

/// 无状态纯业务引擎：GUI、IPC 与离线 CLI 共用同一套校验、排序与变更规则
package enum PlainDataEngine {
    package static let maxBatchTaskCount = 500

    /// 归一化用户显式指定的标签：去除首尾空白；若以 `#` 开头去掉一个前导 `#` 再去空白；空值报错
    package static func normalizeExplicitTag(_ raw: String) throws -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned = String(cleaned.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else {
            throw FlashNoteError.invalidArgument("标签不能为空（请提供非空标签名称）")
        }
        return cleaned
    }

    /// 校验任务写入日期（仅允许合法的 YYYY-MM-DD，且不可晚于今天）
    package static func resolveTaskDayKey(_ requestedDay: String?, now: Date = Date()) throws -> String {
        let today = DateKeyHelper.todayKey(now: now)
        guard let requestedDay else { return today }
        let trimmed = requestedDay.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DateKeyHelper.isValidDayKey(trimmed) else {
            throw FlashNoteError.invalidDate(requestedDay)
        }
        guard trimmed <= today else {
            throw FlashNoteError.futureDateNotAllowed(trimmed)
        }
        return trimmed
    }

    /// 批量新增任务（全量前置校验，任一条非法则整批拒绝、不部分写入）
    package static func addTasks(
        to bundle: inout PlainDataBundle,
        texts: [String],
        dayKey requestedDay: String? = nil,
        done: Bool = false,
        now: Date = Date()
    ) throws -> [TaskItem] {
        guard !texts.isEmpty else {
            throw FlashNoteError.emptyInput("请至少提供一条非空任务内容")
        }
        guard texts.count <= maxBatchTaskCount else {
            throw FlashNoteError.invalidArgument("单次最多批量添加 \(maxBatchTaskCount) 条任务（当前 \(texts.count) 条）")
        }

        let targetDay = try resolveTaskDayKey(requestedDay, now: now)
        var cleanedTexts: [String] = []
        cleanedTexts.reserveCapacity(texts.count)
        for raw in texts {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw FlashNoteError.emptyInput("任务内容不能为空或纯空白")
            }
            cleanedTexts.append(trimmed)
        }

        let created = cleanedTexts.map { text in
            TaskItem(
                text: text,
                isDone: done,
                dayKey: targetDay,
                createdAt: now,
                completedAt: done ? now : nil
            )
        }
        bundle.tasks.insert(contentsOf: created, at: 0)
        return created
    }

    /// 按范围与完成态筛选并排序任务
    package static func listTasks(
        from bundle: PlainDataBundle,
        scope: TaskListScope,
        doneOnly: Bool = false,
        now: Date = Date()
    ) throws -> [TaskItem] {
        let today = DateKeyHelper.todayKey(now: now)
        let filtered: [TaskItem]
        switch scope {
        case .today:
            filtered = bundle.tasks.filter { $0.dayKey == today }
        case .day(let rawDay):
            let trimmed = rawDay.trimmingCharacters(in: .whitespacesAndNewlines)
            guard DateKeyHelper.isValidDayKey(trimmed) else {
                throw FlashNoteError.invalidDate(rawDay)
            }
            filtered = bundle.tasks.filter { $0.dayKey == trimmed }
        case .all:
            filtered = bundle.tasks
        }

        let statusFiltered = doneOnly ? filtered.filter(\.isDone) : filtered
        switch scope {
        case .today, .day:
            return statusFiltered.sorted { lhs, rhs in
                if lhs.isDone != rhs.isDone { return !lhs.isDone }
                return lhs.createdAt > rhs.createdAt
            }
        case .all:
            return statusFiltered.sorted { lhs, rhs in
                if lhs.dayKey != rhs.dayKey { return lhs.dayKey > rhs.dayKey }
                if lhs.isDone != rhs.isDone { return !lhs.isDone }
                return lhs.createdAt > rhs.createdAt
            }
        }
    }

    /// 将指定任务标记为已完成（支持完整 UUID 或至少 4 位十六进制唯一前缀；已完成时幂等保留原 completedAt）
    package static func markTaskDone(
        in bundle: inout PlainDataBundle,
        idQuery: String,
        now: Date = Date()
    ) throws -> TaskDoneOutcome {
        let trimmed = idQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw FlashNoteError.invalidTaskID(idQuery)
        }

        let normalized = trimmed.lowercased()
        let hexOnly = normalized.filter { $0 != "-" }
        let isValidHexChars = normalized.allSatisfy { ch in
            (ch >= "0" && ch <= "9") || (ch >= "a" && ch <= "f") || ch == "-"
        }
        guard isValidHexChars, hexOnly.count >= 4, normalized.count <= 36 else {
            throw FlashNoteError.invalidTaskID(idQuery)
        }

        // 先尝试完整 UUID 精确匹配
        if let exactUUID = UUID(uuidString: trimmed),
           let idx = bundle.tasks.firstIndex(where: { $0.id == exactUUID }) {
            return applyMarkDone(in: &bundle, index: idx, now: now)
        }

        // 前缀匹配（允许用户提供带连字符或不带连字符的十六进制前缀）
        let matchedIndices = bundle.tasks.indices.filter { idx in
            let full = bundle.tasks[idx].id.uuidString.lowercased()
            if normalized.contains("-") {
                return full.hasPrefix(normalized)
            }
            let compact = full.replacingOccurrences(of: "-", with: "")
            return compact.hasPrefix(hexOnly)
        }

        guard !matchedIndices.isEmpty else {
            throw FlashNoteError.taskNotFound(trimmed)
        }
        if matchedIndices.count > 1 {
            let candidates = matchedIndices.map { String(bundle.tasks[$0].id.uuidString.prefix(8)) }
            throw FlashNoteError.taskIDAmbiguous(trimmed, candidates: candidates)
        }
        return applyMarkDone(in: &bundle, index: matchedIndices[0], now: now)
    }

    private static func applyMarkDone(
        in bundle: inout PlainDataBundle,
        index: Int,
        now: Date
    ) -> TaskDoneOutcome {
        if bundle.tasks[index].isDone {
            return .alreadyDone(bundle.tasks[index])
        }
        bundle.tasks[index].isDone = true
        bundle.tasks[index].completedAt = now
        return .updated(bundle.tasks[index])
    }

    /// 新增随手记：显式指定 tag 时保留原始正文不二次提取 #标签；未指定 tag 时复用 AutoTagger
    package static func addNote(
        to bundle: inout PlainDataBundle,
        content rawContent: String,
        tag explicitTag: String? = nil,
        pinned: Bool = false,
        now: Date = Date()
    ) throws -> NoteItem {
        let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw FlashNoteError.emptyInput("随手记内容不能为空")
        }

        let finalTag: String
        let finalContent: String
        if let explicitTag {
            finalTag = try normalizeExplicitTag(explicitTag)
            finalContent = trimmed
        } else {
            let parsed = AutoTagger.extractTagAndContent(trimmed)
            finalTag = parsed.tag
            finalContent = parsed.content
        }

        let item = NoteItem(
            content: finalContent,
            tag: finalTag,
            isPinned: pinned,
            updatedAt: now
        )
        bundle.notes.insert(item, at: 0)
        return item
    }

    /// 列出随手记（可选按标签筛选，置顶优先 + updatedAt 降序）
    package static func listNotes(
        from bundle: PlainDataBundle,
        tag rawTag: String? = nil
    ) throws -> [NoteItem] {
        let filterTag: String?
        if let rawTag {
            filterTag = try normalizeExplicitTag(rawTag)
        } else {
            filterTag = nil
        }

        return bundle.notes
            .filter { filterTag == nil || $0.tag == filterTag }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    // MARK: - GUI 共用原子变更操作（确保所有 GUI 写操作也统一走事务）

    package static func toggleTask(in bundle: inout PlainDataBundle, id: UUID, now: Date = Date()) -> Bool {
        guard let idx = bundle.tasks.firstIndex(where: { $0.id == id }) else { return false }
        bundle.tasks[idx].isDone.toggle()
        bundle.tasks[idx].completedAt = bundle.tasks[idx].isDone ? now : nil
        return true
    }

    package static func deleteTask(in bundle: inout PlainDataBundle, id: UUID) -> Bool {
        let before = bundle.tasks.count
        bundle.tasks.removeAll { $0.id == id }
        return bundle.tasks.count != before
    }

    package static func updateTask(in bundle: inout PlainDataBundle, id: UUID, text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let idx = bundle.tasks.firstIndex(where: { $0.id == id }),
              bundle.tasks[idx].text != clean else { return false }
        bundle.tasks[idx].text = clean
        return true
    }

    package static func carryOverTaskToToday(in bundle: inout PlainDataBundle, id: UUID, now: Date = Date()) -> Bool {
        guard let idx = bundle.tasks.firstIndex(where: { $0.id == id }) else { return false }
        bundle.tasks[idx].dayKey = DateKeyHelper.todayKey(now: now)
        bundle.tasks[idx].isDone = false
        bundle.tasks[idx].completedAt = nil
        return true
    }

    package static func toggleNotePin(in bundle: inout PlainDataBundle, id: UUID) -> Bool {
        guard let idx = bundle.notes.firstIndex(where: { $0.id == id }) else { return false }
        bundle.notes[idx].isPinned.toggle()
        return true
    }

    package static func updateNoteTag(in bundle: inout PlainDataBundle, id: UUID, newTag: String, now: Date = Date()) -> Bool {
        guard let clean = try? normalizeExplicitTag(newTag),
              let idx = bundle.notes.firstIndex(where: { $0.id == id }) else { return false }
        bundle.notes[idx].tag = clean
        bundle.notes[idx].updatedAt = now
        return true
    }

    package static func updateNoteContent(in bundle: inout PlainDataBundle, id: UUID, content: String, now: Date = Date()) -> Bool {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let idx = bundle.notes.firstIndex(where: { $0.id == id }),
              bundle.notes[idx].content != clean else { return false }
        bundle.notes[idx].content = clean
        bundle.notes[idx].updatedAt = now
        return true
    }

    package static func deleteNote(in bundle: inout PlainDataBundle, id: UUID) -> Bool {
        let before = bundle.notes.count
        bundle.notes.removeAll { $0.id == id }
        return bundle.notes.count != before
    }
}
