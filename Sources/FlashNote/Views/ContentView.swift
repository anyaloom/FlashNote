import FlashNoteCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: AppStore
    @FocusState private var isInputFocused: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topInputBar
                Divider().overlay(Palette.hairline)

                if store.isSearchMode {
                    searchBanner
                } else {
                    tabBar
                }
                Divider().overlay(Palette.hairline)

                if store.plainDataError != nil || !store.failedQuickSubmissions.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Palette.amberText)
                        Text(
                            !store.failedQuickSubmissions.isEmpty
                                ? "有 \(store.failedQuickSubmissions.count) 条记录尚未保存"
                                : (store.plainDataError ?? "")
                        )
                            .font(.system(size: 11))
                            .foregroundColor(Palette.amberText)
                            .lineLimit(2)
                        Spacer()
                        if !store.failedQuickSubmissions.isEmpty {
                            Button("重试") {
                                store.retryFailedQuickSubmissions()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(Palette.accentBlue)

                            Button("放弃") {
                                store.discardFailedQuickSubmissions()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5))
                            .foregroundColor(Palette.textSecondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Palette.amberBg)
                    Divider().overlay(Palette.hairline)
                }

                ScrollView {
                    Group {
                        if store.isSearchMode {
                            searchResultsList
                        } else {
                            switch store.activeTab {
                            case .tasks:
                                TasksView(store: store)
                            case .notes:
                                NotesView(store: store)
                            case .vault:
                                VaultView(store: store)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .background(
                    Palette.windowBg
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            store.onRequestClose?()
                        }
                )

                Divider().overlay(Palette.hairline)
                footerBar
            }
            .background(Palette.windowBg)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.black.opacity(0.08), lineWidth: 1)
            )

            // 精致 Toast 浮层
            if let message = store.toastMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Palette.successGreen)
                    Text(message)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(Palette.textPrimary))
                .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
                .padding(.bottom, 42)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.86), value: store.toastMessage)
        .onAppear {
            isInputFocused = true
        }
    }

    // MARK: - 1. 顶部极速输入栏（双击空白区关闭）
    private var topInputBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(store.isSearchMode ? Palette.accentBlueBg : Palette.codeBg)
                    .frame(width: 24, height: 24)
                Image(systemName: inputIconName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(store.isSearchMode ? Palette.accentBlue : Palette.textSecondary)
            }

            TextField(inputPlaceholder, text: $store.quickInputText)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundColor(Palette.textPrimary)
                .focused($isInputFocused)
                .onChange(of: store.quickInputText) { _, newValue in
                    if newValue.hasPrefix("/") {
                        store.isSearchMode = true
                        store.searchQuery = String(newValue.dropFirst())
                    } else if store.isSearchMode {
                        store.searchQuery = newValue
                    }
                }
                .onSubmit {
                    store.submitQuickInput()
                }

            HStack(spacing: 2) {
                IconButton(
                    systemName: store.isPinned ? "pin.fill" : "pin",
                    active: store.isPinned,
                    tooltip: store.isPinned ? "已固定在最前（点击取消）" : "固定在最前"
                ) {
                    store.togglePin()
                }

                IconButton(
                    systemName: store.isSearchMode ? "xmark.circle" : "magnifyingglass",
                    active: store.isSearchMode,
                    tooltip: store.isSearchMode ? "退出搜索" : "全局搜索 (输入 / )"
                ) {
                    if store.isSearchMode {
                        store.isSearchMode = false
                        store.searchQuery = ""
                        store.quickInputText = ""
                    } else {
                        store.isSearchMode = true
                        store.searchQuery = ""
                        store.quickInputText = ""
                        isInputFocused = true
                    }
                }

                IconButton(
                    systemName: "xmark",
                    tooltip: "收起窗口"
                ) {
                    store.onRequestClose?()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color.white)
    }

    private var inputIconName: String {
        if store.isSearchMode { return "magnifyingglass" }
        switch store.activeTab {
        case .tasks: return "checkmark.circle"
        case .notes: return "doc.text"
        case .vault: return store.isVaultUnlocked ? "lock.open" : "lock"
        }
    }

    private var inputPlaceholder: String {
        if store.isSearchMode { return "搜索任务、随手记与密码标题..." }
        switch store.activeTab {
        case .tasks: return "记一条今日任务，回车保存（输 / 全局搜索）..."
        case .notes: return "随手记一条命令、地址或备忘，回车保存..."
        case .vault: return "输 / 搜索，或点下方 + 新增私密项..."
        }
    }

    // MARK: - 2. 分段胶囊导航栏 + 右侧快捷操作
    private var tabBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                segmentButton(.tasks, title: "任务", icon: "checkmark.circle", badge: "\(store.todayDoneCount)/\(store.todayTasks.count)")
                segmentButton(.notes, title: "随手记", icon: "doc.text", badge: "\(store.notes.count)")
                segmentButton(.vault, title: "密码", icon: store.isVaultUnlocked ? "lock.open" : "lock", badge: "\(store.vaultItems.count)")
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.pillTrack))
            .fixedSize()

            Spacer(minLength: 8)

            tabTrailingActions
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Palette.subtleBg
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    store.onRequestClose?()
                }
        )
    }

    private func segmentButton(_ tab: MainTab, title: String, icon: String, badge: String) -> some View {
        let isActive = store.activeTab == tab
        return Button {
            store.activeTab = tab
            store.isSearchMode = false
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
                Text(badge)
                    .font(.system(size: 10.5, design: .monospaced))
                    .lineLimit(1)
                    .opacity(0.6)
            }
            .fixedSize()
            .foregroundColor(isActive ? Palette.textPrimary : Palette.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? Color.white : .clear)
                    .shadow(color: isActive ? Color.black.opacity(0.06) : .clear, radius: 2, x: 0, y: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var tabTrailingActions: some View {
        switch store.activeTab {
        case .tasks:
            HStack(spacing: 6) {
                HStack(spacing: 1) {
                    miniSwitchButton("今天", active: store.taskViewMode == .today) {
                        store.taskViewMode = .today
                    }
                    miniSwitchButton("历史", active: store.taskViewMode == .history) {
                        store.taskViewMode = .history
                    }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 7).fill(Palette.pillTrack.opacity(0.8)))

                Button {
                    if store.taskViewMode == .today {
                        store.copyTodayDoneAs123()
                    } else {
                        store.copyAllHistoryDoneAs123()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10.5))
                        Text("1.2.3")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                    }
                    .foregroundColor(Palette.textPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.cardBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(store.taskViewMode == .today ? "复制今日已完成为 1.2.3" : "汇总复制历史已完成为 1.2.3")
            }

        case .notes:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    noteFilterChip(label: "全部", isSelected: store.noteTagFilter == nil) {
                        store.noteTagFilter = nil
                    }
                    ForEach(store.availableNoteTags, id: \.self) { tag in
                        noteFilterChip(label: "#\(tag)", isSelected: store.noteTagFilter == tag) {
                            store.noteTagFilter = tag
                        }
                    }
                }
            }
            .frame(maxWidth: 170, alignment: .trailing)

        case .vault:
            if store.isVaultUnlocked {
                HStack(spacing: 4) {
                    Button {
                        store.showAddVaultForm.toggle()
                    } label: {
                        Image(systemName: store.showAddVaultForm ? "xmark" : "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 24, height: 24)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Palette.textPrimary))
                    }
                    .buttonStyle(.plain)
                    .help(store.showAddVaultForm ? "取消" : "新增私密项")

                    IconButton(systemName: "lock", size: 24, iconSize: 11.5, tooltip: "锁定私密区") {
                        store.lockVault()
                    }
                }
            }
        }
    }

    private func noteFilterChip(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                .foregroundColor(isSelected ? .white : Palette.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Palette.textPrimary : Color.white)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isSelected ? Color.clear : Palette.cardBorder, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func miniSwitchButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .regular))
                .foregroundColor(active ? Palette.textPrimary : Palette.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(RoundedRectangle(cornerRadius: 5).fill(active ? Color.white : .clear))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 搜索状态条与结果
    private var searchBanner: some View {
        HStack {
            Text("匹配 \(store.searchResults.count) 条")
                .font(.system(size: 11.5))
                .foregroundColor(Palette.textSecondary)
            Spacer()
            Button("返回") {
                store.isSearchMode = false
                store.searchQuery = ""
                store.quickInputText = ""
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(Palette.accentBlue)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Palette.subtleBg)
    }

    private var searchResultsList: some View {
        let hits = store.searchResults
        return Group {
            if hits.isEmpty {
                Text("没有找到匹配内容")
                    .font(.system(size: 12.5))
                    .foregroundColor(Palette.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(hits) { hit in
                        HStack(spacing: 10) {
                            Text(hit.badge)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(Palette.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Palette.codeBg))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.title)
                                    .font(.system(size: 13))
                                    .foregroundColor(Palette.textPrimary)
                                    .lineLimit(1)
                                Text(hit.subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(Palette.textMuted)
                                    .lineLimit(1)
                            }

                            Spacer()

                            if hit.copyValue != nil {
                                IconButton(systemName: "doc.on.doc", size: 24, iconSize: 11.5, tooltip: "复制") {
                                    store.copySearchHit(hit)
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.subtleBg.opacity(0.6)))
                    }
                }
            }
        }
    }

    // MARK: - 4. 底部极简状态条
    private var footerBar: some View {
        HStack {
            HStack(spacing: 5) {
                Circle()
                    .fill(Palette.successGreen)
                    .frame(width: 6, height: 6)
                Text(store.isPinned ? "本机加密 · 固定置顶" : "本机加密 · 失焦隐藏")
                    .font(.system(size: 10.5))
                    .foregroundColor(Palette.textMuted)
            }

            Spacer()

            HStack(spacing: 10) {
                Text("⌥⌥ / ⌥K 开关")
                Text("双击空白关闭")
                Text("⌘1-3 切页")
            }
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundColor(Palette.textMuted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Palette.subtleBg)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            store.onRequestClose?()
        }
    }
}
