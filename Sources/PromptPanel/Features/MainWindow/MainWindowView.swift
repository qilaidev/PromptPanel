import AppKit
import Foundation
import SwiftUI

struct MainWindowView: View {
    private var palette: AppPalette { viewModel.appPalette }
    @ObservedObject var viewModel: MainWindowViewModel
    private let showsSidebar = SwiftUI.State(initialValue: true)
    private let preferredSidebarWidth = SwiftUI.State(initialValue: LibraryView.savedSidebarWidth)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var _isSyncPopoverOpen = SwiftUI.State(initialValue: false)

    init(viewModel: MainWindowViewModel) {
        self.viewModel = viewModel
    }

    private var isContextDropdownOpen: Bool {
        get { viewModel.isContextDropdownOpen }
        nonmutating set { viewModel.isContextDropdownOpen = newValue }
    }

    private var isSyncPopoverOpen: Bool {
        get { _isSyncPopoverOpen.wrappedValue }
        nonmutating set { _isSyncPopoverOpen.wrappedValue = newValue }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Constants.VisualStyle.surface
                .ignoresSafeArea()

            GeometryReader { geometry in
                let width = visibleSidebarWidth(in: geometry.size.width)
                VStack(spacing: 0) {
                    windowHeader(sidebarWidth: width)
                    if let bannerMessage = viewModel.bannerMessage {
                        SettingsBanner(
                            message: bannerMessage,
                            isBusy: viewModel.activeMaintenanceTask != nil,
                            onDismiss: { viewModel.bannerMessage = nil }
                        )
                        .padding(.leading, width + Design.Space.xl)
                        .padding(.trailing, Design.Space.xl)
                        .padding(.top, Design.Space.md)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    Group {
                        switch viewModel.selectedTab {
                        case .library:
                            LibraryView(
                                viewModel: viewModel,
                                sidebarWidth: preferredSidebarWidth.projectedValue,
                                visibleSidebar: width
                            )
                        case .settings:
                            SettingsView(viewModel: viewModel)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transaction { $0.animation = nil }
                    .allowsHitTesting(!isContextDropdownOpen)
                }
                .background(alignment: .leading) {
                    Constants.VisualStyle.sidebar.frame(width: width)
                }
            }

            if isContextDropdownOpen {
                Button("") {
                    closeContextDropdownImmediately()
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.plain)
                .frame(width: 0, height: 0)
                .opacity(0)
                .allowsHitTesting(false)

                Color.black.opacity(0.001)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .padding(.top, Constants.Layout.headerHeight)
                    .onTapGesture {
                        closeContextDropdownImmediately()
                    }
                    .zIndex(10)

                contextSwitcherDropdown
                    .padding(.leading, showsSidebar.wrappedValue ? Design.Space.md : contextSwitcherInset)
                    .padding(.top, showsSidebar.wrappedValue ? 0 : Constants.Layout.headerHeight + 4)
                    .padding(.bottom, showsSidebar.wrappedValue ? LibraryView.defaultGroupFooterHeight + 4 : 0)
                    .frame(
                        maxWidth: .infinity,
                        maxHeight: .infinity,
                        alignment: showsSidebar.wrappedValue ? .bottomLeading : .topLeading
                    )
                    .zIndex(20)
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(viewModel.appTheme.preferredColorScheme)
        .frame(
            minWidth: Constants.MainWindowLayout.minContentSize.width,
            minHeight: Constants.MainWindowLayout.minContentSize.height
        )
        // Include the title bar in the minimum window height.
        .ignoresSafeArea(.container, edges: .top)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isContextDropdownOpen)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: viewModel.bannerMessage != nil)
        .onChange(of: viewModel.selectedTab) { _, _ in
            if isContextDropdownOpen {
                closeContextDropdownImmediately()
            }
            if isSyncPopoverOpen {
                isSyncPopoverOpen = false
            }
        }
        .onDisappear {
            if isContextDropdownOpen {
                closeContextDropdownImmediately()
            }
            if isSyncPopoverOpen {
                isSyncPopoverOpen = false
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.projectDraft != nil },
            set: { if !$0 { viewModel.projectDraft = nil } }
        )) {
            if let draftBinding = projectDraftBinding {
                ProjectEditorSheet(
                    draft: draftBinding,
                    onSave: viewModel.saveProjectDraft,
                    failureMessage: { viewModel.bannerMessage }
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.entryDraft != nil },
            set: { if !$0 { viewModel.entryDraft = nil } }
        )) {
            if let draftBinding = entryDraftBinding {
                EntryEditorSheet(
                    draft: draftBinding,
                    projects: viewModel.targetProjects(excluding: ""),
                    onSave: viewModel.saveEntryDraft,
                    failureMessage: { viewModel.bannerMessage }
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.deleteProjectState != nil },
            set: { if !$0 { viewModel.deleteProjectState = nil } }
        )) {
            if let deletionBinding = deleteProjectBinding {
                ProjectMigrationSheet(
                    state: deletionBinding,
                    targets: viewModel.targetProjects(excluding: deletionBinding.wrappedValue.project.id),
                    onConfirm: viewModel.confirmDeleteProject,
                    failureMessage: { viewModel.bannerMessage }
                )
            }
        }
        .alert(
            "删除词条？",
            isPresented: Binding(
                get: { viewModel.entryPendingDeletion != nil },
                set: { if !$0 { viewModel.entryPendingDeletion = nil } }
            ),
            presenting: viewModel.entryPendingDeletion
        ) { _ in
            Button("删除", role: .destructive) {
                viewModel.confirmDeleteEntry()
            }
            Button("取消", role: .cancel) {
                viewModel.entryPendingDeletion = nil
            }
        } message: { entry in
            Text("“\(entry.title)” 删除后可在「设置 → 云端同步 → 最近删除」中按条恢复。")
        }
        .tint(palette.accent)
        .environment(\.appPalette, palette)
    }

    // MARK: - Header & Floating Context Switcher

    private var contextSwitcherInset: CGFloat {
        WindowChrome.trafficLightInset + Constants.Layout.compactControlHeight + Design.Space.sm
    }

    // 标题栏、通知和分组列表共用同一条分界，拖动列宽时不会错位。
    private func visibleSidebarWidth(in width: CGFloat) -> CGFloat {
        guard viewModel.selectedTab == .library else { return SettingsView.sidebarWidth }
        guard showsSidebar.wrappedValue else { return 0 }
        return min(preferredSidebarWidth.wrappedValue, LibraryView.sidebarLimit(in: width).upperBound)
    }

    private func windowHeader(sidebarWidth: CGFloat) -> some View {
        HStack(spacing: sidebarWidth > 0 ? 0 : Design.Space.sm) {
            if sidebarWidth > 0 {
                HStack(spacing: 0) {
                    Spacer(minLength: WindowChrome.trafficLightInset)
                    if viewModel.selectedTab == .library {
                        sidebarToggle
                    } else {
                        Button {
                            viewModel.selectedTab = .library
                        } label: {
                            Label("内容库", systemImage: "chevron.left")
                                .font(.ui(.body, weight: .medium))
                                .foregroundStyle(Constants.VisualStyle.sidebarText)
                                .padding(.horizontal, Design.Space.md)
                                .frame(height: Constants.Layout.compactControlHeight)
                                .hoverHighlight(fill: Constants.VisualStyle.sidebarHover)
                                .roundedHitTarget(cornerRadius: 6)
                        }
                        .buttonStyle(.plain)
                        .ppHelp("返回内容库")
                    }
                }
                .padding(.trailing, Design.Space.lg)
                .frame(width: sidebarWidth)
            } else {
                sidebarToggle
                    .padding(.leading, WindowChrome.trafficLightInset)
                contextSwitcher
            }

            HStack(spacing: Design.Space.md) {
                if viewModel.selectedTab == .library {
                    Text(viewModel.selectedProject?.name ?? "全部内容")
                        .font(.ui(.heading, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.text)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(viewModel.displayedEntries.count) 条")
                        .font(.ui(.caption))
                        .monospacedDigit()
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .fixedSize()
                } else {
                    Text("设置")
                        .font(.ui(.heading, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.text)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: Design.Space.lg)
                headerSyncCapsule
                PPActionButton("参考词库", systemImage: "rectangle.split.2x1", variant: .ghost) {
                    closeContextDropdownImmediately()
                    viewModel.openReferenceWindow()
                }
                .fixedSize()
                .help("打开参考词库 (⌘⇧N)")
                if viewModel.selectedTab == .library {
                    QuietIconButton(systemImage: "gearshape", help: "设置 (⌘,)") {
                        closeContextDropdownImmediately()
                        viewModel.selectedTab = .settings
                    }
                }
            }
            .padding(.leading, sidebarWidth > 0 ? Design.Space.xl : Design.Space.md)
            .padding(.trailing, Design.Space.lg)
            .frame(height: Constants.Layout.headerHeight)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Constants.VisualStyle.divider).frame(height: Constants.Layout.hairline)
            }
        }
        .frame(height: Constants.Layout.headerHeight)
        // 标题栏空白处保留原生窗口拖动，只在下拉已打开时截取点击。
        .background {
            if isContextDropdownOpen {
                Color.clear.contentShape(Rectangle()).onTapGesture { closeContextDropdownImmediately() }
            }
        }
    }

    private var sidebarToggle: some View {
        QuietIconButton(
            systemImage: "sidebar.left",
            tint: showsSidebar.wrappedValue ? Constants.VisualStyle.sidebarText : Constants.VisualStyle.textSecondary,
            hoverFill: showsSidebar.wrappedValue ? Constants.VisualStyle.sidebarHover : Constants.VisualStyle.surfaceHover,
            help: showsSidebar.wrappedValue ? "隐藏分组侧栏" : "显示分组侧栏"
        ) {
            closeContextDropdownImmediately()
            showsSidebar.wrappedValue.toggle()
        }
    }

    @ViewBuilder
    private var headerSyncCapsule: some View {
        if viewModel.syncBadgeState == .unconfigured || viewModel.hasUnsavedCloudSyncConfig {
            // 没配置同步的人不需要一直看到一个「未配置」状态，只留入口。
            QuietIconButton(systemImage: "cloud", help: "前往设置配置多设备云端同步") {
                openSyncSettings()
            }
        } else {
            configuredSyncCapsule
        }
    }

    private func openSyncSettings() {
        if isContextDropdownOpen {
            closeContextDropdownImmediately()
        }
        viewModel.selectedTab = .settings
        viewModel.selectedSettingsArea = .cloudSync
    }

    private var configuredSyncCapsule: some View {
        HStack(spacing: 1) {
            Button {
                if isContextDropdownOpen {
                    closeContextDropdownImmediately()
                }
                viewModel.syncCloudNow()
            } label: {
                SyncStatusBadge(state: viewModel.syncBadgeState, compact: true)
            }
            .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 6))
            .help("立即双向同步")
            .contextMenu {
                Button("立即双向同步") {
                    viewModel.syncCloudNow()
                }
                Button("仅拉取云端合并到本地") {
                    viewModel.pullCloudOnly()
                }
                Divider()
                Button("打开同步设置") {
                    openSyncSettings()
                }
            }

            Button {
                if isContextDropdownOpen {
                    closeContextDropdownImmediately()
                }
                isSyncPopoverOpen.toggle()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.icon(.micro, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                    .frame(width: 20, height: Constants.Layout.compactControlHeight)
                    .hoverHighlight(cornerRadius: 6)
                    .roundedHitTarget(cornerRadius: 6)
            }
            .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 6))
            .ppHelp("查看同步详情与模式")
            .popover(isPresented: Binding(
                get: { isSyncPopoverOpen },
                set: { isSyncPopoverOpen = $0 }
            ), arrowEdge: .bottom) {
                headerSyncPopover
            }
        }
    }

    private var headerSyncPopover: some View {
        VStack(alignment: .leading, spacing: Design.Space.md) {
            HStack(spacing: Design.Space.sm) {
                SyncStatusBadge(state: viewModel.syncBadgeState, compact: false)
                Spacer(minLength: 8)
                Text(viewModel.cloudSyncEnabled ? "自动双向同步" : "手动同步")
                    .font(.ui(.caption, weight: .medium))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
            }

            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)

            if let report = viewModel.lastSyncReport {
                VStack(alignment: .leading, spacing: 4) {
                    syncPopoverRow(label: "上次同步", value: EntryDateFormat.full(report.syncedAt))
                    syncPopoverRow(label: "执行方向", value: report.direction.displayName)
                    if let rev = report.remoteRevision ?? viewModel.cloudRemoteRevision {
                        syncPopoverRow(label: "云端版本", value: "r\(rev)")
                    }
                    syncPopoverRow(label: "拉取分组", value: "新增 \(report.pulledProjectsCreated)  ·  更新 \(report.pulledProjectsUpdated)")
                    syncPopoverRow(label: "拉取词条", value: "新增 \(report.pulledEntriesCreated)  ·  更新 \(report.pulledEntriesUpdated)  ·  删除 \(report.pulledDeletionsCount)")
                    syncPopoverRow(
                        label: "上传",
                        value: report.pushedChangesCount > 0 ? "已推送 \(report.pushedChangesCount) 项" : (report.skippedPushReason ?? "本地无新变更")
                    )
                    if report.conflictsPreserved > 0 {
                        syncPopoverRow(label: "冲突留存", value: "\(report.conflictsPreserved) 处（已存历史版本）")
                    }
                    if let error = report.errorMessage, !error.isEmpty {
                        Text(error)
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text(viewModel.cloudSyncLastStatus)
                    .font(.ui(.caption))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Design.Space.sm) {
                PPActionButton("立即同步", systemImage: "arrow.triangle.2.circlepath", variant: .primary, size: .compact) {
                    isSyncPopoverOpen = false
                    viewModel.syncCloudNow()
                }
                PPActionButton("打开设置", systemImage: "slider.horizontal.3", variant: .secondary, size: .compact) {
                    isSyncPopoverOpen = false
                    openSyncSettings()
                }
            }
        }
        .padding(Design.Space.xl)
        .frame(width: 340)
        .background(Constants.VisualStyle.surfaceRaised)
    }

    private func syncPopoverRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.Space.sm) {
            Text(label)
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
                .frame(width: 56, alignment: .leading)
            Text(value)
                .font(.ui(.caption, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Constants.VisualStyle.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var contextSwitcher: some View {
        Button {
            isContextDropdownOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "scope")
                    .font(.icon(.small))
                    .foregroundStyle(palette.accent)
                Text("快捷面板")
                    .font(.ui(.caption))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                Text(viewModel.projectName(for: viewModel.currentProjectId))
                    .font(.ui(.caption, weight: .medium))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 140, alignment: .leading)
                Image(systemName: isContextDropdownOpen ? "chevron.up" : "chevron.down")
                    .font(.icon(.micro, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: Constants.Layout.compactControlHeight)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isContextDropdownOpen ? Constants.VisualStyle.surfaceActive : Color.clear)
            )
            .hoverHighlight(cornerRadius: 6, isEnabled: !isContextDropdownOpen)
            .roundedHitTarget(cornerRadius: 6)
        }
        .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 6))
        .fixedSize()
        .help("切换快捷面板分组，当前为「\(viewModel.projectName(for: viewModel.currentProjectId))」")
    }

    private var contextSwitcherDropdown: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if let inbox = viewModel.inboxProject {
                        VStack(alignment: .leading, spacing: 2) {
                            dropdownSectionTitle("速记与待办")
                            contextDropdownRow(for: inbox, iconName: "checklist")
                        }
                    }

                    if !viewModel.categoryProjects.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            dropdownSectionTitle("常用类型")
                            ForEach(viewModel.categoryProjects) { category in
                                contextDropdownRow(for: category, iconName: category.effectiveIconName)
                            }
                        }
                    }

                    if !viewModel.activeProjects.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            dropdownSectionTitle("项目")
                            ForEach(viewModel.activeProjects) { project in
                                contextDropdownRow(for: project, iconName: project.effectiveIconName)
                            }
                        }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)

            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)

            Text("快捷面板打开时默认显示这个分组")
                .font(.ui(.micro))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
                .padding(.horizontal, Design.Space.xl)
                .padding(.vertical, Design.Space.md)
        }
        .frame(width: 256)
        .themedShadow(.popover, cornerRadius: Design.cardCornerRadius)
    }

    private func dropdownSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.ui(.micro, weight: .semibold))
            .foregroundStyle(Constants.VisualStyle.textTertiary)
            .padding(.horizontal, Design.Space.md)
            .padding(.top, Design.Space.xs)
            .accessibilityAddTraits(.isHeader)
    }

    private func contextDropdownRow(for project: Project, iconName: String) -> some View {
        ContextDropdownRow(
            name: project.name,
            iconName: iconName,
            entryCount: viewModel.entryCount(forProjectId: project.id),
            isActive: project.id == viewModel.currentProjectId
        ) {
            viewModel.setCurrentProject(project.id)
            closeContextDropdownImmediately()
        }
    }

    private func closeContextDropdownImmediately() {
        isContextDropdownOpen = false
    }

    // MARK: - Binding helpers

    private var projectDraftBinding: Binding<MainWindowViewModel.ProjectDraft>? {
        guard viewModel.projectDraft != nil else { return nil }
        return Binding(
            get: { viewModel.projectDraft ?? MainWindowViewModel.ProjectDraft(existingProject: nil) },
            set: { viewModel.projectDraft = $0 }
        )
    }

    private var entryDraftBinding: Binding<MainWindowViewModel.EntryDraft>? {
        guard viewModel.entryDraft != nil else { return nil }
        return Binding(
            get: { viewModel.entryDraft ?? MainWindowViewModel.EntryDraft(existingEntry: nil, defaultProjectId: viewModel.currentProjectId) },
            set: { viewModel.entryDraft = $0 }
        )
    }

    private var deleteProjectBinding: Binding<MainWindowViewModel.ProjectDeletionState>? {
        guard viewModel.deleteProjectState != nil else { return nil }
        return Binding(
            get: {
                viewModel.deleteProjectState ?? MainWindowViewModel.ProjectDeletionState(
                    project: Project(name: ""),
                    entryCount: 0,
                    targetProjectId: ""
                )
            },
            set: { viewModel.deleteProjectState = $0 }
        )
    }
}

// MARK: - Sheets

private struct ProjectEditorSheet: View {
    @Binding var draft: MainWindowViewModel.ProjectDraft
    let onSave: () -> Bool
    /// 主窗口顶部的提示条被弹窗挡住，失败原因要显示在弹窗自己的底栏里。
    let failureMessage: () -> String?
    private let _errorMessage = SwiftUI.State<String?>(initialValue: nil)
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isNameFocused: Bool

    init(
        draft: Binding<MainWindowViewModel.ProjectDraft>,
        onSave: @escaping () -> Bool,
        failureMessage: @escaping () -> String?
    ) {
        _draft = draft
        self.onSave = onSave
        self.failureMessage = failureMessage
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: draft.existingProject == nil ? "新建分组" : "编辑分组")

            VStack(alignment: .leading, spacing: Design.Space.lg) {
                if draft.existingProject?.isSystemProtected != true {
                    SheetField(label: "分组类型") {
                        Picker("", selection: $draft.groupKind) {
                            Text("常用类型").tag(Project.GroupKind.category)
                            Text("项目").tag(Project.GroupKind.project)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }

                SheetField(label: "名称") {
                    TextField(
                        "名称",
                        text: $draft.name,
                        prompt: Text(draft.groupKind == .category ? "如：开发、写作" : "如：PromptPanel 2.0")
                    )
                        .focused($isNameFocused)
                        .sheetInput(isFocused: isNameFocused)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, Design.Space.xl)

            SheetActionFooter(
                primaryTitle: "保存",
                canSubmit: isProjectDraftValid,
                message: _errorMessage.wrappedValue,
                onCancel: { dismiss() },
                onPrimary: saveAndDismiss
            )
        }
        .frame(width: 420)
        .background(Constants.VisualStyle.surfaceRaised)
        .onAppear { isNameFocused = true }
    }

    private var isProjectDraftValid: Bool {
        draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private func saveAndDismiss() {
        guard isProjectDraftValid else { return }
        if onSave() {
            dismiss()
        } else {
            _errorMessage.wrappedValue = failureMessage()
        }
    }
}

private struct EntryEditorSheet: View {
    @Environment(\.appPalette) private var palette
    @Binding var draft: MainWindowViewModel.EntryDraft
    let projects: [Project]
    let onSave: () -> Bool
    /// 主窗口顶部的提示条被弹窗挡住，失败原因要显示在弹窗自己的底栏里。
    let failureMessage: () -> String?
    private let _errorMessage = SwiftUI.State<String?>(initialValue: nil)
    private let _isConfirmingDiscard = SwiftUI.State(initialValue: false)
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: FocusedField?

    private enum FocusedField: Hashable {
        case title
        case tags
        case content
    }

    init(
        draft: Binding<MainWindowViewModel.EntryDraft>,
        projects: [Project],
        onSave: @escaping () -> Bool,
        failureMessage: @escaping () -> String?
    ) {
        _draft = draft
        self.projects = projects
        self.onSave = onSave
        self.failureMessage = failureMessage
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: draft.existingEntry == nil ? "新建词条" : "编辑词条")

            VStack(alignment: .leading, spacing: Design.Space.lg) {
                SheetField(label: "标题") {
                    TextField("标题", text: $draft.title, prompt: Text("输入标题（留空自动取首行）"))
                        .focused($focusedField, equals: .title)
                        .sheetInput(isFocused: focusedField == .title)
                }

                HStack(alignment: .bottom, spacing: Design.Space.lg) {
                    SheetField(label: "所属分组") {
                        Picker("", selection: $draft.projectId) {
                            ForEach(projects) { project in
                                Text(project.name).tag(project.id)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    SheetField(label: "类型") {
                        Picker("", selection: $draft.type) {
                            ForEach(Constants.EntryType.allCases, id: \.rawValue) { type in
                                Text(type.displayName).tag(type.rawValue)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 132, alignment: .leading)
                        .fixedSize()
                    }

                    Toggle(isOn: $draft.isPinned) {
                        Text("置顶")
                            .font(.ui(.body, weight: .medium))
                    }
                    .toggleStyle(.checkbox)
                    .frame(height: 22, alignment: .center)
                }

                SheetField(label: "标签") {
                    TextField("标签", text: $draft.tagsText, prompt: Text("用逗号分隔，每个标签不超过 10 字"))
                        .focused($focusedField, equals: .tags)
                        .sheetInput(isFocused: focusedField == .tags)
                }

                contentEditor
            }
            .padding(.horizontal, 18)
            .padding(.vertical, Design.Space.xl)

            SheetActionFooter(
                primaryTitle: "保存",
                canSubmit: isEntryDraftValid,
                message: _errorMessage.wrappedValue,
                onCancel: cancelOrConfirmDiscard,
                onPrimary: saveAndDismiss
            )
        }
        .frame(width: 620)
        .background(Constants.VisualStyle.surfaceRaised)
        .interactiveDismissDisabled(draft.hasUnsavedChanges)
        .alert("放弃未保存的内容？", isPresented: _isConfirmingDiscard.projectedValue) {
            Button("放弃", role: .destructive) { dismiss() }
            Button("继续编辑", role: .cancel) {}
        }
        .onAppear {
            focusedField = .content
        }
    }

    private var contentEditor: some View {
        VStack(alignment: .leading, spacing: Design.Space.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Design.Space.sm) {
                SheetFieldLabel(text: "内容")
                Spacer(minLength: 0)
                Text("\(draft.content.count) 字")
                    .font(.ui(.caption))
                    .monospacedDigit()
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft.content)
                    .font(.ui(.title, mono: draft.type == Constants.EntryType.code.rawValue))
                    .lineSpacing(5)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 6)
                    .focused($focusedField, equals: .content)

                if draft.content.isEmpty {
                    Text("在这里输入或粘贴内容")
                        .font(.ui(.title))
                        // 与上面几个输入框的系统占位色一致。
                        .foregroundStyle(Color(nsColor: .placeholderTextColor))
                        // NSTextView adds 5pt default lineFragmentPadding inside TextEditor.
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .allowsHitTesting(false)
                }
            }
            // The tighter chrome around it buys the editor extra rows, which is
            // where the height actually matters.
            .frame(height: 264)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Constants.VisualStyle.inputFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(contentBorderColor, lineWidth: focusedField == .content ? 1 : 0.5)
            )
        }
    }

    private var contentBorderColor: Color {
        focusedField == .content ? palette.accentBorder : Constants.VisualStyle.border
    }

    private var isEntryDraftValid: Bool {
        draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// Esc 和「取消」都会走到这里；写了内容就先确认，避免误按一下丢掉整篇。
    private func cancelOrConfirmDiscard() {
        if draft.hasUnsavedChanges {
            _isConfirmingDiscard.wrappedValue = true
        } else {
            dismiss()
        }
    }

    private func saveAndDismiss() {
        guard isEntryDraftValid else { return }
        if onSave() {
            dismiss()
        } else {
            _errorMessage.wrappedValue = failureMessage()
        }
    }
}

private struct ProjectMigrationSheet: View {
    @Binding var state: MainWindowViewModel.ProjectDeletionState
    let targets: [Project]
    let onConfirm: () -> Bool
    /// 主窗口顶部的提示条被弹窗挡住，失败原因要显示在弹窗自己的底栏里。
    let failureMessage: () -> String?
    private let _errorMessage = SwiftUI.State<String?>(initialValue: nil)
    @Environment(\.dismiss) private var dismiss

    init(
        state: Binding<MainWindowViewModel.ProjectDeletionState>,
        targets: [Project],
        onConfirm: @escaping () -> Bool,
        failureMessage: @escaping () -> String?
    ) {
        _state = state
        self.targets = targets
        self.onConfirm = onConfirm
        self.failureMessage = failureMessage
    }

    private var needsMigration: Bool { state.entryCount > 0 }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: needsMigration ? "删除前先迁移词条" : "删除分组")

            VStack(alignment: .leading, spacing: Design.Space.lg) {
                Text(
                    needsMigration
                        ? "“\(state.project.name)” 下还有 \(state.entryCount) 条词条，必须先迁移到其他分组。"
                        : "“\(state.project.name)” 是空分组，删除后不影响任何词条。"
                )
                    .font(.ui(.title))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if needsMigration {
                    SheetField(label: "迁移到") {
                        Picker("", selection: $state.targetProjectId) {
                            ForEach(targets) { project in
                                Text(project.name).tag(project.id)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, Design.Space.xl)

            SheetActionFooter(
                primaryTitle: needsMigration ? "迁移并删除" : "删除",
                primaryRole: .destructive,
                canSubmit: canConfirm,
                message: _errorMessage.wrappedValue,
                onCancel: { dismiss() },
                onPrimary: confirmAndDismiss
            )
        }
        .frame(width: 460)
        .background(Constants.VisualStyle.surfaceRaised)
    }

    private var canConfirm: Bool {
        !needsMigration || !state.targetProjectId.isEmpty
    }

    private func confirmAndDismiss() {
        guard canConfirm else { return }
        if onConfirm() {
            dismiss()
        } else {
            _errorMessage.wrappedValue = failureMessage()
        }
    }
}

private struct SheetHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.ui(.heading, weight: .semibold))
            .foregroundStyle(Constants.VisualStyle.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, Design.Space.xl)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SheetField<Content: View>: View {
    let label: String
    let footer: String?
    let content: () -> Content

    init(label: String, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.footer = footer
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xs) {
            SheetFieldLabel(text: label)
            content()
            if let footer {
                Text(footer)
                    .font(.ui(.caption))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct SheetFieldLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.ui(.caption, weight: .medium))
            .foregroundStyle(Constants.VisualStyle.textSecondary)
    }
}

private struct SheetActionFooter: View {
    let primaryTitle: String
    var primaryRole: ButtonRole?
    let canSubmit: Bool
    var message: String?
    let onCancel: () -> Void
    let onPrimary: () -> Void

    var body: some View {
        HStack(spacing: Design.Space.md) {
            if let message {
                Text(message)
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.danger)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            Button(action: onCancel) {
                Text("取消")
                    .frame(minWidth: 56)
            }
            .keyboardShortcut(.cancelAction)

            Button(role: primaryRole, action: onPrimary) {
                Text(primaryTitle)
                    .frame(minWidth: 56)
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(!canSubmit)
        }
        .controlSize(.regular)
        .padding(.horizontal, 18)
        .padding(.vertical, Design.Space.lg)
        .background(Constants.VisualStyle.surfaceRaised)
        .overlay(
            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline),
            alignment: .top
        )
    }
}

private struct ContextDropdownRow: View {
    @Environment(\.appPalette) private var palette
    let name: String
    let iconName: String
    let entryCount: Int
    let isActive: Bool
    let action: () -> Void

    private var _isHovered = SwiftUI.State(initialValue: false)

    init(
        name: String,
        iconName: String,
        entryCount: Int,
        isActive: Bool,
        action: @escaping () -> Void
    ) {
        self.name = name
        self.iconName = iconName
        self.entryCount = entryCount
        self.isActive = isActive
        self.action = action
    }

    private var isHovered: Bool {
        get { _isHovered.wrappedValue }
        nonmutating set { _isHovered.wrappedValue = newValue }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: iconName)
                    .font(.icon(.small, weight: .medium))
                    .foregroundStyle(isActive ? palette.accent : Constants.VisualStyle.textSecondary)
                    .frame(width: 15)

                Text(name)
                    .font(.ui(.body, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("\(entryCount)")
                    .font(.ui(.micro))
                    .monospacedDigit()
                    .foregroundStyle(isActive ? palette.accent : Constants.VisualStyle.textTertiary)

                if isActive {
                    Image(systemName: "checkmark")
                        .font(.icon(.micro, weight: .bold))
                        .foregroundStyle(palette.accent)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isActive
                            ? palette.accentDim
                            : (isHovered ? Constants.VisualStyle.surfaceHover : Color.clear)
                    )
            )
            .roundedHitTarget(cornerRadius: 6)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
    }
}
