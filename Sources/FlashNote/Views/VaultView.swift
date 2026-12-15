import FlashNoteCore
import SwiftUI

struct VaultView: View {
    @ObservedObject var store: AppStore

    @State private var draftTitle = ""
    @State private var draftContent = ""

    var body: some View {
        if let errorMessage = store.vaultLoadError {
            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Palette.amberBg)
                        .frame(width: 46, height: 46)
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(Palette.amberText)
                }

                Text("私密区只读保护中")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.textPrimary)

                Text(errorMessage)
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        } else if !store.isVaultUnlocked {
            lockedView
        } else {
            unlockedView
        }
    }

    private var lockedView: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Palette.codeBg)
                    .frame(width: 46, height: 46)
                Image(systemName: "lock.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(Palette.textPrimary)
            }

            Text("私密区已锁定")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Palette.textPrimary)

            Text("账号、密码与密钥均使用本机 AES-GCM 加密保存")
                .font(.system(size: 12))
                .foregroundColor(Palette.textSecondary)

            Button {
                store.authenticateVault()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "touchid")
                        .font(.system(size: 14))
                    Text("Touch ID / 密码解锁")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.textPrimary))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }

    private var unlockedView: some View {
        VStack(spacing: 10) {
            if store.showAddVaultForm {
                addForm
            }

            if store.vaultItems.isEmpty && !store.showAddVaultForm {
                VStack(spacing: 8) {
                    Image(systemName: "key")
                        .font(.system(size: 24, weight: .light))
                        .foregroundColor(Palette.textMuted)
                    Text("暂无私密条目，点右上角 + 直接粘贴整段账号密码")
                        .font(.system(size: 12.5))
                        .foregroundColor(Palette.textMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(store.vaultItems) { item in
                        VaultCardView(item: item, store: store)
                    }
                }
            }
        }
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("标题（如：测试环境后台、MySQL 密码）", text: $draftTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.cardBorder, lineWidth: 1))

            ZStack(alignment: .topLeading) {
                if draftContent.isEmpty {
                    Text("直接粘贴整段内容，每行一条：\n地址：http://...\n账号：admin\n密码：xxx")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(Palette.textMuted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $draftContent)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .frame(height: 82)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.cardBorder, lineWidth: 1))

            HStack {
                Spacer()
                Button("取消") {
                    draftTitle = ""
                    draftContent = ""
                    store.showAddVaultForm = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(Palette.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)

                Button {
                    if store.addVaultItem(title: draftTitle, content: draftContent) {
                        draftTitle = ""
                        draftContent = ""
                    }
                } label: {
                    Text("保存")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accentBlue))
                }
                .buttonStyle(.plain)
                .disabled(draftTitle.trimmingCharacters(in: .whitespaces).isEmpty || draftContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Palette.accentBlueBg.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Palette.accentBlue.opacity(0.25), lineWidth: 1))
    }
}

private struct VaultCardView: View {
    let item: VaultItem
    @ObservedObject var store: AppStore

    @State private var isHovered = false
    @State private var isEditing = false
    @State private var draftTitle = ""
    @State private var draftContent = ""
    @FocusState private var isTitleFocused: Bool

    private var isExpanded: Bool {
        store.expandedVaultIds.contains(item.id)
    }

    var body: some View {
        let lines = ParsedSecretLine.parseAll(item.content)

        VStack(alignment: .leading, spacing: 8) {
            if isEditing {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("标题（如：测试环境后台、MySQL 密码）", text: $draftTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($isTitleFocused)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.accentBlue, lineWidth: 1))

                    TextEditor(text: $draftContent)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .frame(minHeight: 82, maxHeight: 160)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.cardBorder, lineWidth: 1))

                    HStack {
                        Spacer()
                        Button("取消") {
                            isEditing = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)

                        Button {
                            if store.updateVaultItem(item.id, title: draftTitle, content: draftContent) {
                                isEditing = false
                            }
                        } label: {
                            Text("保存")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accentBlue))
                        }
                        .buttonStyle(.plain)
                        .disabled(draftTitle.trimmingCharacters(in: .whitespaces).isEmpty || draftContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(Palette.textPrimary)
                        .lineLimit(1)

                    Text("\(lines.count) 行")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Palette.codeBg))

                    Text(DateKeyHelper.formatRelativeTime(item.updatedAt))
                        .font(.system(size: 10.5))
                        .foregroundColor(Palette.textMuted)

                    Spacer()

                    HStack(spacing: 2) {
                        IconButton(
                            systemName: isExpanded ? "eye.slash" : "eye",
                            size: 25,
                            iconSize: 12,
                            tooltip: isExpanded ? "收起" : "展开查看"
                        ) {
                            store.toggleVaultExpand(item.id)
                        }

                        IconButton(
                            systemName: "pencil",
                            size: 25,
                            iconSize: 11.5,
                            tooltip: "编辑"
                        ) {
                            draftTitle = item.title
                            draftContent = item.content
                            isEditing = true
                            isTitleFocused = true
                        }
                        .opacity(isHovered ? 1 : 0)

                        IconButton(
                            systemName: "doc.on.doc",
                            size: 25,
                            iconSize: 12,
                            tooltip: lines.count == 1 ? "复制" : "复制全部"
                        ) {
                            store.copySecret(item.content)
                        }

                        IconButton(
                            systemName: "trash",
                            destructive: true,
                            size: 25,
                            iconSize: 11.5,
                            tooltip: "删除"
                        ) {
                            store.deleteVaultItem(item.id)
                        }
                        .opacity(isHovered ? 1 : 0)
                    }
                }

                if !isExpanded {
                    Text("••••••••••••••••")
                        .font(.system(size: 12, design: .monospaced))
                        .tracking(2)
                        .foregroundColor(Palette.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.codeBg))
                } else {
                    VStack(spacing: 5) {
                        ForEach(lines) { line in
                            HStack(spacing: 8) {
                                if line.hasLabel {
                                    Text(line.label)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(line.isSensitiveKey ? Palette.amberText : Palette.textSecondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5)
                                                .fill(line.isSensitiveKey ? Palette.amberBg : Palette.codeBg)
                                        )
                                }

                                Text(line.value)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(Palette.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)

                                Spacer(minLength: 4)

                                IconButton(
                                    systemName: "doc.on.doc",
                                    size: 22,
                                    iconSize: 11,
                                    tooltip: line.hasLabel ? "复制\(line.label)" : "复制"
                                ) {
                                    store.copySecret(line.value, label: line.hasLabel ? line.label : nil)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.subtleBg))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.hairline, lineWidth: 1))
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(isEditing ? Palette.accentBlueBg.opacity(0.45) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isEditing ? Palette.accentBlue.opacity(0.25) : Palette.cardBorder, lineWidth: 1)
        )
        .onHover { isHovered = $0 }
    }
}
