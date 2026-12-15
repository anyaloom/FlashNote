import FlashNoteCore
import Foundation
import LocalAuthentication

// MARK: - 私密区操作与全局搜索（仅限 GUI，不通过 IPC 暴露）
extension AppStore {
    func authenticateVault() {
        guard vaultLoadError == nil else {
            showToast("私密区处于保护状态，无法解锁写入")
            return
        }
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
            isVaultUnlocked = false
            showToast("系统身份认证不可用，私密区保持锁定")
        }
    }

    func lockVault() {
        isVaultUnlocked = false
        expandedVaultIds.removeAll()
        showAddVaultForm = false
        showToast("私密区已锁定")
    }

    @discardableResult
    func addVaultItem(title: String, content: String) -> Bool {
        guard vaultLoadError == nil else {
            showToast("私密区读取异常，已禁止写入")
            return false
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanContent.isEmpty else { return false }
        let item = VaultItem(title: cleanTitle, content: cleanContent)
        var nextItems = vaultItems
        nextItems.insert(item, at: 0)
        do {
            try vaultStorage.saveVaultItems(nextItems)
            vaultItems = nextItems
            expandedVaultIds.insert(item.id)
            showAddVaultForm = false
            showToast("已加密保存")
            return true
        } catch {
            showToast("加密保存失败：\(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    func updateVaultItem(_ id: UUID, title: String, content: String) -> Bool {
        guard vaultLoadError == nil else {
            showToast("私密区读取异常，已禁止写入")
            return false
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanContent.isEmpty,
              let idx = vaultItems.firstIndex(where: { $0.id == id }) else { return false }
        var nextItems = vaultItems
        nextItems[idx].title = cleanTitle
        nextItems[idx].content = cleanContent
        nextItems[idx].updatedAt = Date()
        do {
            try vaultStorage.saveVaultItems(nextItems)
            vaultItems = nextItems
            showToast("已加密更新")
            return true
        } catch {
            showToast("加密更新失败：\(error.localizedDescription)")
            return false
        }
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
        guard vaultLoadError == nil else {
            showToast("私密区读取异常，已禁止删除")
            return
        }
        let nextItems = vaultItems.filter { $0.id != id }
        do {
            try vaultStorage.saveVaultItems(nextItems)
            vaultItems = nextItems
            expandedVaultIds.remove(id)
        } catch {
            showToast("删除失败：\(error.localizedDescription)")
        }
    }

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

        for t in tasks where q.isEmpty || t.text.lowercased().contains(q) {
            let badge = t.dayKey == todayKey ? "今日" : "历史"
            let status = t.isDone ? "已完成 \(DateKeyHelper.formatTime(t.completedAt))" : "待完成"
            let sub = t.dayKey == todayKey ? status : "\(DateKeyHelper.formatDayLabel(t.dayKey)) · \(status)"
            hits.append(SearchHit(badge: badge, title: t.text, subtitle: sub, copyValue: t.text, isSecret: false))
        }
        for n in notes where q.isEmpty || n.content.lowercased().contains(q) || n.tag.lowercased().contains(q) {
            hits.append(SearchHit(badge: "#\(n.tag)", title: n.content, subtitle: DateKeyHelper.formatRelativeTime(n.updatedAt), copyValue: n.content, isSecret: false))
        }
        for v in vaultItems where q.isEmpty || v.title.lowercased().contains(q) {
            hits.append(SearchHit(
                badge: "密码",
                title: v.title,
                subtitle: isVaultUnlocked ? "••••••••" : "已锁定",
                copyValue: isVaultUnlocked ? v.content : nil,
                isSecret: true
            ))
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
}
