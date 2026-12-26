import Carbon.HIToolbox
import Foundation

/// What a global hotkey asks the coordinator to do (PROJECT_PLAN §4).
public enum HotkeyAction: Hashable, Sendable {
    /// ⌃⌥T: new group from the front window.
    case newGroupFromFrontWindow
    /// ⌃⌥A: add the front window to the most recently used group (MVP; a picker comes later).
    case addFrontWindowToGroup
    /// ⌃⌥←
    case previousTab
    /// ⌃⌥→
    case nextTab
    /// ⌃⌥1…9: positions 1–8, and 9 selects the last tab.
    case selectTab(number: Int)
    /// ⌃⌥F: Fill Screen / restore the current group (ADR-0010).
    case toggleFillScreen
    /// ⌃⌥S: the active tab side by side with the previous one, or back to one (ADR-0016).
    case toggleSideBySide
    /// ⌃⌥P: the focused window in picture in picture, or close its panel (ADR-0017).
    case togglePictureInPicture
    /// ⌃⌥B: keyboard focus to the current group's tab bar (arrows, Return, Delete, Esc).
    case focusTabBar
}

/// A key combination bound to an action. `keyCode` is a virtual key code (`kVK_*`), `modifiers`
/// uses Carbon modifier masks (`controlKey`, `optionKey`, …).
public struct HotkeyBinding: Hashable, Sendable {
    public var action: HotkeyAction
    public var keyCode: UInt32
    public var modifiers: UInt32
    /// For menus and error messages, e.g. "⌃⌥T".
    public var displayName: String

    public init(action: HotkeyAction, keyCode: UInt32, modifiers: UInt32, displayName: String) {
        self.action = action
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayName = displayName
    }

    public static let controlOption = UInt32(controlKey | optionKey)

    /// The MVP hotkeys: ⌃⌥T, ⌃⌥A, ⌃⌥←/→, ⌃⌥F, ⌃⌥S, ⌃⌥P, ⌃⌥B, ⌃⌥1…9.
    public static let defaults: [HotkeyBinding] = {
        var bindings = [
            HotkeyBinding(action: .newGroupFromFrontWindow, keyCode: UInt32(kVK_ANSI_T), modifiers: controlOption, displayName: "⌃⌥T"),
            HotkeyBinding(action: .addFrontWindowToGroup, keyCode: UInt32(kVK_ANSI_A), modifiers: controlOption, displayName: "⌃⌥A"),
            HotkeyBinding(action: .previousTab, keyCode: UInt32(kVK_LeftArrow), modifiers: controlOption, displayName: "⌃⌥←"),
            HotkeyBinding(action: .nextTab, keyCode: UInt32(kVK_RightArrow), modifiers: controlOption, displayName: "⌃⌥→"),
            HotkeyBinding(action: .toggleFillScreen, keyCode: UInt32(kVK_ANSI_F), modifiers: controlOption, displayName: "⌃⌥F"),
            HotkeyBinding(action: .toggleSideBySide, keyCode: UInt32(kVK_ANSI_S), modifiers: controlOption, displayName: "⌃⌥S"),
            HotkeyBinding(action: .togglePictureInPicture, keyCode: UInt32(kVK_ANSI_P), modifiers: controlOption, displayName: "⌃⌥P"),
            HotkeyBinding(action: .focusTabBar, keyCode: UInt32(kVK_ANSI_B), modifiers: controlOption, displayName: "⌃⌥B"),
        ]
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (index, key) in digits.enumerated() {
            let number = index + 1
            bindings.append(HotkeyBinding(
                action: .selectTab(number: number), keyCode: UInt32(key), modifiers: controlOption, displayName: "⌃⌥\(number)"
            ))
        }
        return bindings
    }()
}

/// Registers global hotkeys. The Carbon implementation needs no extra permission.
@MainActor
public protocol HotkeyRegistering: AnyObject {
    /// Registers the bindings (replacing earlier ones) and returns those that could not be
    /// registered, for example because another app owns the combination.
    @discardableResult
    func register(_ bindings: [HotkeyBinding], handler: @escaping @MainActor (HotkeyAction) -> Void) -> [HotkeyBinding]
    func unregisterAll()
}

/// Global hotkeys through Carbon `RegisterEventHotKey` (no Accessibility or Input Monitoring needed).
@MainActor
public final class CarbonHotkeyRegistrar: HotkeyRegistering {
    private static let signature: OSType = 0x5454_4853 // 'TTHS'

    private var hotKeys: [UInt32: (ref: EventHotKeyRef, action: HotkeyAction)] = [:]
    private var handlerRef: EventHandlerRef?
    private var handler: @MainActor (HotkeyAction) -> Void = { _ in }

    public init() {}

    @discardableResult
    public func register(_ bindings: [HotkeyBinding], handler: @escaping @MainActor (HotkeyAction) -> Void) -> [HotkeyBinding] {
        unregisterAll()
        self.handler = handler
        guard installEventHandler() else { return bindings }
        var failed: [HotkeyBinding] = []
        for (index, binding) in bindings.enumerated() {
            let id = UInt32(index + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                binding.keyCode, binding.modifiers,
                EventHotKeyID(signature: Self.signature, id: id),
                GetApplicationEventTarget(), 0, &ref
            )
            if status == noErr, let ref {
                hotKeys[id] = (ref, binding.action)
            } else {
                failed.append(binding)
            }
        }
        return failed
    }

    public func unregisterAll() {
        for (_, entry) in hotKeys { UnregisterEventHotKey(entry.ref) }
        hotKeys.removeAll()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    fileprivate func fire(id: UInt32) {
        guard let action = hotKeys[id]?.action else { return }
        handler(action)
    }

    private func installEventHandler() -> Bool {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
                )
                guard status == noErr else { return status }
                let registrar = Unmanaged<CarbonHotkeyRegistrar>.fromOpaque(userData).takeUnretainedValue()
                // Carbon delivers application-target events on the main thread.
                MainActor.assumeIsolated { registrar.fire(id: hotKeyID.id) }
                return noErr
            },
            1, &spec, userData, &handlerRef
        )
        return status == noErr
    }
}
