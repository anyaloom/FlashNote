import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var store: AppStore!
    private var panelController: FloatingPanelController!
    private var hotkeyManager: HotkeyManager!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 菜单栏常驻应用，不在 Dock 栏占位
        NSApp.setActivationPolicy(.accessory)

        store = AppStore()

        let rootView = ContentView(store: store)
            .preferredColorScheme(.light)

        panelController = FloatingPanelController(store: store, rootView: rootView)

        store.onPinChanged = { [weak self] pinned in
            self?.panelController.setPinned(pinned)
        }
        store.onRequestClose = { [weak self] in
            self?.panelController.hide()
        }
        store.onPendingCountChanged = { [weak self] count in
            self?.updateStatusBarTitle(pendingCount: count)
        }

        setupStatusItem()

        hotkeyManager = HotkeyManager { [weak self] in
            self?.panelController.toggle()
        }

        // 首次启动时直接弹出，方便马上使用
        panelController.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager?.stop()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "闪记")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
        }
        updateStatusBarTitle(pendingCount: store.todayPendingCount)
    }

    private func updateStatusBarTitle(pendingCount: Int) {
        guard let button = statusItem.button else { return }
        button.title = pendingCount > 0 ? " \(pendingCount)" : ""
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            panelController.toggle()
            return
        }
        if event.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(NSMenuItem(title: panelController.isVisible ? "收起闪记" : "打开闪记", action: #selector(togglePanel), keyEquivalent: ""))
            menu.addItem(NSMenuItem.separator())
            menu.addItem(NSMenuItem(title: "快捷键：双击 Option 或 Option + K", action: nil, keyEquivalent: ""))
            menu.addItem(NSMenuItem.separator())
            menu.addItem(NSMenuItem(title: "退出闪记", action: #selector(quitApp), keyEquivalent: "q"))
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            panelController.toggle()
        }
    }

    @objc private func togglePanel() {
        panelController.toggle()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
