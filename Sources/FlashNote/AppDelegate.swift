import AppKit
import Darwin
import FlashNoteCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var store: AppStore!
    private var panelController: FloatingPanelController!
    private var hotkeyManager: HotkeyManager?
    private var instanceLock: HeldFileLock?
    private var ipcServer: IPCServer?
    private var isTerminating = false
    private var terminationSignalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let env = ProcessInfo.processInfo.environment
        let isHeadless = FlashNotePaths.isHeadlessRequested(environment: env)

        let paths: FlashNotePaths
        do {
            paths = try FlashNotePaths.resolve(environment: env)
        } catch {
            failStartup(message: "无法解析数据目录：\(error.localizedDescription)")
            return
        }

        // 防止自动化测试误触正式用户数据：HEADLESS 模式必须显式指定独立的数据目录
        if isHeadless && !paths.isCustomDataDir {
            failStartup(message: FlashNoteError.headlessRequiresIsolatedDataDir().message)
            return
        }

        // 1. 先获取 .instance.lock 排他锁（等待短暂的 CLI 离线事务完成；同目录双开直接阻止）
        let acquiredLock: HeldFileLock
        do {
            acquiredLock = try InstanceLock.acquireAppExclusive(paths: paths)
        } catch {
            failStartup(message: error.localizedDescription)
            return
        }
        self.instanceLock = acquiredLock

        // 2. 在加载数据前完成 Socket 绑定与监听（此时后续 CLI 排队等待 accept，此前离线 CLI 已受 .instance.lock 排斥）
        let server = IPCServer(paths: paths)
        do {
            try server.prepareAndBind()
        } catch {
            acquiredLock.release()
            self.instanceLock = nil
            failStartup(message: "初始化本地 IPC 失败，禁止在无锁同步状态下启动：\(error.localizedDescription)")
            return
        }
        self.ipcServer = server

        // 菜单栏常驻应用，不在 Dock 栏占位
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        setupTerminationSignalHandlers()

        // 3. 在持有 .instance.lock 与监听就绪后加载 data.json
        store = AppStore(paths: paths)

        let rootView = ContentView(store: store)
            .preferredColorScheme(.light)

        let panelDefaults: UserDefaults
        if paths.isCustomDataDir {
            let suite = "com.aurora.flashnote.isolated.\(abs(paths.baseDir.path.hashValue))"
            panelDefaults = UserDefaults(suiteName: suite) ?? .standard
        } else {
            panelDefaults = .standard
        }

        panelController = FloatingPanelController(
            store: store,
            rootView: rootView,
            userDefaults: panelDefaults,
            persistFrame: !isHeadless
        )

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

        if !isHeadless {
            hotkeyManager = HotkeyManager { [weak self] in
                self?.panelController.toggle()
            }
        }

        // 4. 开始接受 IPC 连接（由独立 IPCRequestHandler 处理，不侵入 AppStore）
        let activeStore = store!
        let ipcHandler = IPCRequestHandler(
            coordinator: activeStore.plainCoordinator,
            publishSnapshot: { [weak activeStore] bundle, rev in
                activeStore?.applyPlainSnapshot(bundle, revision: rev)
            }
        )
        server.startAccepting { request in
            await ipcHandler.handle(request)
        }

        if !isHeadless {
            panelController.show()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        hotkeyManager?.stop()
        hotkeyManager = nil

        let server = ipcServer
        let coordinator = store?.plainCoordinator
        let pendingUITasks = store?.snapshotPendingUIMutationTasks() ?? []
        let lock = instanceLock
        self.instanceLock = nil

        // 在后台异步完成 IPC 停止、已提交 GUI 写任务入队落盘与写事务排空，再切回 MainActor 通知 AppKit 完成退出
        Task.detached(priority: .userInitiated) {
            await server?.stopAndDrain()
            for task in pendingUITasks {
                await task.value
            }
            await coordinator?.beginStopping()
            await coordinator?.drain()
            lock?.release()

            await MainActor.run {
                NSApp.reply(toApplicationShouldTerminate: true)
                if let wakeEvent = NSEvent.otherEvent(
                    with: .applicationDefined,
                    location: .zero,
                    modifierFlags: [],
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    subtype: 0,
                    data1: 0,
                    data2: 0
                ) {
                    NSApp.postEvent(wakeEvent, atStart: true)
                }
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager?.stop()
        hotkeyManager = nil
        ipcServer?.cleanupSocketSync()
        instanceLock?.release()
        instanceLock = nil
    }

    private func setupTerminationSignalHandlers() {
        terminationSignalSources = Self.installSignalSources(target: self)
    }

    private nonisolated static func installSignalSources(target: AppDelegate) -> [DispatchSourceSignal] {
        // 支持 SIGTERM / SIGINT 走标准 applicationShouldTerminate 优雅退出，避免强杀残留。
        // 必须在 nonisolated 静态方法中构造信号闭包，避免闭包继承 @MainActor 隔离在后台信号队列触发断言；
        // 同时经 performSelector(onMainThread:) 通过 CFRunLoop 触发 terminate(_:)，不占用 DispatchQueue.main。
        let signalQueue = DispatchQueue(label: "com.aurora.flashnote.signals")
        var sources: [DispatchSourceSignal] = []
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: signalQueue)
            source.setEventHandler { [weak target] in
                target?.performSelector(
                    onMainThread: #selector(AppDelegate.quitApp),
                    with: nil,
                    waitUntilDone: false,
                    modes: [RunLoop.Mode.common.rawValue]
                )
            }
            source.resume()
            sources.append(source)
        }
        return sources
    }

    private func failStartup(message: String) {
        fputs("[FlashNote] 启动中止：\(message)\n", stderr)
        exit(2)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出闪记", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "删除", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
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
