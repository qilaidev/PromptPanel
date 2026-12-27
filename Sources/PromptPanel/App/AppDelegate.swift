import Cocoa
import Combine
import SwiftUI

struct AppInstanceDescriptor: Equatable {
    let processIdentifier: pid_t
}

enum AppLaunchCoordinator {
    static let allowExistingInstanceEnvironmentKey = "PROMPTPANEL_ALLOW_EXISTING_INSTANCE"
    static let duplicateInstanceSettleTimeoutMs = 2_000
    static let duplicateInstancePollIntervalMs = 100

    static func runningInstances(bundleIdentifier: String) -> [AppInstanceDescriptor] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .map { AppInstanceDescriptor(processIdentifier: $0.processIdentifier) }
    }

    static func shouldSkipDuplicateCheck(environment: [String: String]) -> Bool {
        environment[allowExistingInstanceEnvironmentKey] == "1"
    }

    /// Whether this process may claim the system-wide hotkey.
    ///
    /// A secondary instance — one that was explicitly told to coexist with an
    /// already running PromptPanel, i.e. QA capture runs and local debugging —
    /// must not register it. Two processes can both register the same Carbon
    /// shortcut, and which one answers becomes a coin flip: the user's
    /// installed app stops responding to its own hotkey with nothing to
    /// indicate why, and the panel that does open belongs to a build with a
    /// throwaway library and no Accessibility grant, so nothing pastes.
    /// The QA harness opens the panel directly instead, so it loses nothing.
    static func shouldRegisterGlobalHotkey(environment: [String: String]) -> Bool {
        shouldSkipDuplicateCheck(environment: environment) == false
    }

    static func duplicateProcessIdentifier(
        currentProcessIdentifier: pid_t,
        runningProcessIdentifiers: [pid_t]
    ) -> pid_t? {
        Array(Set(runningProcessIdentifiers))
            .filter { $0 != currentProcessIdentifier }
            .sorted()
            .first
    }

    static func duplicateProcessIdentifierAfterSettling(
        currentProcessIdentifier: pid_t,
        timeoutMs: Int = duplicateInstanceSettleTimeoutMs,
        pollIntervalMs: Int = duplicateInstancePollIntervalMs,
        runningProcessIdentifiersProvider: () -> [pid_t],
        sleep: (UInt32) -> Void = { usleep($0) }
    ) -> pid_t? {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(timeoutMs, 0)) * 1_000_000
        let pollIntervalUs = UInt32(max(pollIntervalMs, 0) * 1_000)
        var duplicatePid = duplicateProcessIdentifier(
            currentProcessIdentifier: currentProcessIdentifier,
            runningProcessIdentifiers: runningProcessIdentifiersProvider()
        )

        while duplicatePid != nil && DispatchTime.now().uptimeNanoseconds < deadline {
            sleep(pollIntervalUs)
            duplicatePid = duplicateProcessIdentifier(
                currentProcessIdentifier: currentProcessIdentifier,
                runningProcessIdentifiers: runningProcessIdentifiersProvider()
            )
        }

        return duplicatePid
    }
}

struct CurrentProjectSelectionResolution: Equatable {
    let projectId: String?
    let needsPersistence: Bool
    let repairReason: String?
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static func resolveCurrentProjectSelection(
        persistedCurrentProjectId: String?,
        defaultProjectId: String?,
        currentProjectExists: (String) throws -> Bool
    ) rethrows -> CurrentProjectSelectionResolution {
        let normalizedCurrentProjectId = persistedCurrentProjectId?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let normalizedCurrentProjectId,
           !normalizedCurrentProjectId.isEmpty,
           try currentProjectExists(normalizedCurrentProjectId) {
            let needsPersistence = normalizedCurrentProjectId != persistedCurrentProjectId
            return CurrentProjectSelectionResolution(
                projectId: normalizedCurrentProjectId,
                needsPersistence: needsPersistence,
                repairReason: needsPersistence ? "Normalized current project selection before loading persisted state." : nil
            )
        }

        let normalizedDefaultProjectId = defaultProjectId?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let normalizedDefaultProjectId, !normalizedDefaultProjectId.isEmpty else {
            return CurrentProjectSelectionResolution(
                projectId: nil,
                needsPersistence: false,
                repairReason: nil
            )
        }

        let repairReason: String
        if let normalizedCurrentProjectId, !normalizedCurrentProjectId.isEmpty {
            repairReason = "Current project \(normalizedCurrentProjectId) no longer exists; falling back to default project \(normalizedDefaultProjectId)."
        } else {
            repairReason = "Current project selection is missing; falling back to default project \(normalizedDefaultProjectId)."
        }

        return CurrentProjectSelectionResolution(
            projectId: normalizedDefaultProjectId,
            needsPersistence: normalizedDefaultProjectId != persistedCurrentProjectId,
            repairReason: repairReason
        )
    }

    private var mainWindow: NSWindow?
    private var referenceWindow: NSWindow?
    private var mainWindowKeyMonitor: Any?
    private let launchMaintenanceQueue = DispatchQueue(label: "PromptPanel.launch-maintenance", qos: .utility)
    /// Panel geometry is persisted through `SettleWriter`, not written inline from the
    /// window callbacks: both `windowDidMove` and `windowDidResize` fire on every frame
    /// of a drag, and each one used to issue a SQLite write on the main thread.
    private var panelOriginWriter: SettleWriter<NSPoint>?
    private var panelContentSizeWriter: SettleWriter<NSSize>?
    private let panelGeometryPersistQueue = DispatchQueue(label: "PromptPanel.panel-geometry-persist", qos: .utility)
    private static let panelGeometryPersistDebounceInterval: DispatchTimeInterval = .milliseconds(250)

    private(set) var databaseManager: DatabaseManager!
    private(set) var appState: AppState!

    private(set) var projectRepository: ProjectRepository!
    private(set) var entryRepository: EntryRepository!
    private(set) var settingsRepository: SettingsRepository!
    private(set) var logRepository: LogRepository!

    private var permissionService: PermissionService!
    private var clipboardService: ClipboardService!
    private var pasteService: PasteService!
    private var loginItemService: LoginItemService!
    private var storageMaintenanceService: StorageMaintenanceService!
    private var libraryTransferService: LibraryTransferService!
    private var cloudSyncService: CloudSyncService!
    private var updaterService: UpdaterService!

    private var executeService: ExecuteService!
    private var entrySearchService: EntrySearchService!
    private var panelService: PanelService!
    private var trayManager: TrayManager!
    private var hotkeyService: HotkeyService!
    private var toastService: ToastService!
    private var panelOpenTracker: PanelOpenTracker!

    private var quickPanelViewModel: QuickPanelViewModel!
    private var mainWindowViewModel: MainWindowViewModel!
    private var themeCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        PPLogger.app.info("Application did finish launching")

        if terminateForExistingInstanceIfNeeded() {
            return
        }

        do {
            try initializeDependencies()
            try wireApplication()
            quickPanelViewModel.warmUp()
            panelService.warmUp()
            scheduleLaunchMaintenance()
            updaterService.start()
            refreshPermissionState()
            schedulePanelAutoOpenForQAIfNeeded()
            scheduleMainWindowAutoOpenForQAIfNeeded()
            presentLaunchRecoveryAlertIfNeeded()
        } catch {
            PPLogger.app.error("Failed to initialize: \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = "初始化失败"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .critical
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    @discardableResult
    private func terminateForExistingInstanceIfNeeded(
        runningInstances: [AppInstanceDescriptor]? = nil
    ) -> Bool {
        if AppLaunchCoordinator.shouldSkipDuplicateCheck(environment: ProcessInfo.processInfo.environment) {
            PPLogger.app.notice("Skipping duplicate-instance termination because allow-existing-instance override is set")
            return false
        }

        let bundleIdentifier = Bundle.main.bundleIdentifier ?? Constants.bundleIdentifier
        let currentProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        let runningProcessIdentifiersProvider = {
            (runningInstances ?? AppLaunchCoordinator.runningInstances(bundleIdentifier: bundleIdentifier))
                .map(\.processIdentifier)
        }
        guard let existingProcessIdentifier = AppLaunchCoordinator.duplicateProcessIdentifierAfterSettling(
            currentProcessIdentifier: currentProcessIdentifier,
            runningProcessIdentifiersProvider: runningProcessIdentifiersProvider
        ) else {
            return false
        }

        PPLogger.app.warning(
            "Detected duplicate PromptPanel instance current_pid=\(currentProcessIdentifier) existing_pid=\(existingProcessIdentifier); terminating newer process"
        )
        if let existingApplication = NSRunningApplication(processIdentifier: existingProcessIdentifier) {
            _ = existingApplication.activate(options: [])
        }
        NSApp.terminate(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldSaveApplicationState(_ app: NSApplication) -> Bool {
        false
    }

    func applicationShouldRestoreApplicationState(_ app: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard mainWindowViewModel != nil else { return false }
        if appState?.isPanelVisible == true {
            return false
        }
        if !flag {
            openMainWindow(targetTab: .library)
        } else {
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    /// 安装更新前已经问过一次，退出时不再重复询问。
    private var isTerminationConfirmed = false

    /// 编辑弹窗里的内容只存在内存中，直接退出会丢掉整篇草稿，先让用户确认。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isTerminationConfirmed || confirmDiscardingEntryDraft() ? .terminateNow : .terminateCancel
    }

    private func confirmDiscardingEntryDraft() -> Bool {
        guard mainWindowViewModel?.entryDraft?.hasUnsavedChanges == true else { return true }
        openMainWindow(targetTab: .library)
        let alert = NSAlert()
        alert.messageText = "词条还没有保存"
        alert.informativeText = "退出后，编辑窗口中尚未保存的内容会丢失。"
        alert.addButton(withTitle: "继续编辑")
        alert.addButton(withTitle: "放弃并退出").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func applicationWillTerminate(_ notification: Notification) {
        mainWindowViewModel?.flushPendingChangesBeforeTermination()
        if let mainWindowKeyMonitor {
            NSEvent.removeMonitor(mainWindowKeyMonitor)
            self.mainWindowKeyMonitor = nil
        }
        hotkeyService?.stop()
        flushPendingPanelGeometryPersistence()
        storageMaintenanceService?.prepareForTermination()
        PPLogger.app.info("Application will terminate")
    }

    static func hasActiveMarkedText(firstResponder: NSResponder?) -> Bool {
        if let textView = firstResponder as? NSTextView {
            return textView.hasMarkedText()
        }
        if let control = firstResponder as? NSControl,
           let editor = control.currentEditor() as? NSTextView {
            return editor.hasMarkedText()
        }
        return false
    }

    static func shouldDeferPanelCommandForActiveMarkedText(
        _ command: QuickPanelViewModel.PanelKeyCommand,
        firstResponder: NSResponder?
    ) -> Bool {
        guard hasActiveMarkedText(firstResponder: firstResponder) else {
            return false
        }
        switch command {
        case .closePanel, .quickCreateNote, .quickCreateTodo:
            return true
        default:
            return false
        }
    }

    /// Resolve a raw key event from the quick panel into a panel command.
    /// Returns `true` when the event was consumed.
    private func handlePanelKeyEvent(_ event: NSEvent) -> Bool {
        guard let command = QuickPanelViewModel.panelKeyCommand(
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers
        ) else {
            return false
        }
        if Self.shouldDeferPanelCommandForActiveMarkedText(
            command,
            firstResponder: event.window?.firstResponder
        ) {
            return false
        }
        if command == .copySelection, PanelService.hasActiveTextSelection(in: event.window) {
            return false
        }
        return quickPanelViewModel.handlePanelKeyCommand(command)
    }

    private func makePanelGeometryWriters() {
        let settingsRepository = self.settingsRepository!

        panelOriginWriter = SettleWriter(
            interval: Self.panelGeometryPersistDebounceInterval,
            queue: panelGeometryPersistQueue
        ) { origin in
            do {
                try settingsRepository.setPanelWindowOrigin(origin)
            } catch {
                PPLogger.panel.error("Failed to persist panel window origin: \(error.localizedDescription)")
            }
        }

        panelContentSizeWriter = SettleWriter(
            interval: Self.panelGeometryPersistDebounceInterval,
            queue: panelGeometryPersistQueue
        ) { size in
            do {
                try settingsRepository.setPanelContentSize(size)
            } catch {
                PPLogger.panel.error("Failed to persist panel content size: \(error.localizedDescription)")
            }
        }
    }

    private func flushPendingPanelGeometryPersistence() {
        panelOriginWriter?.flush()
        panelContentSizeWriter?.flush()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Re-check accessibility on focus so the UI tracks grants/revokes the
        // user just made in System Settings, including the case where a fresh
        // install left a stale TCC entry that needs `tccutil reset`.
        guard permissionService != nil else { return }
        refreshPermissionState()
        mainWindowViewModel?.refreshPermissionState()
        mainWindowViewModel?.triggerOpportunisticCloudSyncIfNeeded(minIntervalSeconds: 15)
    }

    private func initializeDependencies() throws {
        databaseManager = try DatabaseManager()
        appState = AppState()

        projectRepository = ProjectRepository(dbQueue: databaseManager.dbQueue)
        entryRepository = EntryRepository(dbQueue: databaseManager.dbQueue)
        settingsRepository = SettingsRepository(dbQueue: databaseManager.dbQueue)
        logRepository = LogRepository(dbQueue: databaseManager.dbQueue)

        permissionService = PermissionService()
        clipboardService = ClipboardService()
        pasteService = PasteService()
        loginItemService = LoginItemService()
        toastService = ToastService()
        panelOpenTracker = PanelOpenTracker()
        updaterService = UpdaterService()
        storageMaintenanceService = StorageMaintenanceService(
            dbQueue: databaseManager.dbQueue,
            logRepository: logRepository,
            databaseURL: databaseManager.databaseURL
        )
        libraryTransferService = LibraryTransferService(
            projectRepository: projectRepository,
            entryRepository: entryRepository,
            storageMaintenanceService: storageMaintenanceService
        )
        cloudSyncService = CloudSyncService(
            dbQueue: databaseManager.dbQueue,
            storageMaintenanceService: storageMaintenanceService
        )
        updaterService.autoUpdateEnabled = (try? settingsRepository.isAutoUpdateEnabled()) ?? false
        updaterService.syncEndpointProvider = { [weak self] in
            (try? self?.settingsRepository?.getCloudSyncEndpoint()) ?? ""
        }
        updaterService.confirmTerminationHandler = { [weak self] in
            guard let self else { return true }
            self.isTerminationConfirmed = self.confirmDiscardingEntryDraft()
            return self.isTerminationConfirmed
        }
        updaterService.preInstallBackupHandler = { [weak self] in
            self?.mainWindowViewModel?.flushPendingInlineChangesIfNeeded()
            _ = try? self?.storageMaintenanceService?.createUpdateSafetyBackup()
        }
        updaterService.onUpdateStateChanged = { [weak self] phase in
            guard let self else { return }
            self.mainWindowViewModel?.refreshUpdaterStatus()
            switch phase {
            case .updateAvailable(let ver, _):
                self.trayManager?.updateCheckMenuItemTitle("发现新版本 v\(ver)…")
            case .readyToInstall(let ver, _):
                self.trayManager?.updateCheckMenuItemTitle("立即重启升至 v\(ver)…")
                self.mainWindowViewModel?.bannerMessage = "新版本 v\(ver) 已下载校验就绪，可在设置或菜单栏一键重启更新。"
            default:
                self.trayManager?.updateCheckMenuItemTitle("检查更新…")
            }
        }

        let initializedProjectRepository = projectRepository!
        let defaultProject = try initializedProjectRepository.fetchDefault()
        let currentProjectResolution = try Self.resolveCurrentProjectSelection(
            persistedCurrentProjectId: try settingsRepository.getCurrentProjectId(),
            defaultProjectId: defaultProject?.id,
            currentProjectExists: { projectId in
                try initializedProjectRepository.fetchById(projectId) != nil
            }
        )
        if currentProjectResolution.needsPersistence, let repairedProjectId = currentProjectResolution.projectId {
            if let repairReason = currentProjectResolution.repairReason {
                PPLogger.project.warning("Repairing current project selection on launch: \(repairReason)")
            }
            try settingsRepository.setCurrentProjectId(repairedProjectId)
        }
        let isPanelPinned = try settingsRepository.isPanelPinned()
        let panelContentSize = try settingsRepository.getPanelContentSize()
        let panelWindowOrigin = try settingsRepository.getPanelWindowOrigin()
        let panelShowFooter = try settingsRepository.isPanelFooterVisible()
        let panelDensity = try settingsRepository.getPanelDensity()
        let libraryDensity = try settingsRepository.getLibraryDensity()
        let appTheme = try settingsRepository.getAppTheme()

        appState.loadPersistedState(
            currentProjectId: currentProjectResolution.projectId,
            defaultProjectId: defaultProject?.id,
            isPanelPinned: isPanelPinned,
            panelContentSize: panelContentSize,
            panelWindowOrigin: panelWindowOrigin,
            panelShowFooter: panelShowFooter,
            panelDensity: panelDensity,
            libraryDensity: libraryDensity,
            appTheme: appTheme,
            appPalette: try settingsRepository.getAppPalette()
        )
    }

    private func wireApplication() throws {
        makePanelGeometryWriters()
        panelService = PanelService(appState: appState, panelOpenTracker: panelOpenTracker)
        executeService = ExecuteService(
            clipboardService: clipboardService,
            pasteService: pasteService,
            entryRepository: entryRepository,
            logRepository: logRepository,
            permissionService: permissionService,
            targetApplicationProvider: { [weak self] in
                self?.panelService.targetApplicationBundleId()
            },
            currentFrontApplicationProvider: {
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            }
        )
        entrySearchService = EntrySearchService(entryRepository: entryRepository)

        executeService.onClosePanel = { [weak self] in
            self?.panelService.hide()
        }
        executeService.onShowNotification = { [weak self] message, isSuccess in
            self?.toastService.show(message: message, isSuccess: isSuccess)
        }

        quickPanelViewModel = QuickPanelViewModel(
            appState: appState,
            projectRepository: projectRepository,
            entryRepository: entryRepository,
            settingsRepository: settingsRepository,
            searchService: entrySearchService,
            executeService: executeService,
            clipboardService: clipboardService,
            permissionService: permissionService,
            panelOpenTracker: panelOpenTracker,
            onSetPanelPinned: { [weak self] isPinned in
                self?.updatePanelPinnedState(isPinned) ?? false
            },
            onOpenSettings: { [weak self] in
                self?.panelService.hide()
                self?.openMainWindow(targetTab: .library)
            },
            onOpenPreferences: { [weak self] in
                self?.panelService.hide()
                self?.openMainWindow(targetTab: .settings)
            },
            onClosePanel: { [weak self] in
                self?.panelService.hide()
            }
        )

        mainWindowViewModel = MainWindowViewModel(
            appState: appState,
            projectRepository: projectRepository,
            entryRepository: entryRepository,
            settingsRepository: settingsRepository,
            logRepository: logRepository,
            permissionService: permissionService,
            loginItemService: loginItemService,
            storageMaintenanceService: storageMaintenanceService,
            libraryTransferService: libraryTransferService,
            cloudSyncService: cloudSyncService,
            updaterService: updaterService,
            launchRecoveryReport: databaseManager.launchRecoveryReport,
            onSetPanelPinned: { [weak self] isPinned in
                self?.updatePanelPinnedState(isPinned) ?? false
            },
            onSetPanelContentSize: { [weak self] size in
                self?.updatePanelContentSize(size) ?? false
            },
            hostWindowProvider: { [weak self] in
                self?.mainWindow
            }
        )
        mainWindowViewModel.onOpenReferenceWindow = { [weak self] in
            self?.openReferenceWindow()
        }

        panelService.contentViewProvider = { [weak self] in
            guard let self else { return NSView() }
            let view = QuickPanelView(viewModel: self.quickPanelViewModel)
                .environmentObject(self.appState)
            return QuickPanelHostingView(rootView: view)
        }
        panelService.onWillShow = { [weak self] in
            self?.quickPanelViewModel.prepareForPresentation()
            self?.mainWindowViewModel?.triggerOpportunisticCloudSyncIfNeeded(minIntervalSeconds: 15)
        }
        panelService.onDidStabilizeActivation = { [weak self] in
            self?.quickPanelViewModel.retryFocusAfterActivationStabilized()
        }
        // Both of these are live-drag callbacks; neither may write inline.
        panelService.onPanelContentSizeChanged = { [weak self] size in
            self?.panelContentSizeWriter?.schedule(size)
        }
        panelService.onPanelWindowOriginChanged = { [weak self] origin in
            self?.panelOriginWriter?.schedule(origin)
        }
        panelService.onPanelKeyEvent = { [weak self] event in
            if ProcessInfo.processInfo.environment["PROMPTPANEL_QA_SNAPSHOT_PATH"] != nil {
                return true
            }
            return self?.handlePanelKeyEvent(event) ?? false
        }

        trayManager = TrayManager(
            onToggleQuickPanel: { [weak self] in
                self?.panelService.toggle()
            },
            onQuickNoteFromClipboard: { [weak self] in
                self?.handleQuickNoteFromClipboard()
            },
            onOpenMainWindow: { [weak self] in
                self?.openMainWindow(targetTab: .library)
            },
            onOpenReferenceWindow: { [weak self] in
                self?.openReferenceWindow()
            },
            onOpenSettings: { [weak self] in
                self?.openMainWindow(targetTab: .settings)
            },
            onCheckForUpdates: { [weak self] in
                guard let self else { return }
                let msg = self.updaterService.checkForUpdates()
                self.mainWindowViewModel?.bannerMessage = msg
                self.toastService?.show(message: msg, isSuccess: true)
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        trayManager.setup()
        trayManager.updateCloudSyncState(mainWindowViewModel.syncBadgeState)
        mainWindowViewModel.onSyncBadgeStateChanged = { [weak self] state in
            self?.trayManager?.updateCloudSyncState(state)
        }
        setupMainMenu()

        // Keep NSWindow / NSPanel chrome in sync with the user's theme.
        themeCancellable = appState.$appTheme
            .receive(on: RunLoop.main)
            .sink { [weak self] theme in
                self?.applyAppearance(theme)
            }
        applyAppearance(appState.appTheme)

        hotkeyService = HotkeyService(
            handlers: [
                .togglePanel: { [weak self] in
                    self?.panelService.toggle()
                },
                .quickNote: { [weak self] in
                    self?.showPanelInQuickCapture(type: .note)
                },
                .quickTodo: { [weak self] in
                    self?.showPanelInQuickCapture(type: .todo)
                },
                .clipboardToNote: { [weak self] in
                    self?.handleQuickNoteFromClipboard()
                },
                .repeatLastEntry: { [weak self] in
                    self?.repeatLastExecutedEntry()
                },
                .toggleReferenceWindow: { [weak self] in
                    self?.toggleReferenceWindow()
                },
            ],
            panelOpenTracker: panelOpenTracker
        )
        if AppLaunchCoordinator.shouldRegisterGlobalHotkey(environment: ProcessInfo.processInfo.environment) {
            hotkeyService.start()
        } else {
            PPLogger.hotkey.notice(
                "Skipping global hotkey registration: secondary instance (\(AppLaunchCoordinator.allowExistingInstanceEnvironmentKey)=1)"
            )
        }
    }

    @discardableResult
    static func saveQuickNoteFromClipboard(
        clipboardText: String?,
        projectRepository: ProjectRepository,
        entryRepository: EntryRepository
    ) throws -> Entry? {
        // 剪贴板内容原样保存，不解析 `#标签`，否则代码的缩进和 `#include` 之类的行会被改坏。
        guard let rawText = clipboardText,
              !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let targetProjectId = (try? projectRepository.fetchInbox())?.id
            ?? (try? projectRepository.fetchById(Constants.inboxProjectId))?.id
            ?? (try? projectRepository.fetchDefault())?.id
            ?? Constants.inboxProjectId
        let title = MainWindowViewModel.deriveEntryTitle(from: rawText, fallback: "剪贴板便签")
        let entry = Entry(
            projectId: targetProjectId,
            title: title,
            content: rawText,
            type: Constants.EntryType.note.rawValue
        )
        try entryRepository.create(entry, changeNote: "菜单栏剪贴板速记")
        return entry
    }

    private func handleQuickNoteFromClipboard() {
        let rawClipboard = NSPasteboard.general.string(forType: .string)
        do {
            if let entry = try Self.saveQuickNoteFromClipboard(
                clipboardText: rawClipboard,
                projectRepository: projectRepository,
                entryRepository: entryRepository
            ) {
                NotificationCenter.default.post(name: .entriesDidChange, object: nil)
                mainWindowViewModel?.bannerMessage = "已记入「速记与待办」：\(entry.title)"
                toastService?.show(message: "已记入「速记与待办」：\(entry.title)", isSuccess: true)
            } else {
                panelService?.show()
                if quickPanelViewModel?.quickCaptureDraft?.hasContent != true {
                    quickPanelViewModel?.startQuickCapture(type: .note)
                }
                toastService?.show(message: "剪贴板暂无文本，已打开速记面板", isSuccess: false)
            }
        } catch {
            PPLogger.entry.error("Failed to create quick note from tray clipboard: \(error.localizedDescription)")
            toastService?.show(message: "速记保存失败，请重试。", isSuccess: false)
        }
    }

    /// Global "直接写便签 / 直接记待办": open the panel already in capture mode.
    private func showPanelInQuickCapture(type: Constants.EntryType) {
        panelService?.show()
        quickPanelViewModel?.startQuickCapture(type: type)
    }

    /// The most recent entry that was actually executed (pasted or copied for a
    /// manual paste) and still exists.
    static func lastExecutedEntry(
        logRepository: LogRepository,
        entryRepository: EntryRepository
    ) throws -> Entry? {
        let logs = try logRepository.fetchRecent(limit: 30)
        var checked = Set<String>()
        for log in logs where log.result != Constants.ExecutionResult.failed.rawValue {
            guard checked.insert(log.entryId).inserted else { continue }
            if let entry = try entryRepository.fetchById(log.entryId) {
                return entry
            }
        }
        return nil
    }

    /// Global "重贴上一条词条". With the panel closed, paste into whatever app is
    /// frontmost now; with it open, behave exactly like pressing Enter on that entry.
    private func repeatLastExecutedEntry() {
        let entry: Entry?
        do {
            entry = try Self.lastExecutedEntry(logRepository: logRepository, entryRepository: entryRepository)
        } catch {
            PPLogger.execute.error("Failed to resolve last executed entry: \(error.localizedDescription)")
            entry = nil
        }
        guard let entry else {
            toastService?.show(message: "还没有执行过的词条", isSuccess: false)
            return
        }
        if appState.isPanelVisible {
            executeService.execute(entry: entry, currentProjectId: entry.projectId, triggerSource: .globalHotkey)
            return
        }
        // The hotkey fires on key-up, often while modifiers are still held; give
        // them a moment to lift so the synthetic ⌘V is not read as ⌥⌘V etc.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
            self?.executeService.executeInPlace(entry: entry, currentProjectId: entry.projectId)
        }
    }

    private func toggleReferenceWindow() {
        if let referenceWindow, referenceWindow.isVisible, referenceWindow.isKeyWindow {
            referenceWindow.performClose(nil)
            return
        }
        openReferenceWindow()
    }

    private func scheduleLaunchMaintenance() {
        guard let storageMaintenanceService = storageMaintenanceService else {
            return
        }

        launchMaintenanceQueue.async { [weak self, storageMaintenanceService] in
            guard let self else {
                return
            }

            do {
                _ = try storageMaintenanceService.performLaunchMaintenance()
                DispatchQueue.main.async {
                    self.mainWindowViewModel?.refreshOperationalStatus()
                }
            } catch {
                PPLogger.database.error("Launch maintenance failed: \(error.localizedDescription)")
            }
        }
    }

    private func schedulePanelAutoOpenForQAIfNeeded() {
        let environment = ProcessInfo.processInfo.environment
        guard let rawValue = environment["PROMPTPANEL_QA_OPEN_PANEL_ON_LAUNCH"]?.lowercased(),
              ["1", "true", "yes"].contains(rawValue) else {
            return
        }

        let delayMs = Int(environment["PROMPTPANEL_QA_OPEN_PANEL_DELAY_MS"] ?? "") ?? 700
        PPLogger.panel.info("Scheduling QA auto-open for panel after \(delayMs) ms")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(delayMs, 0))) { [weak self] in
            guard let self else {
                return
            }
            guard self.appState.isPanelVisible == false else {
                return
            }
            self.panelService.show()
            if environment["PROMPTPANEL_QA_SNAPSHOT_PATH"] != nil {
                self.quickPanelViewModel.query = environment["PROMPTPANEL_QA_SEARCH_QUERY"] ?? ""
            }
            self.scheduleQASnapshotIfNeeded(windowProvider: { [weak self] in
                self?.panelService.activePanelWindow()
            })
        }
    }

    private func scheduleMainWindowAutoOpenForQAIfNeeded() {
        let environment = ProcessInfo.processInfo.environment
        guard let rawValue = environment["PROMPTPANEL_QA_OPEN_MAIN_WINDOW_ON_LAUNCH"]?.lowercased(),
              ["1", "true", "yes"].contains(rawValue) else {
            return
        }

        let delayMs = Int(environment["PROMPTPANEL_QA_OPEN_MAIN_WINDOW_DELAY_MS"] ?? "") ?? 500
        let targetTab = qaMainWindowTargetTab(from: environment["PROMPTPANEL_QA_MAIN_WINDOW_TAB"])
        PPLogger.app.info("Scheduling QA auto-open for main window after \(delayMs) ms")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(delayMs, 0))) { [weak self] in
            guard let self else { return }
            self.openMainWindow(targetTab: targetTab)
            if targetTab == .library, environment["PROMPTPANEL_QA_SNAPSHOT_PATH"] != nil,
               let query = environment["PROMPTPANEL_QA_SEARCH_QUERY"] {
                self.mainWindowViewModel.entrySearchText = query
            }
            if environment["PROMPTPANEL_QA_MAIN_WINDOW_MIN_SIZE"] == "1", let window = self.mainWindow {
                window.setContentSize(window.contentMinSize)
            }
            self.scheduleQASnapshotIfNeeded(windowProvider: { [weak self] in
                self?.mainWindow
            })
        }
    }

    private func scheduleQASnapshotIfNeeded(windowProvider: @escaping () -> NSWindow?) {
        let environment = ProcessInfo.processInfo.environment
        guard let rawPath = environment["PROMPTPANEL_QA_SNAPSHOT_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPath.isEmpty else {
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(750)) { [weak self] in
            if environment["PROMPTPANEL_QA_SEARCH_QUERY"] == nil, self?.appState.isPanelVisible == true,
               !(self?.quickPanelViewModel.query.isEmpty ?? true) {
                self?.quickPanelViewModel.query = ""
            }
            guard let window = windowProvider(),
                  let rootView = window.contentView?.superview ?? window.contentView else {
                return
            }

            let effectiveAppearance = window.appearance ?? NSApp.appearance ?? window.effectiveAppearance
            effectiveAppearance.performAsCurrentDrawingAppearance {
                rootView.layoutSubtreeIfNeeded()
                rootView.displayIfNeeded()
                let bounds = rootView.bounds
                guard bounds.width > 0, bounds.height > 0,
                      let bitmapRep = rootView.bitmapImageRepForCachingDisplay(in: bounds) else {
                    return
                }
                rootView.cacheDisplay(in: bounds, to: bitmapRep)
                if let pngData = bitmapRep.representation(using: .png, properties: [:]) {
                    let outputURL = URL(fileURLWithPath: rawPath)
                    try? FileManager.default.createDirectory(
                        at: outputURL.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try? pngData.write(to: outputURL, options: .atomic)
                }
            }
        }
    }

    private func qaMainWindowTargetTab(from rawValue: String?) -> MainWindowViewModel.Tab? {
        guard let rawValue = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawValue.isEmpty else {
            return nil
        }

        switch rawValue {
        case "library", "content", "contents":
            return .library
        case "settings", "setting":
            return .settings
        default:
            return nil
        }
    }

    private func openMainWindow(targetTab: MainWindowViewModel.Tab? = nil) {
        if let targetTab {
            mainWindowViewModel.selectedTab = targetTab
        }
        if mainWindow == nil {
            let contentView = MainWindowView(viewModel: mainWindowViewModel)
            let defaultSize = Self.fittedMainWindowContentSize()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: defaultSize.width, height: defaultSize.height),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = Constants.appName
            WindowChrome.apply(to: window)
            window.appearance = appState.appTheme.nsAppearance
            window.contentMinSize = NSSize(
                width: min(Constants.MainWindowLayout.minContentSize.width, defaultSize.width),
                height: min(Constants.MainWindowLayout.minContentSize.height, defaultSize.height)
            )
            window.center()
            window.contentView = NSHostingView(rootView: contentView)
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.animationBehavior = .none
            window.delegate = self
            mainWindow = window
            installMainWindowKeyMonitorIfNeeded()
        } else {
            mainWindow?.appearance = appState.appTheme.nsAppearance
        }

        mainWindowViewModel.load()
        appState.isMainWindowVisible = true
        updateAppActivationPolicy()
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openReferenceWindow() {
        if referenceWindow == nil {
            let contentView = ReferenceLibraryWindowView(viewModel: mainWindowViewModel)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 640),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "\(Constants.appName) · 参考词库"
            WindowChrome.apply(to: window)
            window.appearance = appState.appTheme.nsAppearance
            window.contentMinSize = NSSize(width: 540, height: 560)
            if let mainFrame = mainWindow?.frame {
                let candidateOrigin = NSPoint(x: mainFrame.maxX + 16, y: mainFrame.minY + 40)
                if let targetScreen = mainWindow?.screen
                    ?? NSScreen.screens.first(where: { $0.frame.intersects(mainFrame) })
                    ?? NSScreen.main
                    ?? NSScreen.screens.first {
                    let clamped = Constants.WindowPlacement.clampedOrigin(
                        candidateOrigin,
                        size: window.frame.size,
                        screenFrame: targetScreen.visibleFrame
                    )
                    window.setFrameOrigin(clamped)
                } else {
                    window.setFrameOrigin(candidateOrigin)
                }
            } else {
                window.center()
            }
            window.contentView = NSHostingView(rootView: contentView)
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.delegate = self
            referenceWindow = window
            installMainWindowKeyMonitorIfNeeded()
        } else {
            referenceWindow?.appearance = appState.appTheme.nsAppearance
        }
        mainWindowViewModel.isReferenceWindowVisible = true
        mainWindowViewModel.refreshClipboardPreview()
        mainWindowViewModel.refreshReferenceEntries(immediate: true)
        appState.isMainWindowVisible = true
        updateAppActivationPolicy()
        referenceWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The default main-window size, shrunk to whatever screen it opens on so
    /// a 1040×760 window never opens larger than a small display.
    private static func fittedMainWindowContentSize() -> NSSize {
        guard let visibleFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else {
            return Constants.MainWindowLayout.defaultContentSize
        }
        return Constants.WindowPlacement.fittedSize(
            Constants.MainWindowLayout.defaultContentSize,
            minimum: Constants.MainWindowLayout.minContentSize,
            in: visibleFrame
        )
    }

    /// ⌘F / ⌘C / ⌘E for the library, resolved ahead of AppKit's key-equivalent
    /// dispatch for the same reason the quick panel needs it: the Edit menu
    /// owns ⌘C, and a focused text field owns the rest.
    private func installMainWindowKeyMonitorIfNeeded() {
        guard mainWindowKeyMonitor == nil else {
            return
        }
        mainWindowKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isClaimed = MainActor.assumeIsolated { self?.shouldSwallowMainWindowKeyDown(event) ?? false }
            return isClaimed ? nil : event
        }
    }

    private func shouldSwallowMainWindowKeyDown(_ event: NSEvent) -> Bool {
        if let referenceWindow, referenceWindow.isVisible, referenceWindow.isKeyWindow, event.window === referenceWindow {
            return shouldSwallowReferenceWindowKeyDown(event, window: referenceWindow)
        }
        guard let mainWindow, mainWindow.isVisible, mainWindow.isKeyWindow else {
            return false
        }
        guard event.window === mainWindow else {
            return false
        }
        guard let command = MainWindowViewModel.mainWindowKeyCommand(
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers
        ) else {
            return false
        }
        if command == .moveSelectionUp || command == .moveSelectionDown {
            guard MainWindowViewModel.shouldAllowArrowKeyNavigation(firstResponder: mainWindow.firstResponder) else {
                return false
            }
        }
        return mainWindowViewModel.handleMainWindowKeyCommand(command)
    }

    private func shouldSwallowReferenceWindowKeyDown(_ event: NSEvent, window: NSWindow) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == 53, flags.isEmpty, !Self.hasActiveMarkedText(firstResponder: window.firstResponder) {
            window.performClose(nil)
            return true
        }
        if flags == [.command], event.keyCode == 13 || event.charactersIgnoringModifiers?.lowercased() == "w" {
            window.performClose(nil)
            return true
        }
        if flags == [.command], event.keyCode == 43 || event.charactersIgnoringModifiers == "," {
            openMainWindow(targetTab: .settings)
            return true
        }
        return false
    }

    private func refreshPermissionState() {
        permissionService.refresh()
        appState.hasAccessibilityPermission = permissionService.isAccessibilityGranted
    }

    /// Apply the user's theme choice to every NSWindow/NSPanel we own.
    ///
    /// SwiftUI's `.preferredColorScheme` covers the content hierarchy, but
    /// the NSWindow chrome (traffic lights / titlebar) and offscreen panels
    /// need an explicit `appearance` so that dynamic `NSColor` providers
    /// resolve consistently.
    private func applyAppearance(_ theme: AppTheme) {
        let appearance = theme.nsAppearance
        NSApp.appearance = appearance
        mainWindow?.appearance = appearance
        referenceWindow?.appearance = appearance
        panelService?.setAppearance(appearance)
        toastService?.setAppearance(appearance)
    }

    private func updatePanelPinnedState(_ isPinned: Bool) -> Bool {
        do {
            try settingsRepository.setPanelPinned(isPinned)
            panelService.setPinned(isPinned)
            return true
        } catch {
            PPLogger.panel.error("Failed to persist panel pinned state: \(error.localizedDescription)")
            return false
        }
    }

    /// Called from the settings steppers, not from a drag: the caller needs the outcome
    /// and the normalized read-back, so this one stays synchronous. It drops whatever the
    /// resize drag left pending — otherwise that stale settle write lands afterwards and
    /// silently overwrites the value the user just typed.
    private func updatePanelContentSize(_ size: NSSize) -> Bool {
        panelContentSizeWriter?.cancel()
        do {
            try settingsRepository.setPanelContentSize(size)
            let normalizedSize = try settingsRepository.getPanelContentSize()
            panelService.setContentSize(normalizedSize)
            return true
        } catch {
            PPLogger.panel.error("Failed to persist panel content size: \(error.localizedDescription)")
            return false
        }
    }

    private func presentLaunchRecoveryAlertIfNeeded() {
        guard let report = databaseManager.launchRecoveryReport else {
            return
        }

        let alert = NSAlert()
        alert.messageText = "已恢复本地数据库可用状态"
        alert.informativeText = """
        上次启动时检测到数据库异常，原文件已隔离到：
        \(report.quarantinedFilesDirectoryURL.path)

        触发原因：
        \(report.failureDescription)

        请优先检查最近备份，并在主界面的“运行健康”中确认当前数据目录与备份状态。
        """
        alert.alertStyle = .warning
        alert.runModal()
    }

    /// 标题栏里的空工具栏只用来撑高度；全屏时让它跟菜单栏一起收起，不盖住自绘顶栏。
    /// `.autoHideToolbar` 必须和全屏、自动隐藏菜单栏一起设置，否则 AppKit 会抛异常。
    func window(
        _ window: NSWindow,
        willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions
    ) -> NSApplication.PresentationOptions {
        proposedOptions.union([.fullScreen, .autoHideMenuBar, .autoHideToolbar])
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window == mainWindow || window == referenceWindow else {
            return
        }
        if window == mainWindow {
            mainWindowViewModel?.commitPendingInlineChangesIfNeeded()
        } else {
            mainWindowViewModel?.isReferenceWindowVisible = false
        }
        let mainStillVisible = (window != mainWindow) && (mainWindow?.isVisible == true)
        let refStillVisible = (window != referenceWindow) && (referenceWindow?.isVisible == true)
        appState.isMainWindowVisible = mainStillVisible || refStillVisible
        // Deferred by one runloop turn: dropping to `.accessory` from inside
        // `windowWillClose` tears the app out of the foreground while AppKit is
        // still finishing the close, which shows up as a stutter and a stray
        // focus flash on the app the user lands in next.
        DispatchQueue.main.async { [weak self] in
            self?.updateAppActivationPolicy()
        }
    }

    private func updateAppActivationPolicy() {
        let desiredPolicy = PanelService.desiredActivationPolicy(
            isPanelVisible: appState.isPanelVisible,
            isMainWindowVisible: appState.isMainWindowVisible
        )

        guard NSApp.activationPolicy() != desiredPolicy else {
            return
        }

        guard NSApp.setActivationPolicy(desiredPolicy) else {
            PPLogger.app.error("Failed to switch activation policy to \(String(describing: desiredPolicy))")
            return
        }

        PPLogger.app.info("Switched activation policy to \(String(describing: desiredPolicy))")
    }

    // MARK: - Native AppKit Main Menu (Replaces SwiftUI Empty Settings Scene)

    func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. Application Menu ("项目快贴")
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: Constants.appName)

        let openLibraryItem = NSMenuItem(
            title: "打开主界面",
            action: #selector(handleMenuOpenMainWindow),
            keyEquivalent: ""
        )
        openLibraryItem.target = self
        appMenu.addItem(openLibraryItem)

        let settingsItem = NSMenuItem(
            title: "偏好设置…",
            action: #selector(handleMenuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        let checkUpdatesItem = NSMenuItem(
            title: "检查更新…",
            action: #selector(handleMenuCheckForUpdates),
            keyEquivalent: ""
        )
        checkUpdatesItem.target = self
        appMenu.addItem(checkUpdatesItem)

        appMenu.addItem(NSMenuItem.separator())

        let hideItem = NSMenuItem(
            title: "隐藏 \(Constants.appName)",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        appMenu.addItem(hideItem)

        let hideOthersItem = NSMenuItem(
            title: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)

        let showAllItem = NSMenuItem(
            title: "全部显示",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(showAllItem)

        appMenu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: "退出 \(Constants.appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. Edit Menu ("编辑" — required for NSTextField/NSTextView ⌘C/⌘V/⌘X/⌘A/⌘Z responder chain)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. Window Menu ("窗口")
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        let app = NSApplication.shared
        app.mainMenu = mainMenu
        app.windowsMenu = windowMenu
    }

    @objc private func handleMenuOpenMainWindow() {
        panelService?.hide()
        openMainWindow(targetTab: .library)
    }

    @objc private func handleMenuOpenSettings() {
        panelService?.hide()
        openMainWindow(targetTab: .settings)
    }

    @objc private func handleMenuCheckForUpdates() {
        guard let updaterService else { return }
        let msg = updaterService.checkForUpdates()
        mainWindowViewModel?.bannerMessage = msg
        toastService?.show(message: msg, isSuccess: true)
    }
}

final class QuickPanelHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
