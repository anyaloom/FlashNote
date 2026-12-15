import AppKit
import SwiftUI

/// 支持透明圆角与键盘输入的无标题栏悬浮窗
final class FlashPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private let panel: FlashPanel
    private let store: AppStore
    private let userDefaults: UserDefaults
    private let persistFrame: Bool
    private var localKeyMonitor: Any?
    private let frameDefaultsKey = "FlashNote.PanelOrigin"

    init(
        store: AppStore,
        rootView: some View,
        userDefaults: UserDefaults = .standard,
        persistFrame: Bool = true
    ) {
        self.store = store
        self.userDefaults = userDefaults
        self.persistFrame = persistFrame

        let initialRect = NSRect(x: 0, y: 0, width: 520, height: 500)
        self.panel = FlashPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        super.init()

        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.level = store.isPinned ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 440, height: 420)
        panel.maxSize = NSSize(width: 760, height: 780)

        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.cornerRadius = 16
        hosting.layer?.masksToBounds = true
        panel.contentView = hosting
        panel.invalidateShadow()

        restoreOrCenterFrame()
        setupLocalShortcuts()
    }

    var isVisible: Bool {
        panel.isVisible
    }

    func toggle() {
        if panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        panel.level = store.isPinned ? .floating : .normal
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        saveFrame()
        panel.orderOut(nil)
    }

    func setPinned(_ pinned: Bool) {
        panel.level = pinned ? .floating : .normal
    }

    // MARK: - NSWindowDelegate
    func windowDidResignKey(_ notification: Notification) {
        // 默认不固定，切到别的应用时自动隐藏；仅当用户主动固定置顶时保持显示
        if !store.isPinned {
            hide()
        }
    }

    func windowDidMove(_ notification: Notification) {
        saveFrame()
    }

    func windowDidResize(_ notification: Notification) {
        saveFrame()
    }

    // MARK: - 窗口内快捷键（Esc / Cmd+1/2/3）
    private func setupLocalShortcuts() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // Esc: 先退出搜索，否则关闭窗口
            if event.keyCode == 53 {
                if self.store.isSearchMode {
                    self.store.isSearchMode = false
                    self.store.searchQuery = ""
                    self.store.quickInputText = ""
                } else {
                    self.hide()
                }
                return nil
            }

            // Cmd + 1 / 2 / 3 切页
            if flags == .command, let chars = event.charactersIgnoringModifiers {
                if chars == "1" {
                    self.store.activeTab = .tasks
                    self.store.isSearchMode = false
                    return nil
                } else if chars == "2" {
                    self.store.activeTab = .notes
                    self.store.isSearchMode = false
                    return nil
                } else if chars == "3" {
                    self.store.activeTab = .vault
                    self.store.isSearchMode = false
                    return nil
                }
            }

            return event
        }
    }

    // MARK: - 位置记忆
    private func restoreOrCenterFrame() {
        if persistFrame, let saved = userDefaults.string(forKey: frameDefaultsKey) {
            let rect = NSRectFromString(saved)
            if rect.width >= 440 && rect.height >= 420 {
                panel.setFrame(rect, display: false)
                return
            }
        }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let x = vf.midX - panel.frame.width / 2
            let y = vf.midY - panel.frame.height / 2 + 40
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    private func saveFrame() {
        guard persistFrame else { return }
        userDefaults.set(NSStringFromRect(panel.frame), forKey: frameDefaultsKey)
    }
}
