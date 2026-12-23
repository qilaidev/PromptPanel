import AppKit
import Foundation
import SwiftUI

struct QuickPanelView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: QuickPanelViewModel
    private let _isCompactHeader = SwiftUI.State(initialValue: false)

    init(viewModel: QuickPanelViewModel) {
        self.viewModel = viewModel
    }

    /// 窄于这个宽度时头部收起次要文字。内容的最小宽度会反过来撑开面板，
    /// 所以头部必须在最窄的 440pt 下也放得下，不能边打字边把窗口撑宽。
    private static let compactHeaderWidth: CGFloat = 548

    private var isCompactHeader: Bool { _isCompactHeader.wrappedValue }

    private var isContentInteractionBlocked: Bool {
        viewModel.isScopeDropdownOpen || viewModel.isPreviewPresented
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .overlay(dividerBottom, alignment: .bottom)

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    if viewModel.quickCaptureDraft == nil {
                        kindFilterStrip
                            .overlay(dividerBottom, alignment: .bottom)
                            .allowsHitTesting(!isContentInteractionBlocked)
                    }

                    if let statusMessage = viewModel.statusMessage {
                        statusBanner(statusMessage, tone: viewModel.statusTone)
                            .overlay(dividerBottom, alignment: .bottom)
                    }

                    ZStack {
                        if let draft = viewModel.quickCaptureDraft {
                            quickCapturePreviewBody(draft)
                        } else {
                            resultsList
                                .allowsHitTesting(!isContentInteractionBlocked)
                        }

                        if viewModel.isPreviewPresented,
                           viewModel.quickCaptureDraft == nil,
                           let previewEntry = viewModel.selectedEntry {
                            entryPreviewOverlay(previewEntry)
                                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if appState.panelShowFooter {
                        footerHints
                            .overlay(dividerTop, alignment: .top)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if viewModel.isScopeDropdownOpen {
                    Color.black.opacity(0.001)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            closeScopeDropdownImmediately()
                        }
                        .zIndex(15)

                    scopeDropdownCard
                        .padding(.leading, Design.Space.lg)
                        .padding(.top, Design.Space.xs)
                        .zIndex(20)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .topLeading)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width < Self.compactHeaderWidth
        } action: { isCompact in
            _isCompactHeader.wrappedValue = isCompact
        }
        .background(panelSurface)
        .preferredColorScheme(appState.appTheme.preferredColorScheme)
        .animation(.easeOut(duration: 0.14), value: viewModel.isScopeDropdownOpen)
        .animation(.easeOut(duration: 0.14), value: viewModel.isPreviewPresented)
    }

    private var dividerBottom: some View {
        Rectangle()
            .fill(Constants.VisualStyle.divider)
            .frame(height: Constants.Layout.hairline)
    }

    private var dividerTop: some View {
        Rectangle()
            .fill(Constants.VisualStyle.divider)
            .frame(height: Constants.Layout.hairline)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: Design.Space.md) {
            projectScopePill

            if let draft = viewModel.quickCaptureDraft {
                quickCaptureModeBadge(draft)
            } else if !isCompactHeader {
                Image(systemName: "magnifyingglass")
                    .font(.icon(.base))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                    .accessibilityHidden(true)
            }

            KeyAwareSearchField(
                text: Binding(
                    get: { viewModel.query },
                    set: { viewModel.query = $0 }
                ),
                placeholder: searchPlaceholder,
                focusToken: viewModel.focusToken,
                onMoveSelection: viewModel.moveSelection,
                onSubmit: { viewModel.executeSelection(triggerSource: .keyboardSubmit) },
                onQuickCreateNote: { viewModel.quickCreateEntryFromPanel(type: .note) },
                onQuickCreateTodo: { viewModel.quickCreateEntryFromPanel(type: .todo) },
                onCycleScope: viewModel.cycleScope,
                onEscape: viewModel.handleEscape,
                onFocusResolved: viewModel.handleSearchFieldFocus
            )
            .frame(minWidth: isCompactHeader ? 88 : 132, maxWidth: .infinity)

            HStack(spacing: Design.Space.xxs) {
                headerQuickCaptureControls
                pinButton
                settingsButton
                closeButton
            }
        }
        .padding(.leading, Design.Space.lg)
        .padding(.trailing, Design.Space.sm)
        .frame(height: 46)
        .background(
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    if viewModel.isScopeDropdownOpen {
                        closeScopeDropdownImmediately()
                    }
                }
        )
    }

    /// 头部右侧统一用无边框按钮：强调色和边框都留给结果列表里的选中行。
    @ViewBuilder
    private var headerQuickCaptureControls: some View {
        if viewModel.query.isEmpty {
            if isCompactHeader {
                QuietIconButton(systemImage: "square.and.pencil", help: "写便签：打字回车即存（也可输入 ; 开头）") {
                    viewModel.startQuickCapture(type: .note)
                }
            } else {
                PPActionButton("写便签", systemImage: "square.and.pencil", variant: .ghost) {
                    viewModel.startQuickCapture(type: .note)
                }
                .fixedSize()
                .help("进入便签输入模式，打字回车即存（也可输入 ; 开头）")
            }

            if viewModel.hasClipboardText {
                QuietIconButton(systemImage: "doc.on.clipboard", help: "把剪贴板内容存为便签") {
                    viewModel.quickCreateNoteFromClipboard()
                }
            }
        } else {
            // 窄面板里先让出位置给输入内容，⇧Enter / ⌥Enter 仍然可用。
            if viewModel.quickCaptureDraft == nil, !isCompactHeader {
                PPActionButton("便签", variant: .ghost) {
                    viewModel.quickCreateEntryFromPanel(type: .note)
                }
                .fixedSize()
                .help("把当前输入存为便签（⇧Enter）")

                PPActionButton("待办", variant: .ghost) {
                    viewModel.quickCreateEntryFromPanel(type: .todo)
                }
                .fixedSize()
                .help("把当前输入存为待办（⌥Enter）")
            }

            QuietIconButton(systemImage: "xmark.circle.fill", help: "清除输入") {
                viewModel.query = ""
            }
        }
    }

    private func quickCaptureModeBadge(_ draft: QuickPanelViewModel.QuickCaptureDraft) -> some View {
        let isTodo = draft.type == .todo
        return HStack(spacing: 4) {
            Image(systemName: isTodo ? "checklist" : "note.text")
                .font(.icon(.small, weight: .semibold))
            Text(isCompactHeader ? (isTodo ? "待办" : "便签") : draft.modeBadgeText)
                .font(.ui(.caption, weight: .semibold))
        }
            .foregroundStyle(isTodo ? Constants.VisualStyle.warn : Constants.VisualStyle.accent)
            .padding(.horizontal, 8)
            .frame(height: Constants.Layout.compactControlHeight)
            .background(
                RoundedRectangle(cornerRadius: Design.rowCornerRadius, style: .continuous)
                    .fill(isTodo ? Constants.VisualStyle.warnDim : Constants.VisualStyle.accentDim)
            )
            .fixedSize()
    }

    private var searchPlaceholder: String {
        // 当前分组已经写在左侧按钮上，占位文字不再重复。
        isCompactHeader ? "搜索" : "搜索标题、内容或 #标签"
    }

    private var currentProject: Project? {
        viewModel.projects.first(where: { $0.id == viewModel.currentProjectId })
    }

    private var currentScopeDisplayName: String {
        if viewModel.isAllProjectsScope {
            return QuickPanelViewModel.allProjectsScopeName
        }
        return currentProject?.name ?? "当前项目"
    }

    private var currentScopeIconName: String {
        if viewModel.isAllProjectsScope {
            return "square.stack.3d.up.fill"
        }
        return currentProject?.effectiveIconName ?? "folder.fill"
    }

    // MARK: - Scope Switcher (Click-to-Open + Click-to-Select + Tab-to-Cycle)

    private var projectScopePill: some View {
        Button {
            toggleScopeDropdownImmediately()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: currentScopeIconName)
                    .font(.icon(.small))
                    .foregroundStyle(Constants.VisualStyle.accent)
                Text(currentScopeDisplayName)
                    .font(.ui(.body, weight: .medium))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: isCompactHeader ? 84 : 104, alignment: .leading)
                Image(systemName: viewModel.isScopeDropdownOpen ? "chevron.up" : "chevron.down")
                    .font(.icon(.micro, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: Constants.Layout.compactControlHeight)
            .background(
                RoundedRectangle(cornerRadius: Design.rowCornerRadius, style: .continuous)
                    .fill(
                        viewModel.isScopeDropdownOpen
                            ? Constants.VisualStyle.surfaceActive
                            : Constants.VisualStyle.tintMedium
                    )
            )
            .hoverHighlight(cornerRadius: Design.rowCornerRadius, isEnabled: !viewModel.isScopeDropdownOpen)
            .roundedHitTarget(cornerRadius: Design.rowCornerRadius)
        }
        .buttonStyle(PPInteractiveButtonStyle(cornerRadius: Design.rowCornerRadius))
        .fixedSize()
        .help("点击切换分组 · Tab 键快速轮换")
        .accessibilityLabel(Text("当前分组：\(currentScopeDisplayName)"))
    }

    private var scopeDropdownCard: some View {
        let inboxProjects = viewModel.projects.filter { $0.groupKind == .inbox }
        let categoryProjects = viewModel.projects.filter { $0.groupKind == .category }
        let activeProjects = viewModel.projects.filter { $0.groupKind == .project }

        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    scopeDropdownItem(
                        id: QuickPanelViewModel.allProjectsScopeId,
                        name: QuickPanelViewModel.allProjectsScopeName,
                        iconName: "square.stack.3d.up.fill"
                    )

                    if !inboxProjects.isEmpty {
                        scopeDropdownSectionHeader("速记与待办")
                        ForEach(inboxProjects) { project in
                            scopeDropdownItem(
                                id: project.id,
                                name: project.name,
                                iconName: project.effectiveIconName
                            )
                        }
                    }

                    if !categoryProjects.isEmpty {
                        scopeDropdownSectionHeader("常用类型")
                        ForEach(categoryProjects) { project in
                            scopeDropdownItem(
                                id: project.id,
                                name: project.name,
                                iconName: project.effectiveIconName
                            )
                        }
                    }

                    if !activeProjects.isEmpty {
                        scopeDropdownSectionHeader("项目")
                        ForEach(activeProjects) { project in
                            scopeDropdownItem(
                                id: project.id,
                                name: project.name,
                                iconName: project.effectiveIconName
                            )
                        }
                    }
                }
                .padding(Design.Space.sm)
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: 332)
            .fixedSize(horizontal: false, vertical: true)

            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)

            hint(keys: "Tab", label: "依次切换分组")
                .padding(.horizontal, Design.Space.lg)
                .padding(.vertical, Design.Space.md)
        }
        .frame(width: 240)
        .themedShadow(.popover, cornerRadius: Design.cardCornerRadius)
    }

    private func scopeDropdownSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.ui(.micro, weight: .semibold))
            .foregroundStyle(Constants.VisualStyle.textTertiary)
            .padding(.horizontal, Design.Space.md)
            .padding(.top, Design.Space.md)
            .padding(.bottom, Design.Space.xxs)
            .accessibilityAddTraits(.isHeader)
    }

    private func scopeDropdownItem(id: String, name: String, iconName: String) -> some View {
        ScopeDropdownItemRow(
            name: name,
            iconName: iconName,
            isActive: viewModel.currentProjectId == id
        ) {
            viewModel.activateScope(id)
            closeScopeDropdownImmediately()
        }
    }

    private func toggleScopeDropdownImmediately() {
        viewModel.isScopeDropdownOpen.toggle()
    }

    private func closeScopeDropdownImmediately() {
        viewModel.isScopeDropdownOpen = false
    }

    // MARK: - Kind Filter Bar

    private var kindFilterStrip: some View {
        HStack(spacing: Design.Space.xs) {
            ForEach(QuickPanelViewModel.KindFilter.barItems) { filter in
                KindFilterChipButton(
                    filter: filter,
                    isActive: viewModel.activeKindFilter == filter,
                    isHoverEnabled: !isContentInteractionBlocked,
                    count: viewModel.countForFilter(filter)
                ) {
                    guard !isContentInteractionBlocked else { return }
                    viewModel.activeKindFilter = filter
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Design.Space.lg)
        .padding(.vertical, Design.Space.sm)
    }

    // MARK: - Window Controls

    private var pinButton: some View {
        QuietIconButton(
            systemImage: appState.isPanelPinned ? "pin.fill" : "pin",
            tint: appState.isPanelPinned ? Constants.VisualStyle.warn : nil,
            help: appState.isPanelPinned ? "取消固定（⌘P）" : "固定面板（⌘P）"
        ) {
            viewModel.togglePanelPinned()
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(appState.isPanelPinned ? Constants.VisualStyle.warnDim : Color.clear)
        )
    }

    /// The panel hides its titlebar buttons, and click-outside does not dismiss
    /// a pinned panel — without this there is no pointer-only way to close it.
    private var closeButton: some View {
        QuietIconButton(systemImage: "xmark", help: "关闭面板（Esc）") {
            viewModel.closePanel()
        }
    }

    private var settingsButton: some View {
        QuietIconButton(systemImage: "gearshape", help: "打开词库与设置") {
            viewModel.openSettings()
        }
    }

    // MARK: - Quick Capture Live Preview Card

    private func quickCapturePreviewBody(_ draft: QuickPanelViewModel.QuickCaptureDraft) -> some View {
        let isTodo = draft.type == .todo
        let accentColor = isTodo ? Constants.VisualStyle.warn : Constants.VisualStyle.accent

        return ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.md) {
                HStack(spacing: Design.Space.sm) {
                    Image(systemName: isTodo ? "checklist" : "note.text")
                        .font(.icon(.base, weight: .semibold))
                        .foregroundStyle(accentColor)

                    Text(isTodo ? "待办速记预览" : "便签速记预览")
                        .font(.ui(.body, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.text)

                    Text("存入「速记与待办」")
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    PPActionButton(
                        isTodo ? "切换为便签" : "切换为待办",
                        systemImage: "arrow.left.arrow.right",
                        variant: .ghost
                    ) {
                        viewModel.startQuickCapture(type: isTodo ? .note : .todo)
                    }
                    .fixedSize()
                    .help(isTodo ? "切换为便签输入模式" : "切换为待办输入模式")

                    PPActionButton("保存", shortcut: "↩", variant: .primary) {
                        viewModel.executeSelection(force: true, triggerSource: .pointerClick)
                    }
                    .fixedSize()
                    .disabled(!draft.hasContent)
                    .help(isTodo ? "保存待办（Enter）" : "保存便签（Enter）")
                }

                Rectangle()
                    .fill(Constants.VisualStyle.divider)
                    .frame(height: Constants.Layout.hairline)

                if draft.hasContent {
                    VStack(alignment: .leading, spacing: Design.Space.xs) {
                        Text(draft.title)
                            .font(.ui(.heading, weight: .semibold))
                            .foregroundStyle(Constants.VisualStyle.text)
                            .lineLimit(2)

                        Text(draft.cleanedContent)
                            .font(.ui(.title))
                            .lineSpacing(4)
                            .foregroundStyle(Constants.VisualStyle.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text(isTodo
                         ? "在上方输入待办内容，按 Enter 保存"
                         : "在上方输入便签内容，按 Enter 保存")
                        .font(.ui(.body))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .padding(.vertical, Design.Space.sm)
                }

                HStack(spacing: Design.Space.xs) {
                    if draft.tags.isEmpty {
                        Text("输入 #标签 会自动归类")
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                    } else {
                        ForEach(draft.tags, id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.ui(.caption, weight: .medium))
                                .foregroundStyle(Constants.VisualStyle.accent)
                        }
                    }

                    Spacer(minLength: 0)

                    if draft.hasContent {
                        PPActionButton(
                            isTodo ? "改存为便签" : "改存为待办",
                            shortcut: isTodo ? "⇧↩" : "⌥↩",
                            variant: .ghost
                        ) {
                            viewModel.quickCreateEntryFromPanel(type: isTodo ? .note : .todo)
                        }
                        .fixedSize()
                    }
                }
            }
            .padding(Design.Space.xl)
            .background(
                RoundedRectangle(cornerRadius: Design.cardCornerRadius, style: .continuous)
                    .fill(Constants.VisualStyle.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Design.cardCornerRadius, style: .continuous)
                    .strokeBorder(Constants.VisualStyle.borderStrong, lineWidth: Constants.Layout.hairline)
            )
            .padding(Design.Space.lg)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Results

    /// Rows adapt to the panel width, but the width is a property of the *list*,
    /// not of each row. One `GeometryReader` here replaces one per visible row:
    /// nesting a GeometryReader inside a LazyVStack cell forces a second layout
    /// pass for every row on every scroll and every keystroke.
    private var resultsList: some View {
        let hoverEnabled = !isContentInteractionBlocked
        return GeometryReader { listGeometry in
            let rowWidth = max(listGeometry.size.width - Design.Space.md * 2, 0)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        if viewModel.entries.isEmpty, viewModel.isLoadingEntries {
                            loadingState
                        } else if viewModel.entries.isEmpty {
                            emptyState
                        } else {
                            if viewModel.isShowingGlobalFallback {
                                globalFallbackHeader
                            }
                            let selectedEntryId = viewModel.selectedEntry?.id
                            ForEach(viewModel.entries) { entry in
                                let index = viewModel.displayIndex(forEntryId: entry.id) ?? 0
                                PanelRow(
                                    entry: entry,
                                    index: index,
                                    isSelected: entry.id == selectedEntryId,
                                    isHoverEnabled: hoverEnabled,
                                    showNumber: showsShortcutNumbers,
                                    scopeBadgeText: scopeBadgeText(for: entry),
                                    isCompact: appState.panelCompactRows,
                                    availableWidth: rowWidth,
                                    onTap: {
                                        guard !isContentInteractionBlocked else { return }
                                        viewModel.executeEntry(at: index, triggerSource: .pointerClick)
                                    },
                                    onCopy: {
                                        guard !isContentInteractionBlocked else { return }
                                        viewModel.copyEntry(at: index)
                                    },
                                    onPreview: {
                                        guard !isContentInteractionBlocked else { return }
                                        viewModel.openPreview(at: index)
                                    },
                                    onToggleComplete: {
                                        guard !isContentInteractionBlocked else { return }
                                        viewModel.toggleEntryCompleted(entry)
                                    },
                                    onTogglePin: {
                                        guard !isContentInteractionBlocked else { return }
                                        viewModel.toggleEntryPinned(entry)
                                    }
                                )
                                .id(entry.id)
                            }
                        }
                    }
                    .padding(.horizontal, Design.Space.md)
                    .padding(.vertical, Design.Space.sm)
                }
                .scrollIndicators(.hidden)
                .onChange(of: viewModel.scrollSelectionRevision) { _, _ in
                    guard let selectedEntry = viewModel.selectedEntry else { return }
                    if viewModel.selectedIndex == 0 {
                        proxy.scrollTo(selectedEntry.id, anchor: .top)
                    } else {
                        proxy.scrollTo(selectedEntry.id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Inline Full-Text Preview Overlay (⌘Y)

    private func entryPreviewOverlay(_ entry: Entry) -> some View {
        let resolvedType = Constants.EntryType.resolve(entry.type)
        let projectLabel = viewModel.projectName(for: entry.projectId) ?? "通用"
        let supportsCompletion = resolvedType == .todo || resolvedType == .note || entry.isCompleted

        return ZStack {
            Color.black.opacity(0.28)
                .contentShape(Rectangle())
                .onTapGesture {
                    viewModel.dismissPreview()
                }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Design.Space.sm) {
                    HStack(spacing: 4) {
                        Image(systemName: resolvedType.symbolName)
                            .font(.icon(.small))
                        Text(resolvedType.displayName)
                            .font(.ui(.caption, weight: .semibold))
                    }
                    .foregroundStyle(resolvedType.accentColor)

                    Text(projectLabel)
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if entry.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.icon(.micro, weight: .semibold))
                            .foregroundStyle(Constants.VisualStyle.warn)
                    }

                    Spacer(minLength: 0)

                    Button {
                        viewModel.dismissPreview()
                    } label: {
                        HStack(spacing: 4) {
                            Text("关闭预览")
                                .font(.ui(.caption, weight: .medium))
                            KbdLabel(text: "Esc")
                        }
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                        .padding(.horizontal, 6)
                        .frame(height: Constants.Layout.compactControlHeight)
                        .hoverHighlight(cornerRadius: 6)
                        .roundedHitTarget(cornerRadius: 6)
                    }
                    .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 6))
                }
                .padding(.horizontal, Design.Space.xl)
                .padding(.vertical, Design.Space.md)
                .overlay(dividerBottom, alignment: .bottom)

                ScrollView {
                    VStack(alignment: .leading, spacing: Design.Space.md) {
                        Text(entry.title)
                            .font(.ui(.heading, weight: .semibold))
                            .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.textTertiary : Constants.VisualStyle.text)
                            .strikethrough(entry.isCompleted, color: Constants.VisualStyle.textTertiary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if !entry.tags.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: Design.Space.md) {
                                    ForEach(entry.tags, id: \.self) { tag in
                                        Text("#\(tag)")
                                            .font(.ui(.caption, weight: .medium))
                                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                                            .fixedSize()
                                    }
                                }
                            }
                        }

                        Text(entry.content)
                            .font(.ui(.title, mono: resolvedType == .code))
                            .foregroundStyle(Constants.VisualStyle.text)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(Design.Space.xl)
                }

                HStack(spacing: Design.Space.sm) {
                    if supportsCompletion {
                        GhostActionButton(
                            title: entry.isCompleted ? "标记未完成" : "标记已完成",
                            systemImage: entry.isCompleted ? "checkmark.circle.fill" : "circle"
                        ) {
                            viewModel.toggleEntryCompleted(entry)
                        }
                    }

                    Spacer(minLength: 0)

                    GhostActionButton(
                        title: "复制",
                        systemImage: "doc.on.doc",
                        shortcut: "⌘C"
                    ) {
                        viewModel.copySelectionOnly()
                    }

                    PrimaryActionButton(
                        title: "执行",
                        shortcut: "↩"
                    ) {
                        viewModel.executeSelection(force: true, triggerSource: .pointerClick)
                    }
                }
                .padding(.horizontal, Design.Space.xl)
                .padding(.vertical, Design.Space.md)
                .overlay(dividerTop, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .themedShadow(.modal, cornerRadius: Design.cardCornerRadius)
            .padding(Design.Space.md)
        }
    }

    /// ⌘1-9 only address the browse list; once a query narrows it the numbers
    /// would point at a different entry on every keystroke.
    private var showsShortcutNumbers: Bool {
        viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var loadingState: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("正在载入…")
                .font(.ui(.body))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .padding(.vertical, Design.Space.md)
    }

    private var globalFallbackHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.icon(.micro, weight: .semibold))
                .foregroundStyle(Constants.VisualStyle.accent)
            Text("当前分组没有匹配，以下是全部分组的结果")
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Design.Space.md)
        .frame(height: Constants.Layout.compactRowHeight)
    }

    private var hasQuery: Bool {
        !viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var emptyState: some View {
        VStack(spacing: Design.Space.xl) {
            Image(systemName: hasQuery ? "magnifyingglass" : "tray")
                .font(.icon(.hero, weight: .light))
                .foregroundStyle(Constants.VisualStyle.textQuaternary)
                .accessibilityHidden(true)

            VStack(spacing: Design.Space.xs) {
                Text(emptyStateTitle)
                    .font(.ui(.title, weight: .medium))
                    .foregroundStyle(Constants.VisualStyle.text)
                Text(emptyStateHint)
                    .font(.ui(.caption))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }
            .multilineTextAlignment(.center)

            HStack(spacing: Design.Space.sm) {
                if hasQuery {
                    PPActionButton("存为便签", shortcut: "⇧↩", variant: .soft) {
                        viewModel.quickCreateEntryFromPanel(type: .note)
                    }
                    PPActionButton("存为待办", shortcut: "⌥↩") {
                        viewModel.quickCreateEntryFromPanel(type: .todo)
                    }
                    PPActionButton("新建词条", shortcut: "⌘N") {
                        viewModel.quickCreateEntryFromPanel(type: viewModel.defaultQuickCreateType)
                    }
                } else {
                    if viewModel.activeKindFilter != .all {
                        PPActionButton("查看全部类型", variant: .soft) {
                            viewModel.activeKindFilter = .all
                        }
                    }
                    PPActionButton(
                        "写便签",
                        systemImage: "square.and.pencil",
                        variant: viewModel.activeKindFilter == .all ? .soft : .secondary
                    ) {
                        viewModel.startQuickCapture(type: .note)
                    }
                    if viewModel.hasClipboardText {
                        PPActionButton("剪贴板存便签", systemImage: "doc.on.clipboard") {
                            viewModel.quickCreateNoteFromClipboard()
                        }
                    }
                    PPActionButton("打开内容库", systemImage: "books.vertical") {
                        viewModel.openSettings()
                    }
                }
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private var emptyStateTitle: String {
        if hasQuery {
            return "没有找到匹配的词条"
        }
        if viewModel.activeKindFilter != .all {
            return "还没有「\(viewModel.activeKindFilter.displayName)」类型的词条"
        }
        return "这个分组还没有词条"
    }

    private var emptyStateHint: String {
        if hasQuery {
            return "已搜索全部分组，可以把输入的内容直接存下来"
        }
        if viewModel.activeKindFilter != .all {
            return "换个类型看看，或者先记一条"
        }
        return "先记一条便签，或到内容库里整理"
    }

    private func scopeBadgeText(for entry: Entry) -> String? {
        guard entry.projectId != viewModel.currentProjectId else {
            return nil
        }
        if entry.projectId == appState.defaultProjectId {
            return "通用"
        }
        return viewModel.projectName(for: entry.projectId)
    }

    // MARK: - Status banner

    private func statusBanner(_ message: String, tone: QuickPanelViewModel.StatusTone) -> some View {
        HStack(spacing: 8) {
            Image(systemName: statusIcon(for: tone))
                .font(.icon(.small))
                .foregroundStyle(statusAccent(for: tone))
            Text(message)
                .font(.ui(.body))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if tone == .warning {
                Button("前往授权") {
                    viewModel.openAccessibilitySettings()
                }
                .buttonStyle(.plain)
                .font(.ui(.body, weight: .medium))
                .foregroundStyle(statusAccent(for: tone))
                .padding(.horizontal, 6)
                .frame(height: 22)
                .roundedHitTarget(cornerRadius: 5)
            }
        }
        .padding(.horizontal, Design.Space.xl)
        .padding(.vertical, Design.Space.sm)
        .background(
            Rectangle()
                .fill(statusBackground(for: tone))
        )
        .overlay(
            Rectangle()
                .fill(statusBorder(for: tone))
                .frame(height: Constants.Layout.hairline),
            alignment: .bottom
        )
    }

    private func statusIcon(for tone: QuickPanelViewModel.StatusTone) -> String {
        switch tone {
        case .info:
            return "info.circle.fill"
        case .warning:
            return "exclamationmark.triangle.fill"
        case .error:
            return "exclamationmark.octagon.fill"
        }
    }

    private func statusAccent(for tone: QuickPanelViewModel.StatusTone) -> Color {
        switch tone {
        case .info:
            return Constants.VisualStyle.accent
        case .warning:
            return Constants.VisualStyle.warn
        case .error:
            return Constants.VisualStyle.danger
        }
    }

    private func statusBackground(for tone: QuickPanelViewModel.StatusTone) -> Color {
        switch tone {
        case .info:
            return Constants.VisualStyle.accentDim
        case .warning:
            return Constants.VisualStyle.warnDim
        case .error:
            return Constants.VisualStyle.dangerDim
        }
    }

    private func statusBorder(for tone: QuickPanelViewModel.StatusTone) -> Color {
        statusAccent(for: tone).opacity(0.25)
    }

    // MARK: - Footer

    /// 方向键选择是列表的通用操作，不再占位；换成头部移下来的 Tab 切分组。
    private var footerHints: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Design.Space.xl) {
                primaryFooterHints
                hint(keys: "⌘P", label: appState.isPanelPinned ? "取消固定" : "固定")
                Spacer(minLength: 0)
                footerCountLabel
            }

            HStack(spacing: Design.Space.lg) {
                primaryFooterHints
                Spacer(minLength: 0)
                footerCountLabel
            }
        }
        .padding(.horizontal, Design.Space.lg)
        .frame(height: Constants.Layout.footerHeight)
        .background(Constants.VisualStyle.scrim)
    }

    @ViewBuilder
    private var primaryFooterHints: some View {
        hint(keys: "↩", label: "执行")
        hint(keys: showsShortcutNumbers ? "⌘1-9" : "⇧↩", label: showsShortcutNumbers ? "直达" : "记便签")
        hint(keys: "⌘Y", label: "预览")
        hint(keys: "Tab", label: "切分组")
    }

    private var footerCountLabel: some View {
        Text("\(viewModel.entries.count) 条")
            .font(.ui(.caption))
            .monospacedDigit()
            .foregroundStyle(Constants.VisualStyle.textTertiary)
            .fixedSize()
    }

    private func hint(keys: String, label: String) -> some View {
        HStack(spacing: 4) {
            KbdLabel(text: keys)
            Text(label)
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
                .lineLimit(1)
        }
        .fixedSize()
    }

    private var panelSurface: some View {
        Color.clear
            .materialSurface(
                material: .hudWindow,
                blendingMode: .behindWindow,
                state: .active,
                tint: Constants.VisualStyle.panelTint,
                cornerRadius: Design.windowCornerRadius,
                borderColor: Constants.VisualStyle.borderStrong
            )
    }
}

// MARK: - Panel Row

private struct PanelRow: View {
    let entry: Entry
    let index: Int
    let isSelected: Bool
    let isHoverEnabled: Bool
    let showNumber: Bool
    let scopeBadgeText: String?
    let isCompact: Bool
    /// Supplied by the list rather than measured per row; see `resultsList`.
    let availableWidth: CGFloat
    let onTap: () -> Void
    let onCopy: () -> Void
    let onPreview: () -> Void
    let onToggleComplete: () -> Void
    let onTogglePin: () -> Void

    private var _isHovered = SwiftUI.State(initialValue: false)

    init(
        entry: Entry,
        index: Int,
        isSelected: Bool,
        isHoverEnabled: Bool,
        showNumber: Bool,
        scopeBadgeText: String?,
        isCompact: Bool,
        availableWidth: CGFloat,
        onTap: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onPreview: @escaping () -> Void,
        onToggleComplete: @escaping () -> Void,
        onTogglePin: @escaping () -> Void
    ) {
        self.entry = entry
        self.index = index
        self.isSelected = isSelected
        self.isHoverEnabled = isHoverEnabled
        self.showNumber = showNumber
        self.scopeBadgeText = scopeBadgeText
        self.isCompact = isCompact
        self.availableWidth = availableWidth
        self.onTap = onTap
        self.onCopy = onCopy
        self.onPreview = onPreview
        self.onToggleComplete = onToggleComplete
        self.onTogglePin = onTogglePin
    }

    private var isHovered: Bool {
        get { _isHovered.wrappedValue }
        nonmutating set { _isHovered.wrappedValue = newValue }
    }

    private var isInteractiveTodo: Bool {
        entry.type == Constants.EntryType.todo.rawValue || entry.type == Constants.EntryType.note.rawValue
    }

    private var effectiveHovered: Bool {
        isHoverEnabled && isHovered
    }

    private var showsQuickActions: Bool {
        effectiveHovered
    }

    var body: some View {
        let type = Constants.EntryType.resolve(entry.type)
        let level = Constants.EntryLevel.resolve(useCount: entry.useCount)
        let rowHeight = isCompact ? Constants.Layout.compactRowHeight : Constants.Layout.regularRowHeight
        let metrics = RowMetrics(totalWidth: availableWidth)

        // Fixed leading columns — number, then one 16pt glyph slot — so titles line
        // up whether the slot holds a type icon or a todo checkbox. The checkbox
        // used to sit in front of the number and shove the whole row 4pt right.
        HStack(spacing: Design.Space.md) {
            if showNumber {
                // 只有前 9 条能用 ⌘ 数字直达，后面的序号再淡一档。
                Text("\(index + 1)")
                    .font(.ui(.caption, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(
                        isSelected
                            ? Constants.VisualStyle.accent
                            : (index < 9 ? Constants.VisualStyle.textTertiary : Constants.VisualStyle.textQuaternary)
                    )
                    .frame(width: 18, height: rowHeight, alignment: .center)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)
            }

            if isInteractiveTodo {
                Button(action: onToggleComplete) {
                    Image(systemName: entry.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.icon(.base))
                        .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.success : Constants.VisualStyle.textTertiary)
                        .frame(width: 16, height: rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .ppHelp(entry.isCompleted ? "标记为未完成" : "完成并划掉")
            } else {
                Image(systemName: entry.isCompleted ? "checkmark.circle.fill" : type.symbolName)
                    .font(.icon(.base))
                    .foregroundStyle(
                        entry.isCompleted
                            ? Constants.VisualStyle.success
                            : (isSelected ? Constants.VisualStyle.accent : Constants.VisualStyle.textSecondary)
                    )
                    .frame(width: 16, height: rowHeight)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
            }

            Button(action: onTap) {
                HStack(spacing: Design.Space.md) {
                    HStack(alignment: .firstTextBaseline, spacing: Design.Space.lg) {
                        if let titleWidth = metrics.titleWidth {
                            titleLabel
                                .frame(width: titleWidth, alignment: .leading)
                        } else {
                            titleLabel
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if metrics.showsPreview {
                            Text(entry.previewLine)
                                .font(.ui(.caption))
                                .foregroundStyle(Constants.VisualStyle.textTertiary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    // 次数与时间各占固定列宽，上下行才能对齐着扫读。
                    HStack(spacing: Design.Space.sm) {
                        if let scopeBadgeText {
                            Text(scopeBadgeText)
                                .font(.ui(.micro))
                                .foregroundStyle(Constants.VisualStyle.textTertiary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: 96, alignment: .trailing)
                        }
                        Text(entry.useCount > 0 ? "\(entry.useCount)次" : "")
                            .font(.ui(.micro))
                            .monospacedDigit()
                            .foregroundStyle(entry.useCount >= 25 ? level.color : Constants.VisualStyle.textTertiary)
                            .frame(minWidth: 32, alignment: .trailing)
                        if metrics.showsRecency {
                            Text(recencyLabel)
                                .font(.ui(.micro))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? Constants.VisualStyle.textSecondary : Constants.VisualStyle.textTertiary)
                                .frame(minWidth: 30, alignment: .trailing)
                        }
                    }
                    .layoutPriority(2)
                    .fixedSize(horizontal: true, vertical: false)
                    // The action strip overlays this corner; fading the meta out (rather
                    // than removing it) keeps the row layout identical on hover, and
                    // stops a half-covered "18 次" chip peeking out from under it.
                    .opacity(showsQuickActions ? 0 : 1)
                }
                .padding(.trailing, Design.Space.lg)
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
        .padding(.leading, Design.Space.xs)
        .roundedHitTarget(cornerRadius: Design.rowCornerRadius)
        .overlay(alignment: .trailing) {
            if showsQuickActions {
                quickActionStrip
                    .padding(.trailing, Design.Space.sm)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: Design.rowCornerRadius, style: .continuous)
                .fill(
                    isSelected
                        ? Constants.VisualStyle.accentDim
                        : (effectiveHovered ? Constants.VisualStyle.surfaceHover : Color.clear)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: Design.rowCornerRadius, style: .continuous))
        .onHover { hovering in
            guard isHoverEnabled else {
                if isHovered {
                    isHovered = false
                }
                return
            }
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .onChange(of: isHoverEnabled) { _, enabled in
            if !enabled, isHovered {
                isHovered = false
            }
        }
        .contextMenu {
            Button("执行词条 (Enter)") { onTap() }
            Button("仅复制内容 (⌘C)") { onCopy() }
            Button("预览全文 (⌘Y)") { onPreview() }
            Divider()
            Button(entry.isCompleted ? "标记为未完成" : "标记为已完成") { onToggleComplete() }
            Button(entry.isPinned ? "取消置顶" : "置顶词条") { onTogglePin() }
        }
    }

    private var quickActionStrip: some View {
        HStack(spacing: 2) {
            rowQuickActionButton(
                systemImage: "doc.on.doc",
                tint: Constants.VisualStyle.textSecondary,
                help: "仅复制内容 (⌘C)",
                action: onCopy
            )
            rowQuickActionButton(
                systemImage: "eye",
                tint: Constants.VisualStyle.textSecondary,
                help: "预览全文 (⌘Y)",
                action: onPreview
            )
            rowQuickActionButton(
                systemImage: entry.isPinned ? "pin.fill" : "pin",
                tint: entry.isPinned ? Constants.VisualStyle.warn : Constants.VisualStyle.textTertiary,
                help: entry.isPinned ? "取消置顶" : "置顶词条",
                action: onTogglePin
            )
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Constants.VisualStyle.surfaceRaised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Constants.VisualStyle.border, lineWidth: Constants.Layout.hairline)
        )
        .fixedSize()
    }

    private func rowQuickActionButton(
        systemImage: String,
        tint: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.icon(.small))
                .foregroundStyle(tint)
                .frame(width: 24, height: 22)
                .hoverHighlight(cornerRadius: 4)
                .roundedHitTarget(cornerRadius: 4)
        }
        .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 4))
        .ppHelp(help)
    }

    private var titleLabel: some View {
        HStack(spacing: Design.Space.xs) {
            Text(entry.title)
                .font(.ui(.title, weight: .medium))
                .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.textTertiary : Constants.VisualStyle.text)
                .strikethrough(entry.isCompleted, color: Constants.VisualStyle.textTertiary)
                .lineLimit(1)
                .truncationMode(.tail)
            if entry.isPinned {
                Image(systemName: "pin.fill")
                    .font(.icon(.micro, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.warn.opacity(0.85))
            }
        }
    }

    /// How a row spends the width it is given. Kept strictly invariant with respect to
    /// hover and selection state so crossing rows never triggers text re-measurement.
    private struct RowMetrics {
        let titleWidth: CGFloat?
        let showsPreview: Bool
        let showsRecency: Bool

        init(totalWidth: CGFloat) {
            let effectiveWidth = max(totalWidth, 0)
            showsPreview = effectiveWidth >= 460
            showsRecency = effectiveWidth >= 400
            titleWidth = showsPreview ? min(max(effectiveWidth * 0.34, 160), 300) : nil
        }
    }

    private var recencyLabel: String {
        PPRelativeTimeFormatter.compactRecency(from: entry.lastUsedAt)
    }
}

// MARK: - Lightweight Click Controls (Local Hover Feedback Only)

private struct ScopeDropdownItemRow: View {
    let name: String
    let iconName: String
    let isActive: Bool
    let action: () -> Void

    private var _isHovered = SwiftUI.State(initialValue: false)

    init(name: String, iconName: String, isActive: Bool, action: @escaping () -> Void) {
        self.name = name
        self.iconName = iconName
        self.isActive = isActive
        self.action = action
    }

    private var isHovered: Bool {
        get { _isHovered.wrappedValue }
        nonmutating set { _isHovered.wrappedValue = newValue }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Design.Space.sm) {
                Image(systemName: iconName)
                    .font(.icon(.small))
                    .foregroundStyle(isActive ? Constants.VisualStyle.accent : Constants.VisualStyle.textSecondary)
                    .frame(width: 15, alignment: .center)

                Text(name)
                    .font(.ui(.body, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Constants.VisualStyle.accent : Constants.VisualStyle.text)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if isActive {
                    Image(systemName: "checkmark")
                        .font(.icon(.micro, weight: .bold))
                        .foregroundStyle(Constants.VisualStyle.accent)
                }
            }
            .padding(.horizontal, Design.Space.md)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isActive
                            ? Constants.VisualStyle.accentDim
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

private struct KindFilterChipButton: View {
    let filter: QuickPanelViewModel.KindFilter
    let isActive: Bool
    let isHoverEnabled: Bool
    let count: Int
    let action: () -> Void

    private var _isHovered = SwiftUI.State(initialValue: false)

    init(
        filter: QuickPanelViewModel.KindFilter,
        isActive: Bool,
        isHoverEnabled: Bool,
        count: Int,
        action: @escaping () -> Void
    ) {
        self.filter = filter
        self.isActive = isActive
        self.isHoverEnabled = isHoverEnabled
        self.count = count
        self.action = action
    }

    private var isHovered: Bool {
        get { _isHovered.wrappedValue }
        nonmutating set { _isHovered.wrappedValue = newValue }
    }

    private var effectiveHovered: Bool {
        isHoverEnabled && isHovered
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol = filter.symbolName {
                    Image(systemName: symbol)
                        .font(.icon(.micro))
                }
                Text(filter.displayName)
                    .font(.ui(.caption, weight: isActive ? .semibold : .medium))
                if count > 0, filter != .all {
                    Text("\(count)")
                        .font(.ui(.micro, weight: .medium))
                        .monospacedDigit()
                        .opacity(0.72)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .foregroundStyle(
                isActive
                    ? Constants.VisualStyle.accent
                    : (effectiveHovered ? Constants.VisualStyle.text : Constants.VisualStyle.textSecondary)
            )
            .opacity(count == 0 && !isActive ? 0.55 : 1)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isActive
                            ? Constants.VisualStyle.accentDim
                            : (effectiveHovered ? Constants.VisualStyle.surfaceHover : Color.clear)
                    )
            )
            .roundedHitTarget(cornerRadius: 6)
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(filter.displayName)，\(count) 条"))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .onHover { hovering in
            guard isHoverEnabled else {
                if isHovered {
                    isHovered = false
                }
                return
            }
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .onChange(of: isHoverEnabled) { _, enabled in
            if !enabled, isHovered {
                isHovered = false
            }
        }
    }
}
