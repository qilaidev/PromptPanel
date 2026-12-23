import Foundation
import KeyboardShortcuts

private let preferredTogglePanelShortcut = KeyboardShortcuts.Shortcut(.two, modifiers: [.option])
private let migratableDefaultTogglePanelShortcuts = [
    KeyboardShortcuts.Shortcut(.space, modifiers: [.option]),
    KeyboardShortcuts.Shortcut(.space, modifiers: [.option, .shift]),
    KeyboardShortcuts.Shortcut(.p, modifiers: [.option, .shift]),
]
private let togglePanelShortcutMigrationFlagKey = "toggle_panel_shortcut_migrated_to_option_2"

// MARK: - Hotkey Name Registration

extension KeyboardShortcuts.Name {
    /// The global hotkey to toggle the quick panel (slot 0 of `GlobalHotkeyAction.togglePanel`).
    /// The raw name is unchanged so existing user bindings survive the multi-binding upgrade.
    static let togglePanel = Self("togglePanel", default: preferredTogglePanelShortcut)
}

/// Every system-wide action PromptPanel can bind, each with up to `maxBindings`
/// interchangeable shortcuts. Bindings live in `UserDefaults` (via KeyboardShortcuts),
/// i.e. per machine: they are never synced, because a combination that is free on
/// one Mac is often taken on another.
enum GlobalHotkeyAction: String, CaseIterable, Identifiable {
    case togglePanel
    case quickNote
    case quickTodo
    case clipboardToNote
    case repeatLastEntry
    case toggleReferenceWindow

    static let maxBindings = 3

    var id: String { rawValue }

    var title: String {
        switch self {
        case .togglePanel: return "呼出快捷面板"
        case .quickNote: return "直接写便签"
        case .quickTodo: return "直接记待办"
        case .clipboardToNote: return "剪贴板存为便签"
        case .repeatLastEntry: return "重贴上一条词条"
        case .toggleReferenceWindow: return "开关参考窗口"
        }
    }

    var hint: String {
        switch self {
        case .togglePanel: return "可绑定多个组合键，任意一个都能呼出"
        case .quickNote: return "打开面板并进入便签输入，回车即存"
        case .quickTodo: return "打开面板并进入待办输入，回车即存"
        case .clipboardToNote: return "不打开面板，静默存入「速记与待办」"
        case .repeatLastEntry: return "不打开面板，把上次执行的词条贴到当前输入框"
        case .toggleReferenceWindow: return "在任意应用里打开或关闭参考窗口"
        }
    }

    /// Stable, ordered storage names. Slot 0 of `togglePanel` keeps the legacy
    /// `togglePanel` name (and its default); every other slot starts empty.
    var shortcutNames: [KeyboardShortcuts.Name] {
        Self.namesByAction[self] ?? []
    }

    private static let namesByAction: [GlobalHotkeyAction: [KeyboardShortcuts.Name]] = {
        var result: [GlobalHotkeyAction: [KeyboardShortcuts.Name]] = [:]
        for action in GlobalHotkeyAction.allCases {
            result[action] = (0..<maxBindings).map { slot in
                if action == .togglePanel, slot == 0 {
                    return .togglePanel
                }
                return KeyboardShortcuts.Name(slot == 0 ? action.rawValue : "\(action.rawValue)_\(slot)")
            }
        }
        return result
    }()

    static var allShortcutNames: [KeyboardShortcuts.Name] {
        allCases.flatMap(\.shortcutNames)
    }

    /// The action owning a storage name, if any.
    static func owner(of name: KeyboardShortcuts.Name) -> GlobalHotkeyAction? {
        allCases.first { $0.shortcutNames.contains(name) }
    }

    /// Bound shortcuts for this action, in slot order, as `(name, shortcut)` pairs.
    func boundShortcuts(
        lookup: (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? = { KeyboardShortcuts.getShortcut(for: $0) }
    ) -> [(name: KeyboardShortcuts.Name, shortcut: KeyboardShortcuts.Shortcut)] {
        shortcutNames.compactMap { name in
            lookup(name).map { (name, $0) }
        }
    }

    /// Which other binding already uses `shortcut`. Two names holding the same
    /// combination would both fire on one keypress, so the recorder refuses it.
    static func conflict(
        for shortcut: KeyboardShortcuts.Shortcut,
        excluding excludedName: KeyboardShortcuts.Name,
        lookup: (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? = { KeyboardShortcuts.getShortcut(for: $0) }
    ) -> GlobalHotkeyAction? {
        for action in allCases {
            for name in action.shortcutNames where name != excludedName {
                if lookup(name) == shortcut {
                    return action
                }
            }
        }
        return nil
    }
}

extension Notification.Name {
    /// Posted whenever a global hotkey binding is recorded, cleared or a recording ends.
    static let globalHotkeysDidChange = Notification.Name("PromptPanel.globalHotkeysDidChange")
}

protocol HotkeyRegistrationHandling {
    func onKeyUp(for name: KeyboardShortcuts.Name, action: @escaping () -> Void)
    func disable(_ name: KeyboardShortcuts.Name)
}

struct KeyboardShortcutsRegistrar: HotkeyRegistrationHandling {
    func onKeyUp(for name: KeyboardShortcuts.Name, action: @escaping () -> Void) {
        KeyboardShortcuts.onKeyUp(for: name, action: action)
    }

    func disable(_ name: KeyboardShortcuts.Name) {
        KeyboardShortcuts.disable(name)
    }
}

/// Manages global hotkey registration and handling.
@MainActor
final class HotkeyService {
    private let handlers: [GlobalHotkeyAction: () -> Void]
    private let registrar: HotkeyRegistrationHandling
    private let panelOpenTracker: PanelOpenTracker?
    private let userDefaults: UserDefaults

    init(
        handlers: [GlobalHotkeyAction: () -> Void],
        registrar: HotkeyRegistrationHandling = KeyboardShortcutsRegistrar(),
        panelOpenTracker: PanelOpenTracker? = nil,
        userDefaults: UserDefaults = .standard
    ) {
        self.handlers = handlers
        self.registrar = registrar
        self.panelOpenTracker = panelOpenTracker
        self.userDefaults = userDefaults
    }

    convenience init(
        onTogglePanel: @escaping () -> Void,
        registrar: HotkeyRegistrationHandling = KeyboardShortcutsRegistrar(),
        panelOpenTracker: PanelOpenTracker? = nil,
        userDefaults: UserDefaults = .standard
    ) {
        self.init(
            handlers: [.togglePanel: onTogglePanel],
            registrar: registrar,
            panelOpenTracker: panelOpenTracker,
            userDefaults: userDefaults
        )
    }

    /// Start listening. Every slot of every handled action is registered up front:
    /// KeyboardShortcuts only grabs the key once a slot actually holds a shortcut,
    /// and picks up later edits from the recorder on its own.
    func start() {
        migrateLegacyShortcutIfNeeded()
        sanitizeDangerousStoredShortcuts()
        for action in GlobalHotkeyAction.allCases {
            guard handlers[action] != nil else { continue }
            for name in action.shortcutNames {
                registrar.onKeyUp(for: name) { [weak self] in
                    if let current = KeyboardShortcuts.getShortcut(for: name),
                       Self.isDangerousOrReservedShortcut(current) {
                        KeyboardShortcuts.setShortcut(nil, for: name)
                        PPLogger.hotkey.warning("Blocked and cleared dangerous global shortcut on \(name.rawValue, privacy: .public)")
                        NotificationCenter.default.post(name: .globalHotkeysDidChange, object: nil)
                        return
                    }
                    self?.handle(action)
                }
            }
        }
        PPLogger.hotkey.info("Hotkey service started")
    }

    /// Returns a human-readable reason when a shortcut collides with essential terminal signals
    /// or macOS system editing commands and must not be bound as a global hotkey.
    static func dangerousShortcutReason(for shortcut: KeyboardShortcuts.Shortcut) -> String? {
        guard let key = shortcut.key else { return nil }
        let modifiers = shortcut.modifiers.intersection([.command, .option, .control, .shift])

        if modifiers == [.control] {
            switch key {
            case .c:
                return "Ctrl+C 为终端中断信号 (SIGINT) 与系统控制键，不可设为全局快捷键"
            case .d:
                return "Ctrl+D 为终端 EOF 信号，不可设为全局快捷键"
            case .z:
                return "Ctrl+Z 为终端挂起信号 (SIGTSTP)，不可设为全局快捷键"
            case .backslash:
                return "Ctrl+\\ 为终端退出信号 (SIGQUIT)，不可设为全局快捷键"
            default:
                break
            }
        }

        if modifiers == [.command] {
            switch key {
            case .c, .v, .x, .a, .z, .q, .w, .h, .m, .comma:
                return "该快捷键为系统保留编辑/窗口快捷键，不可设为全局快捷键"
            default:
                break
            }
        }

        if modifiers == [.command, .shift], key == .z {
            return "Cmd+Shift+Z 为系统保留重做快捷键，不可设为全局快捷键"
        }

        if modifiers == [.command, .option], key == .h {
            return "Cmd+Option+H 为系统保留窗口快捷键，不可设为全局快捷键"
        }

        return nil
    }

    static func isDangerousOrReservedShortcut(_ shortcut: KeyboardShortcuts.Shortcut) -> Bool {
        dangerousShortcutReason(for: shortcut) != nil
    }

    /// Purge any previously persisted dangerous/reserved shortcuts (e.g. Ctrl+C) before Carbon grabs them.
    func sanitizeDangerousStoredShortcuts() {
        var didClear = false
        for name in GlobalHotkeyAction.allShortcutNames {
            guard let shortcut = KeyboardShortcuts.getShortcut(for: name),
                  Self.isDangerousOrReservedShortcut(shortcut) else {
                continue
            }
            KeyboardShortcuts.setShortcut(nil, for: name)
            didClear = true
            PPLogger.hotkey.warning("Cleared dangerous stored shortcut for \(name.rawValue, privacy: .public)")
        }
        if didClear {
            NotificationCenter.default.post(name: .globalHotkeysDidChange, object: nil)
        }
    }

    /// Stop listening.
    func stop() {
        for action in GlobalHotkeyAction.allCases where handlers[action] != nil {
            for name in action.shortcutNames {
                registrar.disable(name)
            }
        }
        PPLogger.hotkey.info("Hotkey service stopped")
    }

    private func handle(_ action: GlobalHotkeyAction) {
        if action == .togglePanel || action == .quickNote || action == .quickTodo {
            panelOpenTracker?.markHotkeyTriggered()
        }
        PPLogger.hotkey.info("Global hotkey triggered: \(action.rawValue, privacy: .public)")
        handlers[action]?()
    }

    private func migrateLegacyShortcutIfNeeded() {
        guard !userDefaults.bool(forKey: togglePanelShortcutMigrationFlagKey) else {
            return
        }
        // 迁移只判断一次。若只在真正迁移后才记录，用户日后主动选回旧组合键时会被再次改掉。
        defer { userDefaults.set(true, forKey: togglePanelShortcutMigrationFlagKey) }
        guard let currentShortcut = KeyboardShortcuts.Name.togglePanel.shortcut else {
            return
        }
        guard migratableDefaultTogglePanelShortcuts.contains(currentShortcut) else {
            return
        }

        KeyboardShortcuts.setShortcut(preferredTogglePanelShortcut, for: .togglePanel)
        PPLogger.hotkey.notice("Migrated legacy toggle-panel hotkey to preferred default")
    }
}
