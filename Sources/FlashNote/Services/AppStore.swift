import Foundation
import LocalAuthentication
import SwiftUI

enum MainTab: String, CaseIterable {
    case tasks
    case notes
    case vault
}

enum TaskViewMode: String {
    case today
    case history
}

struct TaskHistoryGroup: Identifiable {
    let dayKey: String
    let label: String
    let items: [TaskItem]
    var id: String { dayKey }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var activeTab: MainTab = .tasks
    @Published var taskViewMode: TaskViewMode = .today
    @Published var historyOnlyDone: Bool = true
    @Published var noteTagFilter: String = "全部"

    @Published var isPinned: Bool = false
    @Published var isSearchMode: Bool = false
    @Published var searchQuery: String = ""
    @Published var quickInputText: String = ""

    @Published var isVaultUnlocked: Bool = false
    @Published var showAddVaultForm: Bool = false
    @Published var expandedVaultIds: Set<UUID> = []

    @Published var tasks: [TaskItem] = []
    @Published var notes: [NoteItem] = []
    @Published var vaultItems: [VaultItem] = []

    @Published var toastMessage: String? = nil

    private let storage = StorageService()
    private let clipboard = ClipboardService()
    private var toastTask: Task<Void, Never>?

    var onPinChanged: ((Bool) -> Void)?
    var onRequestClose: (() -> Void)?
    var onPendingCountChanged: ((Int) -> Void)?

    init() {
        let plain = storage.loadPlainData()
        self.tasks = plain.tasks
        self.notes = plain.notes
        self.vaultItems = storage.loadVaultItems()
        // 首次使用若无任何密码条目，默认先解锁方便直接添加；已有密码条目时默认锁定保护隐私
        self.isVaultUnlocked = self.vaultItems.isEmpty
    }

    // MARK: - Toast
    func showToast(_ message: String) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                toastMessage = nil
            }
        }
    }

    // MARK: - 置顶切换
    func togglePin() {
        isPinned.toggle()
        onPinChanged?(isPinned)
        showToast(isPinned ? "已固定在最前" : "已取消置顶")
    }

    // MARK: - 顶部极速输入提交
    func submitQuickInput() {
        let trimmed = quickInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSearchMode else { return }

        switch activeTab {
        case .tasks:
            taskViewMode = .today
            let item = TaskItem(text: trimmed, dayKey: DateKeyHelper.todayKey())
            tasks.insert(item, at: 0)
            quickInputText = ""
            savePlain()
            showToast("已记入今日任务")
        case .notes:
            let parsed = AutoTagger.extractTagAndContent(trimmed)
            let item = NoteItem(content: parsed.content, tag: parsed.tag)
            notes.insert(item, at: 0)
            noteTagFilter = "全部"
            quickInputText = ""
            savePlain()
            showToast("已保存到 #\(parsed.tag)")
        case .vault:
            if !isVaultUnlocked {
                authenticateVault()
            } else {
                showAddVaultForm = true
            }
        }
    }

    // MARK: - 任务计算与操作
    var todayTasks: [TaskItem] {
        let key = DateKeyHelper.todayKey()
        return tasks
            .filter { $0.dayKey == key }
            .sorted { lhs, rhs in
                if lhs.isDone != rhs.isDone { return !lhs.isDone }
                return lhs.createdAt > rhs.createdAt
            }
    }

    var todayDoneCount: Int {
        todayTasks.filter(\.isDone).count
    }

    var todayPendingCount: Int {
        todayTasks.filter { !$0.isDone }.count
    }

    var historyGroups: [TaskHistoryGroup] {
        let todayKey = DateKeyHelper.todayKey()
        let past = tasks.filter { $0.dayKey < todayKey }
        let grouped = Dictionary(grouping: past, by: \.dayKey)
        return grouped.keys.sorted(by: >).compactMap { key in
            guard let items = grouped[key] else { return nil }
            let sorted = items.sorted { lhs, rhs in
                if lhs.isDone != rhs.isDone { return lhs.isDone }
                return (lhs.completedAt ?? lhs.createdAt) < (rhs.completedAt ?? rhs.createdAt)
            }
            let visible = historyOnlyDone ? sorted.filter(\.isDone) : sorted
            guard !visible.isEmpty else { return nil }
            return TaskHistoryGroup(
                dayKey: key,
                label: DateKeyHelper.formatDayLabel(key),
                items: visible
            )
        }
    }

    var totalHistoryDoneCount: Int {
        let todayKey = DateKeyHelper.todayKey()
        return tasks.filter { $0.dayKey < todayKey && $0.isDone }.count
    }

    func toggleTask(_ id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].isDone.toggle()
        tasks[idx].completedAt = tasks[idx].isDone ? Date() : nil
        savePlain()
    }

    func deleteTask(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        savePlain()
    }

    func updateTask(_ id: UUID, text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard tasks[idx].text != clean else { return }
        tasks[idx].text = clean
        savePlain()
        showToast("已更新任务")
    }

    func carryOverTaskToToday(_ id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].dayKey = DateKeyHelper.todayKey()
        tasks[idx].isDone = false
        tasks[idx].completedAt = nil
        taskViewMode = .today
        savePlain()
        showToast("已顺延到今日任务")
    }

    func copyTodayDoneAs123() {
        let done = todayTasks.filter(\.isDone)
        guard !done.isEmpty else {
            showToast("今天还没有已完成的任务")
            return
        }
        let text = done.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n")
        clipboard.copy(text)
        showToast("已复制 \(done.count) 条（1.2.3）")
    }

    func copyDayDoneAs123(dayKey: String, label: String) {
        let done = tasks.filter { $0.dayKey == dayKey && $0.isDone }
        guard !done.isEmpty else { return }
        let text = done.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n")
        clipboard.copy(text)
        showToast("已复制「\(label)」\(done.count) 条")
    }

    func copyAllHistoryDoneAs123() {
        let done = historyGroups.flatMap { $0.items.filter(\.isDone) }
        guard !done.isEmpty else {
            showToast("暂无历史已完成任务")
            return
        }
        let text = done.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n")
        clipboard.copy(text)
        showToast("已汇总复制 \(done.count) 条（1.2.3）")
    }

    // MARK: - 随手记操作
    var availableNoteTags: [String] {
        var tags: [String] = []
        for n in notes where !tags.contains(n.tag) {
            tags.append(n.tag)
        }
        return ["全部"] + tags
    }

    var filteredNotes: [NoteItem] {
        notes
            .filter { noteTagFilter == "全部" || $0.tag == noteTagFilter }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    func toggleNotePin(_ id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].isPinned.toggle()
        savePlain()
    }

    func updateNoteTag(_ id: UUID, newTag: String) {
        let clean = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].tag = clean
        notes[idx].updatedAt = Date()
        savePlain()
    }

    func updateNoteContent(_ id: UUID, content: String) {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        guard notes[idx].content != clean else { return }
        notes[idx].content = clean
        notes[idx].updatedAt = Date()
        savePlain()
        showToast("已更新随手记")
    }

    func copyNote(_ item: NoteItem) {
        clipboard.copy(item.content)
        showToast("已复制")
    }

    func deleteNote(_ id: UUID) {
        notes.removeAll { $0.id == id }
        savePlain()
    }

    // MARK: - 私密区操作
    func authenticateVault() {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁闪记私密区以查看和复制密码") { [weak self] success, _ in
                Task { @MainActor in
                    guard let self else { return }
                    if success {
                        self.isVaultUnlocked = true
                        self.showToast("已解锁")
                    } else {
                        self.showToast("验证未通过")
                    }
                }
            }
        } else {
            // 无生物识别/系统密码环境直接解锁
            isVaultUnlocked = true
            showToast("已解锁")
        }
    }

    func lockVault() {
        isVaultUnlocked = false
        expandedVaultIds.removeAll()
        showAddVaultForm = false
        showToast("私密区已锁定")
    }

    func addVaultItem(title: String, content: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanContent.isEmpty else { return }
        let item = VaultItem(title: cleanTitle, content: cleanContent)
        vaultItems.insert(item, at: 0)
        expandedVaultIds.insert(item.id)
        showAddVaultForm = false
        saveVault()
        showToast("已加密保存")
    }

    func updateVaultItem(_ id: UUID, title: String, content: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanContent.isEmpty,
              let idx = vaultItems.firstIndex(where: { $0.id == id }) else { return }
        vaultItems[idx].title = cleanTitle
        vaultItems[idx].content = cleanContent
        vaultItems[idx].updatedAt = Date()
        saveVault()
        showToast("已加密更新")
    }

    func toggleVaultExpand(_ id: UUID) {
        if expandedVaultIds.contains(id) {
            expandedVaultIds.remove(id)
        } else {
            expandedVaultIds.insert(id)
        }
    }

    func copySecret(_ value: String, label: String? = nil) {
        clipboard.copy(value, autoClearAfter: 30)
        if let label, !label.isEmpty {
            showToast("已复制\(label)（30 秒后清空）")
        } else {
            showToast("已复制（30 秒后清空）")
        }
    }

    func deleteVaultItem(_ id: UUID) {
        vaultItems.removeAll { $0.id == id }
        expandedVaultIds.remove(id)
        saveVault()
    }

    // MARK: - 全局搜索
    struct SearchHit: Identifiable {
        let id = UUID()
        let badge: String
        let title: String
        let subtitle: String
        let copyValue: String?
        let isSecret: Bool
    }

    var searchResults: [SearchHit] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var hits: [SearchHit] = []
        let todayKey = DateKeyHelper.todayKey()

        for t in tasks {
            if q.isEmpty || t.text.lowercased().contains(q) {
                let badge = t.dayKey == todayKey ? "今日" : "历史"
                let status = t.isDone ? "已完成 \(DateKeyHelper.formatTime(t.completedAt))" : "待完成"
                let sub = t.dayKey == todayKey ? status : "\(DateKeyHelper.formatDayLabel(t.dayKey)) · \(status)"
                hits.append(SearchHit(badge: badge, title: t.text, subtitle: sub, copyValue: t.text, isSecret: false))
            }
        }
        for n in notes {
            if q.isEmpty || n.content.lowercased().contains(q) || n.tag.lowercased().contains(q) {
                hits.append(SearchHit(badge: "#\(n.tag)", title: n.content, subtitle: DateKeyHelper.formatRelativeTime(n.updatedAt), copyValue: n.content, isSecret: false))
            }
        }
        for v in vaultItems {
            if q.isEmpty || v.title.lowercased().contains(q) {
                hits.append(SearchHit(
                    badge: "密码",
                    title: v.title,
                    subtitle: isVaultUnlocked ? "••••••••" : "已锁定",
                    copyValue: isVaultUnlocked ? v.content : nil,
                    isSecret: true
                ))
            }
        }
        return hits
    }

    func copySearchHit(_ hit: SearchHit) {
        guard let val = hit.copyValue else { return }
        if hit.isSecret {
            copySecret(val)
        } else {
            clipboard.copy(val)
            showToast("已复制")
        }
    }

    // MARK: - 持久化
    private func savePlain() {
        storage.savePlainData(PlainDataBundle(tasks: tasks, notes: notes))
        onPendingCountChanged?(todayPendingCount)
    }

    private func saveVault() {
        storage.saveVaultItems(vaultItems)
    }
}
