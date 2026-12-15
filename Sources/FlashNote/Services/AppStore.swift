import FlashNoteCore
import Foundation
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

struct FailedQuickSubmission: Identifiable, Equatable, Sendable {
    let id: UUID
    let tab: MainTab
    let text: String

    init(id: UUID = UUID(), tab: MainTab, text: String) {
        self.id = id
        self.tab = tab
        self.text = text
    }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var activeTab: MainTab = .tasks
    @Published var taskViewMode: TaskViewMode = .today
    @Published var historyOnlyDone: Bool = true
    /// `nil` 表示展示全部标签，避免与用户自定义名为「全部」的标签冲突
    @Published var noteTagFilter: String? = nil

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

    @Published var plainDataError: String? = nil
    @Published var failedQuickSubmissions: [FailedQuickSubmission] = []
    @Published var vaultLoadError: String? = nil
    @Published var toastMessage: String? = nil

    let plainCoordinator: PlainStoreCoordinator
    let vaultStorage: VaultStorageService
    let clipboard = ClipboardService()
    private var toastTask: Task<Void, Never>?
    private var appliedPlainRevision: UInt64 = 0
    private var pendingUIMutationTasks: [UUID: Task<Bool, Never>] = [:]
    var isClosing: Bool = false

    var onPinChanged: ((Bool) -> Void)?
    var onRequestClose: (() -> Void)?
    var onPendingCountChanged: ((Int) -> Void)?

    init(paths: FlashNotePaths) {
        let plainStorage = PlainStorageService(paths: paths)
        self.plainCoordinator = PlainStoreCoordinator(storage: plainStorage)
        self.vaultStorage = VaultStorageService(paths: paths)

        do {
            let plain = try plainStorage.loadPlainData()
            self.tasks = plain.tasks
            self.notes = plain.notes
            self.plainDataError = nil
        } catch {
            self.tasks = []
            self.notes = []
            self.plainDataError = error.localizedDescription
        }

        switch vaultStorage.loadVaultItems() {
        case .loaded(let items):
            self.vaultItems = items
            self.vaultLoadError = nil
            // 始终默认锁定，包括空库首次使用，确保系统认证不可用时不会先写入却无法再解锁
            self.isVaultUnlocked = false
        case .failed(let message):
            self.vaultItems = []
            self.vaultLoadError = message
            self.isVaultUnlocked = false
        }
    }

    // MARK: - 生命周期与外部快照同步
    func snapshotPendingUIMutationTasks() -> [Task<Bool, Never>] {
        Array(pendingUIMutationTasks.values)
    }

    var hasUnresolvedFailedSubmissions: Bool {
        !failedQuickSubmissions.isEmpty
    }

    func retryFailedQuickSubmissions() {
        let pending = failedQuickSubmissions
        guard !pending.isEmpty else { return }
        failedQuickSubmissions.removeAll()
        for item in pending {
            submitDraftItem(tab: item.tab, text: item.text)
        }
    }

    func discardFailedQuickSubmissions() {
        failedQuickSubmissions.removeAll()
        plainDataError = nil
        showToast("已放弃未保存的失败记录")
    }

    func beginStopping() async {
        await plainCoordinator.beginStopping()
    }

    func drainPendingWrites() async {
        await plainCoordinator.drain()
    }

    func applyPlainSnapshot(_ bundle: PlainDataBundle, revision: UInt64) {
        guard revision >= appliedPlainRevision else { return }
        appliedPlainRevision = revision
        tasks = bundle.tasks
        notes = bundle.notes
        plainDataError = nil
        onPendingCountChanged?(todayPendingCount)
    }

    private func runPlainMutation<R: Sendable>(
        _ mutation: @escaping @Sendable (inout PlainDataBundle) throws -> R,
        onSuccess: (@MainActor (R) -> Void)? = nil,
        onFailure: (@MainActor () -> Void)? = nil
    ) {
        guard !isClosing else {
            onFailure?()
            showToast("应用正在退出，暂停保存新改动")
            return
        }
        let token = UUID()
        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            defer { self.pendingUIMutationTasks.removeValue(forKey: token) }
            do {
                let result = try await self.plainCoordinator.mutate(
                    mutation,
                    publishToUI: { [weak self] bundle, rev in
                        self?.applyPlainSnapshot(bundle, revision: rev)
                    }
                )
                onSuccess?(result)
                return true
            } catch {
                self.plainDataError = error.localizedDescription
                onFailure?()
                self.showToast("保存失败：\(error.localizedDescription)")
                return false
            }
        }
        pendingUIMutationTasks[token] = task
    }

    private func recordFailedQuickSubmission(tab: MainTab, text: String) {
        // 独立按提交身份保存失败原文与目标类型，绝不与当前输入框新内容拼接，也不通过字符串包含去重
        failedQuickSubmissions.append(FailedQuickSubmission(tab: tab, text: text))
    }

    private func submitDraftItem(tab: MainTab, text: String) {
        switch tab {
        case .tasks:
            runPlainMutation(
                { bundle in
                    try PlainDataEngine.addTasks(to: &bundle, texts: [text], dayKey: nil, done: false)
                },
                onSuccess: { [weak self] _ in
                    self?.taskViewMode = .today
                    self?.showToast("已记入今日任务")
                },
                onFailure: { [weak self] in
                    self?.recordFailedQuickSubmission(tab: .tasks, text: text)
                }
            )
        case .notes:
            runPlainMutation(
                { bundle in
                    try PlainDataEngine.addNote(to: &bundle, content: text, tag: nil, pinned: false)
                },
                onSuccess: { [weak self] created in
                    self?.noteTagFilter = nil
                    self?.showToast("已保存到 #\(created.tag)")
                },
                onFailure: { [weak self] in
                    self?.recordFailedQuickSubmission(tab: .notes, text: text)
                }
            )
        case .vault:
            break
        }
    }

    // MARK: - Toast & 置顶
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
            // 立即清空输入框，将已提交内容与后续新输入彻底分离；若保存失败独立存入 failedQuickSubmissions 供重试或放弃
            quickInputText = ""
            submitDraftItem(tab: .tasks, text: trimmed)
        case .notes:
            quickInputText = ""
            submitDraftItem(tab: .notes, text: trimmed)
        case .vault:
            if vaultLoadError != nil {
                showToast("私密区处于保护状态，请先排查密钥或文件")
            } else if !isVaultUnlocked {
                authenticateVault()
            } else {
                showAddVaultForm = true
            }
        }
    }

    // MARK: - 任务计算与操作
    var todayTasks: [TaskItem] {
        (try? PlainDataEngine.listTasks(from: PlainDataBundle(tasks: tasks, notes: []), scope: .today)) ?? []
    }

    var todayDoneCount: Int { todayTasks.filter(\.isDone).count }
    var todayPendingCount: Int { todayTasks.filter { !$0.isDone }.count }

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
            return TaskHistoryGroup(dayKey: key, label: DateKeyHelper.formatDayLabel(key), items: visible)
        }
    }

    var totalHistoryDoneCount: Int {
        let todayKey = DateKeyHelper.todayKey()
        return tasks.filter { $0.dayKey < todayKey && $0.isDone }.count
    }

    func toggleTask(_ id: UUID) {
        runPlainMutation { bundle in
            PlainDataEngine.toggleTask(in: &bundle, id: id)
        }
    }

    func deleteTask(_ id: UUID) {
        runPlainMutation { bundle in
            PlainDataEngine.deleteTask(in: &bundle, id: id)
        }
    }

    func updateTask(_ id: UUID, text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        runPlainMutation({ bundle in
            PlainDataEngine.updateTask(in: &bundle, id: id, text: clean)
        }) { [weak self] changed in
            if changed { self?.showToast("已更新任务") }
        }
    }

    func carryOverTaskToToday(_ id: UUID) {
        runPlainMutation({ bundle in
            PlainDataEngine.carryOverTaskToToday(in: &bundle, id: id)
        }) { [weak self] changed in
            if changed {
                self?.taskViewMode = .today
                self?.showToast("已顺延到今日任务")
            }
        }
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
        return tags
    }

    var filteredNotes: [NoteItem] {
        notes
            .filter { noteTagFilter == nil || $0.tag == noteTagFilter }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    func toggleNotePin(_ id: UUID) {
        runPlainMutation { bundle in
            PlainDataEngine.toggleNotePin(in: &bundle, id: id)
        }
    }

    func updateNoteTag(_ id: UUID, newTag: String) {
        runPlainMutation { bundle in
            PlainDataEngine.updateNoteTag(in: &bundle, id: id, newTag: newTag)
        }
    }

    func updateNoteContent(_ id: UUID, content: String) {
        runPlainMutation({ bundle in
            PlainDataEngine.updateNoteContent(in: &bundle, id: id, content: content)
        }) { [weak self] changed in
            if changed { self?.showToast("已更新随手记") }
        }
    }

    func copyNote(_ item: NoteItem) {
        clipboard.copy(item.content)
        showToast("已复制")
    }

    func deleteNote(_ id: UUID) {
        runPlainMutation { bundle in
            PlainDataEngine.deleteNote(in: &bundle, id: id)
        }
    }
}
