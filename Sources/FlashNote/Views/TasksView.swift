import FlashNoteCore
import SwiftUI

struct TasksView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        if store.taskViewMode == .today {
            todayList
        } else {
            historyList
        }
    }

    // MARK: - 今日任务
    private var todayList: some View {
        let items = store.todayTasks
        return Group {
            if items.isEmpty {
                emptyState("今天还没有任务，在顶部输入回车即可记一笔")
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(items) { task in
                        TaskRowView(
                            task: task,
                            onToggle: { store.toggleTask(task.id) },
                            onUpdate: { store.updateTask(task.id, text: $0) },
                            onDelete: { store.deleteTask(task.id) }
                        )
                        if task.id != items.last?.id {
                            Divider().overlay(Palette.hairline).padding(.leading, 34)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 历史已完成任务
    private var historyList: some View {
        let groups = store.historyGroups
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("近期共完成 ")
                    .foregroundColor(Palette.textSecondary)
                + Text("\(store.totalHistoryDoneCount)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(Palette.textPrimary)
                + Text(" 项")
                    .foregroundColor(Palette.textSecondary)

                Spacer()

                Toggle(isOn: $store.historyOnlyDone) {
                    Text("仅看已完成")
                        .font(.system(size: 11.5))
                        .foregroundColor(Palette.textSecondary)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 4)

            if groups.isEmpty {
                emptyState("暂无历史任务记录")
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(groups) { group in
                        HistoryDayCard(group: group, store: store)
                    }
                }
            }
        }
    }

    private func emptyState(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 24, weight: .light))
                .foregroundColor(Palette.textMuted)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundColor(Palette.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
    }
}

private struct TaskRowView: View {
    let task: TaskItem
    let onToggle: () -> Void
    let onUpdate: (String) -> Void
    let onDelete: () -> Void

    @State private var isHovered = false
    @State private var isEditing = false
    @State private var draftText = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: onToggle) {
                ZStack {
                    Circle()
                        .fill(task.isDone ? Palette.successGreen : Color.white)
                        .frame(width: 17, height: 17)
                        .overlay(
                            Circle()
                                .stroke(task.isDone ? Palette.successGreen : Color.black.opacity(0.22), lineWidth: 1.4)
                        )
                    if task.isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            if isEditing {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("任务内容", text: $draftText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .foregroundColor(Palette.textPrimary)
                        .focused($isFieldFocused)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.accentBlue, lineWidth: 1))
                        .onSubmit {
                            saveEdit()
                        }

                    HStack(spacing: 6) {
                        Spacer()
                        Button("取消") {
                            isEditing = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)

                        Button("保存") {
                            saveEdit()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.accentBlue))
                        .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.text)
                        .font(.system(size: 13.5))
                        .foregroundColor(task.isDone ? Palette.textMuted : Palette.textPrimary)
                        .strikethrough(task.isDone, color: Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    if task.isDone, let time = task.completedAt {
                        Text("\(DateKeyHelper.formatTime(time)) 完成")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(Palette.textMuted)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 2) {
                    IconButton(systemName: "pencil", size: 24, iconSize: 11.5, tooltip: "编辑") {
                        startEdit()
                    }
                    IconButton(systemName: "trash", destructive: true, size: 24, iconSize: 11.5, tooltip: "删除", action: onDelete)
                }
                .opacity(isHovered ? 1 : 0)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isEditing ? Palette.accentBlueBg.opacity(0.35) : (isHovered ? Palette.subtleBg : .clear))
        )
        .onHover { isHovered = $0 }
    }

    private func startEdit() {
        draftText = task.text
        isEditing = true
        isFieldFocused = true
    }

    private func saveEdit() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onUpdate(trimmed)
        isEditing = false
    }
}

private struct HistoryDayCard: View {
    let group: TaskHistoryGroup
    @ObservedObject var store: AppStore

    var body: some View {
        let doneItems = group.items.filter(\.isDone)
        VStack(spacing: 0) {
            // 日期头
            HStack {
                Text(group.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.textPrimary)

                if !doneItems.isEmpty {
                    Text("\(doneItems.count)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Palette.successGreen)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Palette.successBg))
                }

                Spacer()

                if !doneItems.isEmpty {
                    Button {
                        store.copyDayDoneAs123(dayKey: group.dayKey, label: group.label)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10.5))
                            Text("1.2.3")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                        }
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.04)))
                    }
                    .buttonStyle(.plain)
                    .help("复制当天已完成为 1.2.3 清单")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white)

            Divider().overlay(Palette.hairline)

            // 当天条目
            VStack(spacing: 0) {
                ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                    HistoryTaskRowView(item: item, store: store)

                    if idx < group.items.count - 1 {
                        Divider().overlay(Palette.hairline).padding(.leading, 36)
                    }
                }
            }
            .background(Palette.subtleBg.opacity(0.65))
        }
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Palette.cardBorder, lineWidth: 1)
        )
    }
}

private struct HistoryTaskRowView: View {
    let item: TaskItem
    @ObservedObject var store: AppStore

    @State private var isHovered = false
    @State private var isEditing = false
    @State private var draftText = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    store.toggleTask(item.id)
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(item.isDone ? Palette.successGreen : (isHovered ? Palette.amberBg : Color.white))
                        .frame(width: 16, height: 16)
                        .overlay(
                            Circle()
                                .stroke(
                                    item.isDone ? Palette.successGreen : Palette.amberText,
                                    lineWidth: item.isDone ? 1.4 : 1.5
                                )
                        )
                    if item.isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .help(item.isDone ? "标记为未完成" : "标记为已完成")

            if isEditing {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("任务内容", text: $draftText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundColor(Palette.textPrimary)
                        .focused($isFieldFocused)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.accentBlue, lineWidth: 1))
                        .onSubmit {
                            saveEdit()
                        }

                    HStack(spacing: 6) {
                        Spacer()
                        Button("取消") {
                            isEditing = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)

                        Button("保存") {
                            saveEdit()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2.5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.accentBlue))
                        .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.text)
                        .font(.system(size: 13))
                        .foregroundColor(item.isDone ? Palette.textPrimary : Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if item.isDone, let time = item.completedAt {
                        let timeLabel = DateKeyHelper.key(for: time) == item.dayKey
                            ? DateKeyHelper.formatTime(time)
                            : DateKeyHelper.formatMonthDayTime(time)
                        Text("\(timeLabel) 完成")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(Palette.textMuted)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    IconButton(systemName: "pencil", size: 22, iconSize: 11, tooltip: "编辑") {
                        draftText = item.text
                        isEditing = true
                        isFieldFocused = true
                    }
                    .opacity(isHovered ? 1 : 0)

                    if !item.isDone {
                        Button {
                            store.carryOverTaskToToday(item.id)
                        } label: {
                            Text("顺延今天")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.textPrimary))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .onHover { isHovered = $0 }
    }

    private func saveEdit() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.updateTask(item.id, text: trimmed)
        isEditing = false
    }
}
