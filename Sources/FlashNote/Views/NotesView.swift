import FlashNoteCore
import SwiftUI

struct NotesView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        let items = store.filteredNotes
        if items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.system(size: 24, weight: .light))
                    .foregroundColor(Palette.textMuted)
                Text("暂无随手记，顶部输入回车保存（支持 #标签）")
                    .font(.system(size: 12.5))
                    .foregroundColor(Palette.textMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 52)
        } else {
            LazyVStack(spacing: 8) {
                ForEach(items) { note in
                    NoteCardView(note: note, store: store)
                }
            }
        }
    }
}

private struct NoteCardView: View {
    let note: NoteItem
    @ObservedObject var store: AppStore

    @State private var isHovered = false
    @State private var isEditingTag = false
    @State private var draftTag = ""
    @State private var isEditingContent = false
    @State private var draftContent = ""
    @FocusState private var isContentFocused: Bool

    private var isCodeLike: Bool {
        note.tag == "命令" || note.tag == "地址"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isEditingContent {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: $draftContent)
                        .font(isCodeLike ? .system(size: 12.5, design: .monospaced) : .system(size: 13))
                        .foregroundColor(Palette.textPrimary)
                        .scrollContentBackground(.hidden)
                        .focused($isContentFocused)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .frame(minHeight: 68, maxHeight: 150)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.accentBlue, lineWidth: 1))

                    HStack(spacing: 6) {
                        Spacer()
                        Button("取消") {
                            isEditingContent = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)

                        Button("保存") {
                            store.updateNoteContent(note.id, content: draftContent)
                            isEditingContent = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Palette.accentBlue))
                        .disabled(draftContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else {
                Text(note.content)
                    .font(isCodeLike ? .system(size: 12.5, design: .monospaced) : .system(size: 13.5))
                    .foregroundColor(Palette.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, isCodeLike ? 9 : 0)
                    .padding(.vertical, isCodeLike ? 6 : 0)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isCodeLike ? Palette.codeBg : .clear)
                    )
            }

            HStack(spacing: 6) {
                if isEditingTag {
                    TextField("标签", text: $draftTag)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .frame(width: 76)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Palette.accentBlue, lineWidth: 1))
                        .onSubmit {
                            store.updateNoteTag(note.id, newTag: draftTag)
                            isEditingTag = false
                        }
                } else {
                    Button {
                        draftTag = note.tag
                        isEditingTag = true
                    } label: {
                        Text("#\(note.tag)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(tagForeground(note.tag))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(tagBackground(note.tag)))
                    }
                    .buttonStyle(.plain)
                    .help("点击修改标签")
                }

                Text(DateKeyHelper.formatRelativeTime(note.updatedAt))
                    .font(.system(size: 10.5))
                    .foregroundColor(Palette.textMuted)

                Spacer()

                HStack(spacing: 2) {
                    IconButton(
                        systemName: note.isPinned ? "pin.fill" : "pin",
                        active: note.isPinned,
                        size: 24,
                        iconSize: 11,
                        tooltip: note.isPinned ? "取消置顶" : "置顶"
                    ) {
                        store.toggleNotePin(note.id)
                    }
                    .opacity(note.isPinned || isHovered ? 1 : 0)

                    IconButton(
                        systemName: "pencil",
                        active: isEditingContent,
                        size: 24,
                        iconSize: 11.5,
                        tooltip: isEditingContent ? "取消编辑" : "编辑"
                    ) {
                        if isEditingContent {
                            isEditingContent = false
                        } else {
                            draftContent = note.content
                            isEditingContent = true
                            isContentFocused = true
                        }
                    }
                    .opacity(isEditingContent || isHovered ? 1 : 0)

                    IconButton(
                        systemName: "doc.on.doc",
                        size: 24,
                        iconSize: 11.5,
                        tooltip: "复制"
                    ) {
                        store.copyNote(note)
                    }

                    IconButton(
                        systemName: "trash",
                        destructive: true,
                        size: 24,
                        iconSize: 11.5,
                        tooltip: "删除"
                    ) {
                        store.deleteNote(note.id)
                    }
                    .opacity(isHovered ? 1 : 0)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(note.isPinned ? Palette.accentBlueBg.opacity(0.35) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(note.isPinned ? Palette.accentBlue.opacity(0.28) : Palette.cardBorder, lineWidth: 1)
        )
        .onHover { isHovered = $0 }
    }

    private func tagForeground(_ tag: String) -> Color {
        switch tag {
        case "命令": return Palette.accentBlue
        case "地址": return Palette.successGreen
        default: return Palette.textSecondary
        }
    }

    private func tagBackground(_ tag: String) -> Color {
        switch tag {
        case "命令": return Palette.accentBlueBg
        case "地址": return Palette.successBg
        default: return Palette.codeBg
        }
    }
}
