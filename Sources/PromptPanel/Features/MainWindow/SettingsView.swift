import AppKit
import CoreImage.CIFilterBuiltins
import KeyboardShortcuts
import SwiftUI

struct SettingsView: View {
    @Environment(\.appPalette) private var palette
    static let sidebarWidth: CGFloat = 204
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        HStack(spacing: 0) {
            navigation
            Rectangle()
                .fill(Constants.VisualStyle.border)
                .frame(width: Constants.Layout.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if let issue = SettingsHealthStrip.resolvePrimaryIssue(viewModel: viewModel),
                       issue.area != .cloudSync || viewModel.selectedSettingsArea != .cloudSync {
                        SettingsHealthIssueBanner(issue: issue, viewModel: viewModel)
                    }
                    selectedAreaContent
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
                .frame(maxWidth: 800)
                .frame(maxWidth: .infinity)
            }
            // Each selection starts at its own heading, even after scrolling through logs.
            .id(viewModel.selectedSettingsArea)
            .background(Constants.VisualStyle.surfaceRaised)
        }
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 2) {
            navigationGroup("偏好", areas: [.preferences, .shortcuts, .cloudSync])
            navigationGroup("数据", areas: [.maintenance, .activity])
                .padding(.top, Design.Space.xl)
            Spacer(minLength: 16)
            SettingsHealthSummary(viewModel: viewModel)
                .padding(Design.Space.lg)
        }
        .padding(.horizontal, Design.Space.lg)
        .padding(.vertical, 16)
        .frame(width: Self.sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Constants.VisualStyle.sidebar)
    }

    private func navigationGroup(_ title: String, areas: [SettingsArea]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.ui(.caption, weight: .medium))
                .foregroundStyle(Constants.VisualStyle.sidebarMuted)
                .padding(.horizontal, Design.Space.md)
                .padding(.bottom, Design.Space.sm)
                .accessibilityAddTraits(.isHeader)
            ForEach(areas) { area in
                let active = viewModel.selectedSettingsArea == area
                Button {
                    viewModel.selectedSettingsArea = area
                } label: {
                    HStack(spacing: Design.Space.md) {
                        Image(systemName: area.systemImage)
                            .font(.icon(.base))
                            .frame(width: 16)
                            .foregroundStyle(active ? Constants.VisualStyle.sidebarActiveText : Constants.VisualStyle.sidebarMuted)
                        Text(area.title)
                            .font(.ui(.body, weight: active ? .semibold : .regular))
                        Spacer(minLength: 0)
                        if area == .cloudSync, viewModel.hasUnsavedCloudSyncConfig {
                            Text("未保存")
                                .font(.ui(.caption))
                                .foregroundStyle(active ? Constants.VisualStyle.sidebarActiveText : Constants.VisualStyle.sidebarMuted)
                        }
                    }
                    .foregroundStyle(active ? Constants.VisualStyle.sidebarActiveText : Constants.VisualStyle.sidebarText)
                    .padding(.horizontal, Design.Space.md)
                    .frame(height: Constants.Layout.regularRowHeight)
                    .background(
                        RoundedRectangle(cornerRadius: Design.rowCornerRadius, style: .continuous)
                            .fill(active ? palette.sidebarSelected : Color.clear)
                    )
                    .hoverHighlight(isEnabled: !active, fill: Constants.VisualStyle.sidebarHover)
                    .fullHitTarget()
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private var selectedAreaContent: some View {
        switch viewModel.selectedSettingsArea {
        case .preferences:
            GeneralSettingsSection(viewModel: viewModel)
            PanelBehaviorSection(viewModel: viewModel)
            PermissionSection(viewModel: viewModel)
        case .shortcuts:
            GlobalHotkeysSection()
            PanelShortcutsSection()
        case .cloudSync:
            CloudSyncSection(viewModel: viewModel)
        case .maintenance:
            MaintenanceSection(viewModel: viewModel)
            DataLocationSection(viewModel: viewModel)
        case .activity:
            OperationOverviewSection(viewModel: viewModel)
            RecentExecutionsSection(viewModel: viewModel)
        }
    }
}

enum SettingsArea: String, CaseIterable, Identifiable {
    case preferences
    case shortcuts
    case cloudSync
    case maintenance
    case activity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preferences: return "通用"
        case .shortcuts: return "快捷键"
        case .cloudSync: return "云端同步"
        case .maintenance: return "备份与维护"
        case .activity: return "运行与记录"
        }
    }

    var systemImage: String {
        switch self {
        case .preferences: return "slider.horizontal.3"
        case .shortcuts: return "keyboard"
        case .cloudSync: return "icloud"
        case .maintenance: return "externaldrive"
        case .activity: return "clock.arrow.circlepath"
        }
    }
}

// MARK: - Shared primitives

private struct SettingsSection<Content: View, Accessory: View>: View {
    let title: String
    let accessory: () -> Accessory
    let content: () -> Content

    init(
        _ title: String,
        @ViewBuilder accessory: @escaping () -> Accessory,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.accessory = accessory
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xs) {
            HStack(alignment: .center, spacing: Design.Space.sm) {
                Text(title)
                    .font(.ui(.display, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Design.Space.md)
                accessory()
            }
            .frame(minHeight: Constants.Layout.compactControlHeight)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private extension SettingsSection where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, accessory: { EmptyView() }, content: content)
    }
}

struct SettingsBanner: View {
    @Environment(\.appPalette) private var palette
    let message: String
    /// True while a maintenance action is still running: the same strip doubles as
    /// the progress indicator so a long export is visibly in flight rather than
    /// looking like a frozen window.
    var isBusy: Bool = false
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
                    .frame(width: 14, height: 14)
            } else {
                Image(systemName: "info.circle.fill")
                    .font(.icon(.base))
                    .foregroundStyle(palette.accent)
            }
            Text(message)
                .font(.ui(.body))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let onDismiss, !isBusy {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.icon(.micro, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .frame(width: 22, height: 22)
                        .hoverHighlight(cornerRadius: 5)
                        .roundedHitTarget(cornerRadius: 5)
                }
                .buttonStyle(.plain)
                .ppHelp("关闭提示")
            }
        }
        .padding(.horizontal, Design.Space.lg)
        .padding(.vertical, Design.Space.sm)
        .background(
            RoundedRectangle(cornerRadius: Constants.Layout.sectionCornerRadius, style: .continuous)
                .fill(Constants.VisualStyle.infoBannerFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Constants.Layout.sectionCornerRadius, style: .continuous)
                .strokeBorder(Constants.VisualStyle.infoBannerBorder, lineWidth: Constants.Layout.hairline)
        )
    }
}

private enum SettingsHealthStrip {
    struct Issue {
        let area: SettingsArea
        let message: String
        let systemImage: String
        let color: Color
        let background: Color
    }

    @MainActor
    static func resolvePrimaryIssue(viewModel: MainWindowViewModel) -> Issue? {
        if viewModel.isCloudSyncSecretAccessDenied {
            return Issue(
                area: .cloudSync,
                message: "无法读取原有同步令牌，请在云端同步中重新填写并保存。",
                systemImage: "key.slash.fill",
                color: Constants.VisualStyle.danger,
                background: Constants.VisualStyle.dangerDim
            )
        }
        if let endpointError = viewModel.cloudSyncEndpointValidationError {
            return Issue(
                area: .cloudSync,
                message: "同步地址无效，\(endpointError)",
                systemImage: "exclamationmark.icloud.fill",
                color: Constants.VisualStyle.danger,
                background: Constants.VisualStyle.dangerDim
            )
        }
        if viewModel.isSyncAuthPaused || (viewModel.cloudSyncConnectionHealthy == false && viewModel.lastSyncErrorMessage != nil) {
            let detail = viewModel.lastSyncErrorMessage ?? "云端同步连接异常，请检查同步地址与访问令牌"
            return Issue(
                area: .cloudSync,
                message: "云端同步异常，\(detail)",
                systemImage: "exclamationmark.icloud.fill",
                color: Constants.VisualStyle.danger,
                background: Constants.VisualStyle.dangerDim
            )
        }
        if viewModel.hasAccessibilityPermission == false {
            return Issue(
                area: .preferences,
                message: "未开启辅助功能权限，当前仅支持复制到剪贴板",
                systemImage: "exclamationmark.triangle.fill",
                color: Constants.VisualStyle.warn,
                background: Constants.VisualStyle.warnDim
            )
        }
        if let snapshot = viewModel.storageHealthSnapshot, snapshot.backupCount == 0 {
            return Issue(
                area: .maintenance,
                message: "暂无本地备份，建议手动备份一次",
                systemImage: "externaldrive.badge.exclamationmark",
                color: Constants.VisualStyle.warn,
                background: Constants.VisualStyle.warnDim
            )
        }
        if let summary = viewModel.executionHealthSummary, summary.failedCount > 0 {
            return Issue(
                area: .activity,
                message: "近 7 天有 \(summary.failedCount) 次执行失败",
                systemImage: "exclamationmark.octagon.fill",
                color: Constants.VisualStyle.danger,
                background: Constants.VisualStyle.dangerDim
            )
        }
        return nil
    }
}

private struct SettingsHealthSummary: View {
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.sm) {
            Label(
                viewModel.hasAccessibilityPermission ? "辅助功能已授权" : "仅复制，未授权粘贴",
                systemImage: viewModel.hasAccessibilityPermission ? "checkmark.circle" : "exclamationmark.circle"
            )
            if let snapshot = viewModel.storageHealthSnapshot {
                Text("本地备份 \(snapshot.backupCount) 份")
            }
            Text("PromptPanel " + Constants.appVersionDisplay)
        }
        .font(.ui(.caption))
        .monospacedDigit()
        .foregroundStyle(Constants.VisualStyle.sidebarMuted)
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsHealthIssueBanner: View {
    let issue: SettingsHealthStrip.Issue
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: issue.systemImage)
                .font(.icon(.base))
                .foregroundStyle(issue.color)
            Text(issue.message)
                .font(.ui(.body))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if issue.area == .preferences {
                PPActionButton("系统设置", systemImage: "arrow.up.forward", variant: .ghost) {
                    viewModel.openAccessibilitySettings()
                }
                .fixedSize()
            } else if issue.area != viewModel.selectedSettingsArea {
                PPActionButton(issue.area.title, systemImage: "arrow.right", variant: .ghost) {
                    viewModel.selectedSettingsArea = issue.area
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, Design.Space.lg)
        .padding(.vertical, Design.Space.sm)
        .background(
            RoundedRectangle(cornerRadius: Constants.Layout.sectionCornerRadius, style: .continuous)
                .fill(issue.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Constants.Layout.sectionCornerRadius, style: .continuous)
                .strokeBorder(issue.color.opacity(0.28), lineWidth: Constants.Layout.hairline)
        )
    }
}

struct SettingsRow<Control: View>: View {
    let label: String
    let hint: String?
    let control: Control
    let dense: Bool
    let showsDivider: Bool

    init(
        label: String,
        hint: String? = nil,
        dense: Bool = false,
        showsDivider: Bool = true,
        @ViewBuilder control: () -> Control
    ) {
        self.label = label
        self.hint = hint
        self.dense = dense
        self.showsDivider = showsDivider
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Design.Space.lg) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.text)
                if let hint {
                    Text(hint)
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 10)
            control
        }
        .padding(.vertical, dense ? Design.Space.sm : Design.Space.md)
        .frame(minHeight: dense ? 32 : 42)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(Constants.VisualStyle.divider)
                    .frame(height: Constants.Layout.hairline)
            }
        }
    }
}

// MARK: - Preferences

private struct GeneralSettingsSection: View {
    @Environment(\.appPalette) private var palette
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        SettingsSection("通用") {
            SettingsRow(label: "主题") {
                PPSegmentedPicker(
                    options: AppTheme.allCases.map {
                        .init(value: $0, title: $0.title, systemImage: $0.systemImageName)
                    },
                    selection: viewModel.appTheme
                ) { viewModel.setAppTheme($0) }
            }
            SettingsRow(label: "界面配色") {
                HStack(spacing: Design.Space.xs) {
                    ForEach(AppPalette.allCases) { option in
                        let selected = viewModel.appPalette == option
                        Button {
                            viewModel.setAppPalette(option)
                        } label: {
                            HStack(spacing: Design.Space.sm) {
                                Circle()
                                    .fill(option.accent)
                                    .frame(width: 18, height: 18)
                                    .overlay {
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.icon(.micro, weight: .bold))
                                                .foregroundStyle(Constants.VisualStyle.onAccent)
                                        }
                                    }
                                    .accessibilityHidden(true)
                                Text(option.title)
                                    .font(.ui(.body, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(Constants.VisualStyle.text)
                            }
                            .padding(.horizontal, Design.Space.md)
                            .frame(height: Constants.Layout.regularControlHeight)
                            .background(selected ? option.accentDim : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                            .hoverHighlight(isEnabled: !selected)
                            .fullHitTarget()
                        }
                        .buttonStyle(PPInteractiveButtonStyle())
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            SettingsRow(label: "内容库密度") {
                PPSegmentedPicker(
                    options: ListDensity.allCases.map { .init(value: $0, title: $0.title) },
                    selection: viewModel.libraryDensity,
                    onSelect: viewModel.setLibraryDensity
                )
            }
            SettingsRow(label: "快捷面板密度") {
                PPSegmentedPicker(
                    options: ListDensity.allCases.map { .init(value: $0, title: $0.title) },
                    selection: viewModel.panelDensity,
                    onSelect: viewModel.setPanelDensity
                )
            }
            SettingsRow(label: "默认排序") {
                PPSegmentedPicker(
                    options: MainWindowViewModel.EntrySortMode.allCases.map {
                        .init(value: $0, title: $0.title)
                    },
                    selection: viewModel.entrySortMode
                ) { viewModel.entrySortMode = $0 }
            }
            SettingsRow(label: "登录时启动") {
                Toggle("登录时启动", isOn: Binding(
                    get: { viewModel.launchAtLoginEnabled },
                    set: { viewModel.setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            SettingsRow(label: "自动更新") {
                Toggle("自动更新", isOn: Binding(
                    get: { viewModel.autoUpdateEnabled },
                    set: { viewModel.setAutoUpdateEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            SettingsRow(label: "软件版本", showsDivider: false) {
                HStack(spacing: Design.Space.sm) {
                    Text(viewModel.updaterStatusMessage)
                        .font(.ui(.caption))
                        .foregroundStyle(
                            viewModel.hasPendingAppUpdate
                                ? palette.accent
                                : Constants.VisualStyle.textSecondary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                    PPActionButton(
                        viewModel.updaterActionTitle,
                        systemImage: "arrow.triangle.2.circlepath",
                        variant: viewModel.hasPendingAppUpdate ? .primary : .secondary,
                        size: .compact
                    ) {
                        viewModel.checkForUpdates()
                    }
                }
            }
        }
    }
}

/// Every global action with its own set of interchangeable shortcuts.
private struct GlobalHotkeysSection: View {
    var body: some View {
        SettingsSection("全局快捷键", accessory: {
            Text("每项最多 \(GlobalHotkeyAction.maxBindings) 个 · 仅本机生效")
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
        }) {
            ForEach(GlobalHotkeyAction.allCases) { action in
                SettingsRow(
                    label: action.title,
                    hint: action.hint,
                    showsDivider: action != GlobalHotkeyAction.allCases.last
                ) {
                    MultiHotkeyBindingsField(action: action)
                }
            }
        }
    }
}

private struct PanelShortcutsSection: View {
    var body: some View {
        SettingsSection("面板内快捷键") {
            shortcutRow("选择词条", "↑  ↓")
            shortcutRow("执行所选词条", "↩")
            shortcutRow("仅复制", "⌘ C")
            shortcutRow("预览全文", "⌘ Y")
            shortcutRow("将输入存为便签或待办", "⇧ ↩", "⌥ ↩")
            shortcutRow("切换到下一组或上一组", "Tab", "⇧ Tab")
            shortcutRow("固定或取消固定", "⌘ P", showsDivider: false)
        }
    }

    private func shortcutRow(_ title: String, _ keys: String, _ alternate: String? = nil, showsDivider: Bool = true) -> some View {
        SettingsRow(label: title, dense: true, showsDivider: showsDivider) {
            HStack(spacing: Design.Space.xs) {
                KbdLabel(text: keys)
                if let alternate { KbdLabel(text: alternate) }
            }
        }
    }
}

private struct PanelBehaviorSection: View {
    @ObservedObject var viewModel: MainWindowViewModel
    @AppStorage(Constants.LocalDefaultsKey.restoreClipboardAfterPaste) private var restoreClipboardAfterPaste = false

    var body: some View {
        SettingsSection("快捷面板") {
            SettingsRow(
                label: "粘贴后恢复剪贴板",
                hint: "自动粘贴成功后恢复原有内容。仅复制时保留词条。"
            ) {
                Toggle("粘贴后恢复剪贴板", isOn: $restoreClipboardAfterPaste)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            SettingsRow(label: "固定面板") {
                Toggle("固定面板", isOn: Binding(
                    get: { viewModel.isPanelPinned },
                    set: { viewModel.setPanelPinned($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            SettingsRow(label: "显示底栏键位") {
                Toggle("显示底栏键位", isOn: Binding(
                    get: { viewModel.panelShowFooter },
                    set: { viewModel.setPanelShowFooter($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            SettingsRow(label: "面板尺寸", showsDivider: false) {
                PanelSizeControls(viewModel: viewModel)
            }
        }
    }
}

private struct PanelSizeControls: View {
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        HStack(spacing: 6) {
            dimensionStepper(
                label: "宽",
                value: Binding(
                    get: { Int(viewModel.panelContentSize.width.rounded()) },
                    set: { viewModel.setPanelContentWidth($0) }
                ),
                bounds: Int(Constants.panelMinContentSize.width)...Int(Constants.panelMaxContentSize.width)
            )
            dimensionStepper(
                label: "高",
                value: Binding(
                    get: { Int(viewModel.panelContentSize.height.rounded()) },
                    set: { viewModel.setPanelContentHeight($0) }
                ),
                bounds: Int(Constants.panelMinContentSize.height)...Int(Constants.panelMaxContentSize.height)
            )
            PPActionButton(
                systemImage: "arrow.counterclockwise",
                variant: .secondary,
                size: .compact
            ) {
                viewModel.resetPanelContentSize()
            }
            .ppHelp("恢复默认面板尺寸 (560 × 700)")
        }
    }

    private func dimensionStepper(label: String, value: Binding<Int>, bounds: ClosedRange<Int>) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.ui(.caption, weight: .medium))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
            Text("\(value.wrappedValue)")
                .font(.ui(.body))
                .monospacedDigit()
                .foregroundStyle(Constants.VisualStyle.text)
                .frame(width: 34, alignment: .trailing)
            Stepper(label, value: value, in: bounds, step: 20)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
        }
        .padding(.leading, 7)
        .padding(.trailing, 3)
        .frame(height: Constants.Layout.compactControlHeight)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Constants.VisualStyle.inputFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Constants.VisualStyle.border, lineWidth: Constants.Layout.hairline)
        )
    }
}

private struct PermissionSection: View {
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        let granted = viewModel.hasAccessibilityPermission
        SettingsSection("辅助功能权限") {
            Text(granted ? "已授权" : "未授权")
                .font(.ui(.body, weight: .medium))
                .foregroundStyle(granted ? Constants.VisualStyle.textSecondary : Constants.VisualStyle.warn)
        } content: {
            SettingsRow(
                label: "自动粘贴到原窗口",
                hint: granted ? nil : "授权后可直接粘贴。已授权但无法粘贴时，请重新检测或重置授权。",
                showsDivider: false
            ) {
                HStack(spacing: Design.Space.sm) {
                    if !granted {
                        PPActionButton("请求授权", variant: .primary) {
                            viewModel.requestAccessibilityPermission()
                        }
                    }
                    PPActionButton("系统设置", systemImage: "arrow.up.forward") {
                        viewModel.openAccessibilitySettings()
                    }
                    PPActionButton("重新检测", variant: .ghost) {
                        viewModel.refreshPermissionState()
                    }
                    Menu {
                        Button("重置授权", role: .destructive) {
                            viewModel.resetAccessibilityApproval()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 26, height: 26)
                            .hoverHighlight()
                    }
                    .ppMenu()
                    .ppHelp("更多权限操作")
                }
                .fixedSize()
            }
        }
    }
}

// MARK: - Activity and maintenance

private struct OperationOverviewSection: View {
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        SettingsSection("运行概况") {
            QuietIconButton(systemImage: "arrow.clockwise", help: "刷新运行状态") {
                viewModel.refreshOperationalStatus()
                viewModel.refreshUpdaterStatus()
                viewModel.refreshLogs()
            }
        } content: {
            SettingsRow(label: "当前版本", dense: true) {
                valueText(Constants.appVersionDisplay)
            }
            SettingsRow(label: "更新状态", dense: true) {
                Text(viewModel.updaterStatusMessage)
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 240, alignment: .trailing)
            }

            if let snapshot = viewModel.storageHealthSnapshot {
                SettingsRow(label: "数据大小", dense: true) {
                    valueText(ByteCountFormatter.string(fromByteCount: snapshot.databaseSizeBytes, countStyle: .file))
                }
                SettingsRow(label: "本地备份", dense: true) {
                    valueText("\(snapshot.backupCount) 份")
                }
                SettingsRow(label: "最近备份", dense: true) {
                    valueText(format(date: snapshot.latestBackupModifiedAt))
                }
            }

            if let summary = viewModel.executionHealthSummary {
                VStack(alignment: .leading, spacing: Design.Space.xs) {
                    Text("近 7 天执行")
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                    HStack(spacing: 0) {
                        executionStatCell(title: "总计", value: "\(summary.totalCount)", accentValue: false)
                        statDivider
                        executionStatCell(title: "成功", value: "\(summary.successCount)", accentValue: false)
                        statDivider
                        executionStatCell(title: "仅复制", value: "\(summary.clipboardOnlyCount)", accentValue: false)
                        statDivider
                        executionStatCell(
                            title: "失败",
                            value: "\(summary.failedCount)",
                            accentValue: summary.failedCount > 0
                        )
                    }
                    .padding(.vertical, Design.Space.sm)
                }
                .padding(.vertical, Design.Space.sm)
                .overlay(
                    Rectangle()
                        .fill(Constants.VisualStyle.divider)
                        .frame(height: Constants.Layout.hairline),
                    alignment: .bottom
                )

                SettingsRow(
                    label: "最近执行",
                    dense: true,
                    showsDivider: summary.latestFailureAt != nil
                ) {
                    valueText(format(date: summary.latestExecutionAt))
                }
                if let latestFailureAt = summary.latestFailureAt {
                    SettingsRow(label: "最近异常", dense: true, showsDivider: false) {
                        valueText(format(date: latestFailureAt))
                    }
                }
            } else {
                Text("暂无执行统计")
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                    .padding(.vertical, Design.Space.md)
            }
        }
    }

    private func valueText(_ value: String) -> some View {
        Text(value)
            .font(.ui(.body))
            .monospacedDigit()
            .foregroundStyle(Constants.VisualStyle.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private func format(date: Date?) -> String {
        guard let date else { return "暂无" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Constants.VisualStyle.divider)
            .frame(width: Constants.Layout.hairline, height: 22)
    }

    private func executionStatCell(title: String, value: String, accentValue: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
            Text(value)
                .font(.ui(.body, weight: .semibold))
                .foregroundStyle(accentValue ? Constants.VisualStyle.danger : Constants.VisualStyle.text)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }
}

private struct MaintenanceSection: View {
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        SettingsSection("备份与维护") {
            SettingsRow(label: "本地备份", hint: "手动备份会一直保留。") {
                HStack(spacing: Design.Space.sm) {
                    PPActionButton("打开备份目录", systemImage: "folder", variant: .ghost) {
                        viewModel.openBackupDirectory()
                    }
                    PPActionButton("立即备份", systemImage: "externaldrive.badge.plus", variant: .primary) {
                        viewModel.createBackupNow()
                    }
                }
            }
            SettingsRow(label: "导入词库", hint: "导入前会自动备份。") {
                HStack(spacing: Design.Space.sm) {
                    PPActionButton("导入 JSON") { viewModel.importLibraryFromJSON() }
                    PPActionButton("导入 Markdown") { viewModel.importLibraryFromMarkdown() }
                }
            }
            SettingsRow(label: "导出词库") {
                HStack(spacing: Design.Space.sm) {
                    PPActionButton("导出 JSON") { viewModel.exportLibraryAsJSON() }
                    PPActionButton("导出 Markdown") { viewModel.exportLibraryAsMarkdown() }
                }
            }
            SettingsRow(label: "应用更新", hint: viewModel.updaterStatusMessage) {
                PPActionButton(viewModel.updaterActionTitle, systemImage: "arrow.down.circle") {
                    viewModel.checkForUpdates()
                }
            }
            SettingsRow(label: "诊断与清理", hint: "清理仅移除 30 天前的执行日志。", showsDivider: false) {
                HStack(spacing: Design.Space.sm) {
                    PPActionButton("导出诊断", systemImage: "doc.zipper") {
                        viewModel.exportDiagnosticsBundle()
                    }
                    PPActionButton("清理日志", systemImage: "trash", variant: .danger) {
                        viewModel.cleanupLogs()
                    }
                }
            }
        }
        .disabled(viewModel.activeMaintenanceTask != nil)
    }
}

private struct DataLocationSection: View {
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        SettingsSection("数据位置") {
            PPActionButton("打开数据目录", systemImage: "folder", variant: .ghost) {
                viewModel.openDataDirectory()
            }
            .disabled(viewModel.activeMaintenanceTask != nil)
        } content: {
            if let snapshot = viewModel.storageHealthSnapshot {
                VStack(alignment: .leading, spacing: Design.Space.xs) {
                    pathRow(title: "数据库", value: snapshot.databaseURL.path)
                    pathRow(title: "备份目录", value: snapshot.backupDirectoryURL.path)
                    pathRow(title: "恢复隔离", value: snapshot.recoveryDirectoryURL.path)
                    pathRow(title: "日志目录", value: snapshot.logsDirectoryURL.path)
                    if let url = snapshot.latestBackupURL {
                        pathRow(title: "最近备份", value: url.path)
                    }
                }
            } else {
                Text("正在加载路径…")
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }
        }
    }

    private func pathRow(title: String, value: String) -> some View {
        HStack(spacing: Design.Space.sm) {
            Text(title)
                .font(.ui(.caption, weight: .medium))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.ui(.caption, mono: true))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .help(value)
            QuietIconButton(systemImage: "doc.on.doc", help: "复制\(title)路径") {
                copyPath(value)
            }
        }
    }

    private func copyPath(_ path: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
    }
}

private struct RecentExecutionsSection: View {
    @ObservedObject var viewModel: MainWindowViewModel

    var body: some View {
        SettingsSection("最近执行记录") {
            if viewModel.recentExecutionLogs.isEmpty {
                HStack(spacing: Design.Space.sm) {
                    Image(systemName: "tray")
                        .font(.icon(.base))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                    Text("暂无执行记录")
                        .font(.ui(.body))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, Design.Space.xs)
            } else {
                VStack(spacing: Design.Space.xs) {
                    ForEach(viewModel.recentExecutionLogs.prefix(6)) { log in
                        ExecutionLogRow(log: log, projectName: viewModel.projectName(for: log.projectId))
                    }
                }
                .padding(.top, 1)
            }
        }
    }
}

private struct ExecutionLogRow: View {
    let log: ExecutionLog
    let projectName: String

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xs) {
            HStack(spacing: Design.Space.sm) {
                Text(resultTitle)
                    .font(.ui(.body, weight: .semibold))
                    .foregroundStyle(resultColor)
                Text(projectName)
                    .lineLimit(1)
                    .font(.ui(.caption))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                Spacer(minLength: 0)
                Text(log.createdAt.formatted(date: .abbreviated, time: .standard))
                    .fixedSize()
                    .monospacedDigit()
                    .font(.ui(.caption))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }
            HStack(spacing: Design.Space.lg) {
                metaField(title: "目标应用", value: log.frontAppBundleId ?? "未知", mono: true)
                if let durationText {
                    metaField(title: "耗时", value: durationText)
                }
                metaField(title: "权限", value: log.hasAccessibility ? "已授权" : "未授权")
                metaField(title: "自动粘贴", value: log.pasteAttempted ? (log.pasteSuccess ? "成功" : "失败") : "未尝试")
                Spacer(minLength: 0)
            }
            if let failureReasonTitle {
                metaField(title: "失败原因", value: failureReasonTitle, isAlert: true)
            }
        }
        .padding(.vertical, Design.Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)
        }
    }

    private var resultTitle: String {
        switch log.result {
        case Constants.ExecutionResult.success.rawValue: return "成功"
        case Constants.ExecutionResult.clipboardOnly.rawValue: return "仅复制"
        default: return "失败"
        }
    }

    private var resultColor: Color {
        switch log.result {
        case Constants.ExecutionResult.success.rawValue: return Constants.VisualStyle.success
        case Constants.ExecutionResult.clipboardOnly.rawValue: return Constants.VisualStyle.warn
        default: return Constants.VisualStyle.danger
        }
    }

    private var durationText: String? {
        guard let totalDurationMs = log.totalDurationMs else { return nil }
        return "\(totalDurationMs) ms"
    }

    private var failureReasonTitle: String? {
        guard let failureReason = log.failureReason else { return nil }
        switch failureReason {
        case Constants.ExecutionFailureReason.clipboardWriteFailed.rawValue: return "剪贴板写入失败"
        case Constants.ExecutionFailureReason.accessibilityNotGranted.rawValue: return "辅助功能权限未授权"
        case Constants.ExecutionFailureReason.targetAppNotRestored.rawValue: return "原目标应用未恢复前台"
        case Constants.ExecutionFailureReason.pasteEventCreationFailed.rawValue: return "自动粘贴事件创建失败"
        default: return "未分类"
        }
    }

    private func metaField(title: String, value: String, mono: Bool = false, isAlert: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.ui(.caption))
                .fixedSize()
                .foregroundStyle(Constants.VisualStyle.textTertiary)
            Text(value)
                .font(.ui(.caption, weight: .medium, mono: mono))
                .monospacedDigit()
                .help(value)
                .foregroundStyle(isAlert ? Constants.VisualStyle.danger : Constants.VisualStyle.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

private struct CloudSyncSection: View {
    @ObservedObject var viewModel: MainWindowViewModel

    private enum CloudSyncField: Hashable {
        case endpoint
        case apiKey
    }

    @FocusState private var focusedField: CloudSyncField?
    private var _isShowingTrashRecoverySheet = SwiftUI.State(initialValue: false)
    private var _isShowingForceOverwriteAlert = SwiftUI.State(initialValue: false)

    init(viewModel: MainWindowViewModel) {
        self.viewModel = viewModel
    }

    private var isShowingTrashRecoverySheet: Bool {
        get { _isShowingTrashRecoverySheet.wrappedValue }
        nonmutating set { _isShowingTrashRecoverySheet.wrappedValue = newValue }
    }

    private var isShowingForceOverwriteAlert: Bool {
        get { _isShowingForceOverwriteAlert.wrappedValue }
        nonmutating set { _isShowingForceOverwriteAlert.wrappedValue = newValue }
    }

    private var isBusy: Bool {
        viewModel.activeMaintenanceTask != nil
    }

    private var trimmedEndpoint: String {
        viewModel.cloudSyncEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isConfigured: Bool {
        !trimmedEndpoint.isEmpty
    }

    private var hasUnsavedConfig: Bool {
        viewModel.hasUnsavedCloudSyncConfig
    }

    private var autoSyncModeDescription: String {
        viewModel.cloudSyncEnabled
            ? "启动、切回前台、修改后 2 秒以及每 45 秒自动同步一次"
            : "已关闭，只在点「立即双向同步」时同步"
    }

    private var channelDisplayName: String {
        let lower = trimmedEndpoint.lowercased()
        if lower.hasPrefix("https://") { return "HTTPS 同步服务" }
        if lower.hasPrefix("http://") { return "HTTP 同步服务" }
        return isConfigured ? "本地或 iCloud 文件" : "未配置通道"
    }

    /// 一次都没同步过时不能说「与云端一致」，只报本地有没有待推送的修改。
    private var versionStatusText: String {
        if let rev = viewModel.cloudRemoteRevision ?? viewModel.lastSyncReport?.remoteRevision, rev > 0 {
            return "云端 r\(rev) · \(localDeltaStatusText)"
        }
        return viewModel.hasPendingLocalChanges ? "等待首次同步 · \(localDeltaStatusText)" : "等待首次同步"
    }

    private var localDeltaStatusText: String {
        if viewModel.hasPendingLocalChanges {
            let count = max(viewModel.pendingLocalDelta, 1)
            return "有 \(count) 项本地待推送"
        }
        return "与云端一致"
    }

    var body: some View {
        SettingsSection("云端同步") {
            if viewModel.syncBadgeState != .unconfigured {
                SyncStatusBadge(state: viewModel.syncBadgeState, compact: true)
            }
        } content: {
            if viewModel.isSyncAuthPaused || viewModel.isCloudSyncSecretAccessDenied {
                authPausedBanner
                    .padding(.top, Design.Space.sm)
            } else if let syncError = viewModel.lastSyncErrorMessage,
                      viewModel.cloudSyncConnectionHealthy == false,
                      viewModel.cloudSyncEndpointValidationError == nil {
                Text(syncError)
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Design.Space.sm) {
                HStack(alignment: .center) {
                    Text("同步地址")
                        .font(.ui(.caption, weight: .medium))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                    Spacer()
                    PPActionButton("选择本地文件…", systemImage: "folder", variant: .ghost) {
                        viewModel.chooseCloudSyncFileLocation()
                    }
                    .fixedSize()
                    // 幽灵按钮没有底色，抵掉自身内边距后文字才和下方输入框右缘对齐。
                    .padding(.trailing, -Design.Space.md)
                }

                TextField("同步地址", text: $viewModel.cloudSyncEndpoint, prompt: Text("https://… 或本地文件路径"))
                    .textFieldStyle(.plain)
                    .font(.ui(.caption, mono: true))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .focused($focusedField, equals: .endpoint)
                    .padding(.horizontal, Design.Space.md)
                    .frame(height: Constants.Layout.regularControlHeight)
                    .focusableInputSurface(isFocused: focusedField == .endpoint, cornerRadius: 6)
                    .onSubmit {
                        commitCloudSyncConfig()
                    }

                if let endpointError = viewModel.cloudSyncEndpointValidationError {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.icon(.micro))
                            .foregroundStyle(Constants.VisualStyle.danger)
                            .padding(.top, 1)
                        Text(endpointError)
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Constants.VisualStyle.dangerDim)
                    )
                }

                HStack(alignment: .center) {
                    Text("访问令牌 (Token)")
                        .font(.ui(.caption, weight: .medium))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                    Spacer()
                    PPActionButton("生成 Token", systemImage: "key", variant: .ghost) {
                        viewModel.generateNewCloudSyncToken()
                    }
                    .fixedSize()
                    // 幽灵按钮没有底色，抵掉自身内边距后文字才和下方输入框右缘对齐。
                    .padding(.trailing, -Design.Space.md)
                }

                SecureField("访问令牌", text: $viewModel.cloudSyncApiKey, prompt: Text("不少于 12 位字符（本地文件同步可留空）"))
                    .textFieldStyle(.plain)
                    .font(.ui(.caption, mono: true))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .focused($focusedField, equals: .apiKey)
                    .padding(.horizontal, Design.Space.md)
                    .frame(height: Constants.Layout.regularControlHeight)
                    .focusableInputSurface(isFocused: focusedField == .apiKey, cornerRadius: 6)
                    .onSubmit {
                        commitCloudSyncConfig()
                    }

                configPersistenceBar
            }
            .padding(.top, Design.Space.md)

            if isConfigured {
                SettingsRow(label: "自动同步", hint: autoSyncModeDescription) {
                    Toggle("自动同步", isOn: Binding(
                        get: { viewModel.cloudSyncEnabled },
                        set: { viewModel.setCloudSyncEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .padding(.top, Design.Space.md)
                syncActions
                telemetryOverview
                    .padding(.top, Design.Space.xl)
            } else {
                Text("手机配对需要 HTTPS 同步服务。仅在 Mac 之间同步时，也可选择 iCloud 云盘中的文件。")
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Design.Space.xl)
            }

            HStack(spacing: Design.Space.sm) {
                PPActionButton("最近删除", systemImage: "trash", variant: .ghost) {
                    showRecentlyDeleted()
                }
                .help("恢复最近 30 天内删除的词条")
                Spacer()
                advancedMenu
            }
            .padding(.top, Design.Space.xl)
        }
        .onDisappear {
            // 可能只填了一半，不能替用户保存；输入框里的内容会留着，回来可以接着填。
            if viewModel.hasUnsavedCloudSyncConfig {
                viewModel.bannerMessage = "同步配置还没有保存，仍在使用原来的配置。"
            }
        }
        .sheet(isPresented: $viewModel.isShowingMobilePairingQR) {
            MobilePairingQRSheet(viewModel: viewModel)
        }
        .sheet(isPresented: _isShowingTrashRecoverySheet.projectedValue) {
            SoftDeletedEntriesRecoverySheet(viewModel: viewModel)
        }
        .alert("确认强制以本机覆盖云端？", isPresented: _isShowingForceOverwriteAlert.projectedValue) {
            Button("取消", role: .cancel) {}
            Button("强制覆盖云端", role: .destructive) {
                viewModel.forcePushLocalToCloud()
            }
        } message: {
            Text("此操作将以当前 Mac 的本地数据作为唯一基准覆盖云端快照，并软删云端多出的非内置分组与词条。操作前请确认其他设备没有尚未合并的修改。")
        }
    }

    private var syncActions: some View {
        VStack(spacing: 0) {
            SettingsRow(label: "手动同步") {
                HStack(spacing: Design.Space.sm) {
                    PPActionButton("测试连接", variant: .secondary) {
                        viewModel.testCloudSyncConnection()
                    }
                    PPActionButton(
                        hasUnsavedConfig ? "保存并同步" : "立即双向同步",
                        systemImage: "arrow.triangle.2.circlepath",
                        variant: hasUnsavedConfig ? .secondary : .primary
                    ) {
                        viewModel.syncCloudNow(saveDraft: true)
                    }
                    .help("先拉取云端更新并合并冲突，再推送本地新变更")
                }
                .disabled(isBusy || viewModel.syncBadgeState == .syncing)
            }
            SettingsRow(label: "手机配对", hint: "配对信息包含访问令牌，请妥善保管。") {
                HStack(spacing: Design.Space.sm) {
                    PPActionButton("复制手机配置", systemImage: "doc.on.doc", variant: .ghost) {
                        viewModel.copyMobileSyncBundleToClipboard()
                    }
                    PPActionButton("扫码配对手机", systemImage: "qrcode") {
                        viewModel.openMobilePairingQRSheet()
                    }
                }
            }
        }
    }

    private func showRecentlyDeleted() {
        viewModel.refreshRecentSoftDeletedEntries()
        isShowingTrashRecoverySheet = true
    }

    /// 没配置同步也要能打开：删除后的恢复入口就在这里，其他弹窗的说明都指向它。
    private var advancedMenu: some View {
        Menu {
            Button("仅从云端拉取合并到本地") {
                viewModel.pullCloudOnly()
            }
            .disabled(isBusy || !isConfigured || hasUnsavedConfig)

            Button("查看最近 30 天已删除（按条恢复）") {
                showRecentlyDeleted()
            }

            Divider()

            Button("强制以本机覆盖云端…", role: .destructive) {
                isShowingForceOverwriteAlert = true
            }
            .disabled(isBusy || !isConfigured || hasUnsavedConfig)

            Divider()

            Button("复制服务端部署命令") {
                viewModel.copyOpenSourceDeployCommand()
            }
        } label: {
            HStack(spacing: Design.Space.sm) {
                Text("高级操作")
                    .font(.ui(.body, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.icon(.micro, weight: .semibold))
            }
            .foregroundStyle(Constants.VisualStyle.textSecondary)
            .padding(.horizontal, Design.Space.md)
            .frame(height: Constants.Layout.compactControlHeight)
            .hoverHighlight()
            .fullHitTarget()
        }
        .ppMenu()
    }

    private var authPausedBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.octagon.fill")
                .font(.icon(.base, weight: .semibold))
                .foregroundStyle(Constants.VisualStyle.danger)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.isCloudSyncSecretAccessDenied ? "升级后需重新确认同步令牌，后台自动同步已暂停" : "云端同步鉴权异常，后台自动同步已暂停")
                    .font(.ui(.body, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.danger)
                Text(
                    viewModel.isCloudSyncSecretAccessDenied
                        ? "由于当前构建为无团队证书签名，升级后系统钥匙串拒绝静默读取旧 Token。重新粘贴一次访问令牌并保存后，后续升级将使用本机加密凭据文件持久保存。"
                        : "请核对访问令牌 (Token) 或同步地址并保存配置，然后点击“测试连接”或“立即双向同步”手动重试。"
                )
                    .font(.ui(.caption))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Design.Space.md)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Constants.VisualStyle.dangerDim)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Constants.VisualStyle.danger.opacity(0.32), lineWidth: Constants.Layout.hairline)
        )
    }

    private var telemetryOverview: some View {
        let report = viewModel.lastSyncReport
        return VStack(alignment: .leading, spacing: Design.Space.sm) {
            HStack(spacing: 6) {
                SectionHeading("同步状态")
                Spacer(minLength: 0)
                if viewModel.cloudSyncConnectionStatus != "未检测" && viewModel.cloudSyncConnectionStatus != "未配置同步地址" {
                    Text(viewModel.cloudSyncConnectionStatus)
                        .font(.ui(.caption, weight: .medium))
                        .foregroundStyle(
                            viewModel.cloudSyncConnectionHealthy == false
                                ? Constants.VisualStyle.danger
                                : Constants.VisualStyle.textTertiary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                telemetryRow(
                    label: "通道与设备",
                    value: [channelDisplayName, report?.deviceId].compactMap { $0 }.joined(separator: " · ")
                )

                telemetryRow(
                    label: "版本与状态",
                    value: versionStatusText,
                    valueColor: viewModel.hasPendingLocalChanges ? Constants.VisualStyle.warn : Constants.VisualStyle.textSecondary
                )

                if let report {
                    telemetryRow(
                        label: "上次同步",
                        value: "\(report.syncedAt.formatted(date: .abbreviated, time: .shortened)) · \(report.direction.displayName)"
                    )

                    Rectangle()
                        .fill(Constants.VisualStyle.divider)
                        .frame(height: Constants.Layout.hairline)
                        .padding(.vertical, 2)

                    HStack(alignment: .top, spacing: Design.Space.md) {
                        telemetryStatColumn(
                            title: "拉取入库",
                            detail: pullStatsSummary(report)
                        )
                        telemetryStatColumn(
                            title: "推送上云",
                            detail: pushStatsSummary(report)
                        )
                        telemetryStatColumn(
                            title: "冲突保留",
                            detail: "\(report.conflictsPreserved) 处（已自动留存历史版本）",
                            highlight: report.conflictsPreserved > 0 ? Constants.VisualStyle.warn : nil
                        )
                    }

                    if let errorMessage = report.errorMessage, !errorMessage.isEmpty {
                        Text("最近异常：\(errorMessage)")
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    telemetryRow(
                        label: "上次同步",
                        value: viewModel.cloudSyncLastStatus,
                        valueColor: Constants.VisualStyle.textTertiary
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var configPersistenceBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(hasUnsavedConfig ? Constants.VisualStyle.warn : Constants.VisualStyle.textQuaternary)
                    .frame(width: 5, height: 5)
                Text(hasUnsavedConfig ? "有修改未保存" : (isConfigured ? "配置已保存" : "填写同步地址后保存"))
                    .font(.ui(.caption, weight: hasUnsavedConfig ? .medium : .regular))
                    .foregroundStyle(hasUnsavedConfig ? Constants.VisualStyle.warn : Constants.VisualStyle.textTertiary)
            }
            Spacer(minLength: 0)
            PPActionButton(
                "保存配置",
                variant: hasUnsavedConfig ? .primary : .secondary,
                size: .compact
            ) {
                commitCloudSyncConfig(showBanner: true)
            }
            .disabled(!hasUnsavedConfig && isConfigured)
        }
        .padding(.top, 2)
    }

    private func telemetryRow(
        label: String,
        value: String,
        valueColor: Color = Constants.VisualStyle.textSecondary
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.ui(.caption))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func telemetryStatColumn(title: String, detail: String, highlight: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
            Text(detail)
                .font(.ui(.caption, weight: .medium))
                .foregroundStyle(highlight ?? Constants.VisualStyle.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pullStatsSummary(_ report: CloudSyncReport) -> String {
        let groupDelta = "分组 +\(report.pulledProjectsCreated)/更\(report.pulledProjectsUpdated)"
        let entryDelta = "词条 +\(report.pulledEntriesCreated)/更\(report.pulledEntriesUpdated)"
        let deletePart = report.pulledDeletionsCount > 0 ? " · 删\(report.pulledDeletionsCount)" : ""
        return "\(groupDelta) · \(entryDelta)\(deletePart)"
    }

    private func pushStatsSummary(_ report: CloudSyncReport) -> String {
        if report.pushedChangesCount > 0 {
            return "已推送 \(report.pushedChangesCount) 项"
        }
        if let reason = report.skippedPushReason, !reason.isEmpty {
            return reason
        }
        if report.actionMode == .pullOnly {
            return "仅拉取模式，未推送"
        }
        return "本地无新变更，未推送"
    }

    private func commitCloudSyncConfig(showBanner: Bool = true) {
        viewModel.saveCloudSyncSettings(showBanner: showBanner)
    }
}

private struct SoftDeletedEntriesRecoverySheet: View {
    @Environment(\.appPalette) private var palette
    @ObservedObject var viewModel: MainWindowViewModel
    @Environment(\.dismiss) private var dismiss

    private var _selectedIds = SwiftUI.State(initialValue: Set<String>())

    init(viewModel: MainWindowViewModel) {
        self.viewModel = viewModel
    }

    private var selectedIds: Set<String> {
        get { _selectedIds.wrappedValue }
        nonmutating set { _selectedIds.wrappedValue = newValue }
    }

    private var allSelected: Bool {
        !viewModel.recentSoftDeletedEntries.isEmpty
            && selectedIds.count == viewModel.recentSoftDeletedEntries.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "trash.slash")
                    .font(.icon(.base, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Text("最近 30 天已删除词条")
                    .font(.ui(.heading, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.text)
                if !viewModel.recentSoftDeletedEntries.isEmpty {
                    Text("\(viewModel.recentSoftDeletedEntries.count) 条")
                        .font(.ui(.caption))
                        .monospacedDigit()
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                }
                Spacer(minLength: 0)
                QuietIconButton(systemImage: "arrow.clockwise", help: "刷新最近删除记录") {
                    viewModel.refreshRecentSoftDeletedEntries()
                }
                PPActionButton("关闭", variant: .ghost, size: .compact) {
                    dismiss()
                }
            }

            Text("勾选要找回的词条后恢复。恢复的词条会在下次同步时一并传到云端。")
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if viewModel.recentSoftDeletedEntries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle")
                        .font(.icon(.hero, weight: .light))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                    Text("最近 30 天内没有已删除词条")
                        .font(.ui(.title, weight: .medium))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Constants.VisualStyle.tintSubtle)
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(viewModel.recentSoftDeletedEntries) { item in
                            deletedItemRow(item)
                        }
                    }
                    .padding(2)
                }
                .frame(minHeight: 240, maxHeight: 340)
            }

            HStack(spacing: 10) {
                if !viewModel.recentSoftDeletedEntries.isEmpty {
                    PPActionButton(
                        allSelected ? "取消全选" : "全选",
                        variant: .secondary,
                        size: .compact
                    ) {
                        if allSelected {
                            selectedIds.removeAll()
                        } else {
                            selectedIds = Set(viewModel.recentSoftDeletedEntries.map(\.id))
                        }
                    }

                    Text("已选 \(selectedIds.count) 项")
                        .font(.ui(.caption))
                        .monospacedDigit()
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                }

                Spacer(minLength: 0)

                PPActionButton(
                    selectedIds.isEmpty ? "恢复所选" : "恢复所选 (\(selectedIds.count))",
                    systemImage: "arrow.uturn.backward",
                    variant: .primary,
                    size: .regular
                ) {
                    let ids = Array(selectedIds)
                    viewModel.restoreSoftDeletedEntries(ids: ids)
                    selectedIds.subtract(ids)
                }
                .disabled(selectedIds.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 580)
        .background(Constants.VisualStyle.surfaceRaised)
        .onAppear {
            viewModel.refreshRecentSoftDeletedEntries()
        }
        .onChange(of: viewModel.recentSoftDeletedEntries) { _, items in
            let validIds = Set(items.map(\.id))
            selectedIds = selectedIds.intersection(validIds)
        }
    }

    private func deletedItemRow(_ item: SoftDeletedEntryItem) -> some View {
        let isSelected = selectedIds.contains(item.id)
        return HStack(alignment: .center, spacing: 10) {
            Button {
                if isSelected {
                    selectedIds.remove(item.id)
                } else {
                    selectedIds.insert(item.id)
                }
            } label: {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.icon(.base))
                    .foregroundStyle(isSelected ? palette.accent : Constants.VisualStyle.textTertiary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.projectName)
                        .font(.ui(.micro, weight: .medium))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Constants.VisualStyle.tintMedium)
                        )
                    Text(item.title.isEmpty ? "无标题词条" : item.title)
                        .font(.ui(.body, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("删于 \(PPRelativeTimeFormatter.relativeString(from: item.deletedAt))")
                        .font(.ui(.micro))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                }

                if !item.previewLine.isEmpty {
                    Text(item.previewLine)
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            PPActionButton("恢复", variant: .secondary, size: .compact) {
                viewModel.restoreSoftDeletedEntries(ids: [item.id])
                selectedIds.remove(item.id)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? palette.accentDim : Constants.VisualStyle.tintSubtle)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    isSelected ? palette.accentBorder : Constants.VisualStyle.border,
                    lineWidth: Constants.Layout.hairline
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelected {
                selectedIds.remove(item.id)
            } else {
                selectedIds.insert(item.id)
            }
        }
    }
}

private struct MobilePairingQRSheet: View {
    @Environment(\.appPalette) private var palette
    @ObservedObject var viewModel: MainWindowViewModel
    @Environment(\.dismiss) private var dismiss

    private var payloadJSON: String {
        viewModel.makeMobileSyncBundleJSON(pretty: false) ?? ""
    }

    /// 只在打开时生成一次；放在 `body` 里计算会让每次刷新都重新渲染二维码。
    private let _qrImage: SwiftUI.State<NSImage?>
    private var qrImage: NSImage? { _qrImage.wrappedValue }

    init(viewModel: MainWindowViewModel) {
        self.viewModel = viewModel
        _qrImage = SwiftUI.State(initialValue: nil)
    }

    private static func makeQRImage(payloadJSON: String) -> NSImage? {
        guard !payloadJSON.isEmpty else { return nil }
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payloadJSON.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.icon(.small, weight: .semibold))
                        .foregroundStyle(palette.accent)
                    Text("手机扫码配对云端同步")
                        .font(.ui(.title, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.text)
                }
                Spacer()
                PPActionButton("关闭", variant: .ghost, size: .compact) {
                    dismiss()
                }
            }

            if let warning = viewModel.mobileSyncEndpointWarning {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.icon(.small))
                        .foregroundStyle(Constants.VisualStyle.warn)
                    Text(warning)
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Constants.VisualStyle.warnDim)
                )
            }

            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 196, height: 196)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Constants.VisualStyle.border, lineWidth: Constants.Layout.hairline)
                        )

                    if let qrImage {
                        Image(nsImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 172, height: 172)
                    } else {
                        Text("未配置同步地址")
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("在手机上配对")
                        .font(.ui(.body, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.text)

                    Text("打开「设置 → 云端同步」，选择「扫码配对」。也可复制配对配置到手机，再选择「粘贴配置」。\n\n二维码包含访问令牌，请勿分享。")
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("当前同步地址")
                            .font(.ui(.micro))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                        Text(viewModel.cloudSyncEndpoint)
                            .font(.ui(.caption, mono: true))
                            .foregroundStyle(Constants.VisualStyle.text)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Constants.VisualStyle.inputFill)
                    )

                    HStack(spacing: 8) {
                        PPActionButton("复制配对配置", systemImage: "doc.on.doc", variant: .primary, size: .compact, fillsAvailableWidth: true) {
                            viewModel.copyMobileSyncBundleToClipboard()
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 500)
        .background(Constants.VisualStyle.surfaceRaised)
        .onAppear {
            _qrImage.wrappedValue = Self.makeQRImage(payloadJSON: payloadJSON)
        }
    }
}
