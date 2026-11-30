import AppKit
import Carbon
import Foundation

/// 管理全局快捷键：
/// 1. 双击 Option 键呼出 / 关闭（通过 flagsChanged 监听，系统授予辅助功能权限后全局生效，应用内始终生效）
/// 2. Option + K 全局热键（基于 Carbon RegisterEventHotKey，无需辅助功能权限即可全局呼出/关闭）
@MainActor
final class HotkeyManager {
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    private var lastOptionReleaseTime: TimeInterval = 0
    private var optionPressedCleanly: Bool = false
    private let doubleTapWindow: TimeInterval = 0.35

    private let onToggle: @MainActor () -> Void

    nonisolated(unsafe) private static var carbonCallback: (@Sendable () -> Void)?

    init(onToggle: @escaping @MainActor () -> Void) {
        self.onToggle = onToggle
        setupDoubleOptionMonitors()
        registerCarbonOptionK()
    }

    func stop() {
        if let globalFlagsMonitor {
            NSEvent.removeMonitor(globalFlagsMonitor)
            self.globalFlagsMonitor = nil
        }
        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    // MARK: - 双击 Option 检测
    private func setupDoubleOptionMonitors() {
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor in
                self?.handleFlagsChanged(event)
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
            return event
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        // 仅关注左右 Option 键（keyCode 58 / 61）
        guard event.keyCode == 58 || event.keyCode == 61 else {
            optionPressedCleanly = false
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .option {
            // 纯粹按下 Option（无其他修饰键）
            optionPressedCleanly = true
        } else if flags.isEmpty && optionPressedCleanly {
            // 抬起 Option
            optionPressedCleanly = false
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastOptionReleaseTime <= doubleTapWindow {
                lastOptionReleaseTime = 0
                onToggle()
            } else {
                lastOptionReleaseTime = now
            }
        } else {
            optionPressedCleanly = false
        }
    }

    // MARK: - Option + K 全局热键（无需辅助功能权限即可生效）
    private func registerCarbonOptionK() {
        let toggleBlock = self.onToggle
        Self.carbonCallback = {
            Task { @MainActor in
                toggleBlock()
            }
        }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let handler: EventHandlerUPP = { _, _, _ in
            HotkeyManager.carbonCallback?()
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x464E5431), id: 1) // 'FNT1'
        // kVK_ANSI_K = 0x28 (40)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_K),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }
}
