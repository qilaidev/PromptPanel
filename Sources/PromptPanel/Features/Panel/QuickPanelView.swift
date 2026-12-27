import AppKit
import Foundation
import SwiftUI

struct QuickPanelView: View {
    private var palette: AppPalette { appState.appPalette }
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: QuickPanelViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let _isCompactHeader = SwiftUI.State(initialValue: true)

    init(viewModel: QuickPanelViewModel) {
        self.viewModel = viewModel
    }

    /// 窄于这个宽度时头部收起次要文字。内容的最小宽度会反过来撑开面板，
    /// 所以头部必须在最窄的 440pt 下也放得下，不能边打字边把窗口撑宽。
    private static let compactHeaderWidth: CGFloat = 520
    private var isCompactHeader: Bool { _isCompactHeader.wrappedValue }
    private var filterBarHeight: CGFloat { isCompactHeader ? 32 : 36 }
    private var listInset: CGFloat { isCompactHeader ? 8 : 5 }

    private var isContentInteractionBlocked: Bool {
        viewModel.isScopeDropdownOpen || viewModel.isPreviewPresented
    }

    var body: some View {
        let draft = viewModel.quickCaptureDraft
        VStack(spacing: 0) {
            header(draft: draft)
                .overlay(dividerBottom, alignment: .bottom)

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    if draft == nil {
                        kindFilterStrip
                            .overlay(dividerBottom, alignment: .bottom)
                            .allowsHitTesting(!isContentInteractionBlocked)
                            .accessibilityHidden(isContentInteractionBlocked)
                    }

                    if let statusMessage = viewModel.statusMessage {
                        statusBanner(statusMessage, tone: viewModel.statusTone)
                            .overlay(dividerBottom, alignment: .bottom)
                    }

                    ZStack {
                        if let draft {
                            quickCapturePreviewBody(draft)
                        } else {
                            resultsList
                                .allowsHitTesting(!isContentInteractionBlocked)
                                .accessibilityHidden(isContentInteractionBlocked)
                        }

                        if viewModel.isPreviewPresented,
                           draft == nil,
                           let previewEntry = viewModel.selectedEntry {
                            entryPreviewOverlay(previewEntry)
                                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if appState.panelShowFooter && draft == nil && !viewModel.isPreviewPresented {
                        footerActions
                            .allowsHitTesting(!isContentInteractionBlocked)
                            .accessibilityHidden(isContentInteractionBlocked)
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
                        .padding(.top, filterBarHeight)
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
        .tint(palette.accent)
        .environment(\.appPalette, palette)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: viewModel.isScopeDropdownOpen)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: viewModel.isPreviewPresented)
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

    private func header(draft: QuickPanelViewModel.QuickCaptureDraft?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if let draft {
                quickCaptureModeBadge(draft)
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.icon(.large, weight: .regular))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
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
            .accessibilityLabel(draft != nil ? "输入速记内容" : "搜索词条")
            .frame(minWidth: 88, maxWidth: .infinity)

            HStack(spacing: Design.Space.xs) {
                if !viewModel.query.isEmpty {
                    QuietIconButton(systemImage: "xmark.circle.fill", help: "清除输入") {
                        viewModel.query = ""
                    }
                }
                if draft == nil {
                    captureMenu
                }
                pinButton
                moreMenu
            }
            .fixedSize()
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: isCompactHeader ? 44 : 50)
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

    private var captureMenu: some View {
        Menu {
            captureMenuItem(type: .note)
            captureMenuItem(type: .todo)
            if viewModel.query.isEmpty && viewModel.hasClipboardText {
                Divider()
                Button("剪贴板存便签", systemImage: "doc.on.clipboard") {
                    viewModel.quickCreateNoteFromClipboard()
                }
            }
        } label: {
            HStack(spacing: Design.Space.sm) {
                Image(systemName: "square.and.pencil")
                    .font(.icon(.base))
                Text("速记")
                    .font(.ui(.body, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.icon(.nano, weight: .semibold))
            }
            .foregroundStyle(Constants.VisualStyle.text)
            .padding(.horizontal, Design.Space.md)
            .frame(height: Constants.Layout.regularControlHeight)
            .hoverHighlight()
            .roundedHitTarget(cornerRadius: Design.rowCornerRadius)
        }
        .ppMenu()
        .ppHelp(hasQuery ? "将输入存为便签（⇧↩）或待办（⌥↩）" : "速记便签或待办")
    }

    private func captureMenuItem(type: Constants.EntryType) -> some View {
        let name = type == .note ? "便签" : "待办"
        return Button((hasQuery ? "存为" : "写") + name, systemImage: type.symbolName) {
            if hasQuery {
                viewModel.quickCreateEntryFromPanel(type: type)
            } else {
                viewModel.startQuickCapture(type: type)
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
        .foregroundStyle(palette.accent)
        .padding(.horizontal, Design.Space.md)
        .frame(height: Constants.Layout.compactControlHeight)
        .background(
            RoundedRectangle(cornerRadius: Design.rowCornerRadius, style: .continuous)
                .fill(palette.accentDim)
        )
        .fixedSize()
    }

    private var searchPlaceholder: String {
        "搜索标题、正文或 #标签"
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

    private var projectScopeButton: some View {
        Button {
            toggleScopeDropdownImmediately()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: currentScopeIconName)
                    .font(.icon(.small))
                    .foregroundStyle(palette.accent)
                Text(currentScopeDisplayName)
                    .font(.ui(.body, weight: .medium))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: isCompactHeader ? 88 : 124, alignment: .leading)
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
                            : Color.clear
                    )
            )
            .hoverHighlight(cornerRadius: Design.rowCornerRadius, isEnabled: !viewModel.isScopeDropdownOpen)
            .roundedHitTarget(cornerRadius: Design.rowCornerRadius)
        }
        .buttonStyle(PPInteractiveButtonStyle(cornerRadius: Design.rowCornerRadius))
        .fixedSize()
        .help("\(currentScopeDisplayName) · 按 Tab 切换分组")
        .accessibilityLabel(Text("当前分组：\(currentScopeDisplayName)"))
    }

    private var scopeDropdownCard: some View {
        let inboxProjects = viewModel.projects.filter { $0.groupKind == .inbox }
        let categoryProjects = viewModel.projects.filter { $0.groupKind == .category }
        let activeProjects = viewModel.projects.filter { $0.groupKind == .project }
        let headingCount = (categoryProjects.isEmpty ? 0 : 1) + (activeProjects.isEmpty ? 0 : 1)
        let menuHeight = CGFloat(viewModel.projects.count + 1 + headingCount) * 30 + 12

        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    scopeDropdownItem(
                        id: QuickPanelViewModel.allProjectsScopeId,
                        name: QuickPanelViewModel.allProjectsScopeName,
                        iconName: "square.stack.3d.up.fill"
                    )

                    if !inboxProjects.isEmpty {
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
            .frame(maxHeight: min(332, menuHeight))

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
            .font(.ui(.caption, weight: .semibold))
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
        HStack(spacing: Design.Space.md) {
            projectScopeButton
            Rectangle()
                .fill(Constants.VisualStyle.borderStrong)
                .frame(width: Constants.Layout.hairline, height: 16)
            kindTabs
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Design.Space.md)
        .frame(height: filterBarHeight)
    }

    private var kindTabs: some View {
        HStack(spacing: isCompactHeader ? 2 : Design.Space.md) {
            ForEach(QuickPanelViewModel.KindFilter.barItems) { filter in
                let active = viewModel.activeKindFilter == filter
                let count = viewModel.countForFilter(filter)
                Button {
                    guard !isContentInteractionBlocked else { return }
                    viewModel.activeKindFilter = filter
                } label: {
                    Text(filter.displayName)
                        .font(.ui(.body, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? palette.accent : Constants.VisualStyle.textTertiary)
                        .padding(.horizontal, isCompactHeader ? Design.Space.sm : Design.Space.md)
                        .frame(height: Constants.Layout.compactControlHeight)
                        .hoverHighlight(isEnabled: !active && !isContentInteractionBlocked)
                        .frame(height: filterBarHeight)
                        .overlay(alignment: .bottom) {
                            if active {
                                Rectangle().fill(palette.accent).frame(height: 2)
                            }
                        }
                        .fullHitTarget()
                }
                .buttonStyle(.plain)
                .help("\(filter.displayName)，\(count) 条")
                .accessibilityLabel(Text("\(filter.displayName)，\(count) 条"))
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .fixedSize()
    }

    // MARK: - Window Controls

    private var pinButton: some View {
        QuietIconButton(
            systemImage: appState.isPanelPinned ? "pin.fill" : "pin",
            tint: appState.isPanelPinned ? palette.accent : nil,
            help: appState.isPanelPinned ? "取消固定（⌘P）" : "固定面板（⌘P）"
        ) {
            viewModel.togglePanelPinned()
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(appState.isPanelPinned ? palette.accentDim : Color.clear)
        )
    }

    private var moreMenu: some View {
        Menu {
            Picker("列表密度", selection: Binding(
                get: { appState.panelDensity },
                set: { viewModel.setPanelDensity($0) }
            )) {
                ForEach(ListDensity.allCases, id: \.self) { density in
                    Text(density.title).tag(density)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("打开内容库", systemImage: "books.vertical") {
                viewModel.openSettings()
            }
            Button("打开设置", systemImage: "gearshape") {
                viewModel.handlePanelKeyCommand(.openPreferences)
            }
            Divider()
            Button("关闭面板", systemImage: "xmark") {
                viewModel.closePanel()
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.ui(.heading, weight: .semibold))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
                .frame(width: Constants.Layout.regularControlHeight, height: Constants.Layout.regularControlHeight)
                .hoverHighlight()
                .roundedHitTarget(cornerRadius: Design.rowCornerRadius)
        }
        .ppMenu()
        .ppHelp("更多操作")
    }

    // MARK: - Quick capture

    private func quickCapturePreviewBody(_ draft: QuickPanelViewModel.QuickCaptureDraft) -> some View {
        let isTodo = draft.type == .todo
        return VStack(spacing: 0) {
            HStack(spacing: Design.Space.sm) {
                Label("速记与待办", systemImage: "tray")
                    .font(.ui(.body, weight: .medium))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                Spacer(minLength: 0)
                PPActionButton(
                    isTodo ? "切换为便签" : "切换为待办",
                    systemImage: "arrow.left.arrow.right",
                    variant: .ghost
                ) {
                    viewModel.startQuickCapture(type: isTodo ? .note : .todo)
                }
                PPActionButton("保存", shortcut: "↩", variant: .primary) {
                    viewModel.executeSelection(force: true, triggerSource: .pointerClick)
                }
                .disabled(!draft.hasContent)
            }
            .padding(.horizontal, Design.Space.xl)
            .padding(.vertical, Design.Space.sm)
            .overlay(dividerBottom, alignment: .bottom)

            ScrollView {
                VStack(alignment: .leading, spacing: Design.Space.xl) {
                    if draft.hasContent {
                        Text(draft.cleanedContent)
                            .font(.ui(.heading))
                            .lineSpacing(5)
                            .foregroundStyle(Constants.VisualStyle.text)
                    } else {
                        Text(isTodo ? "在上方输入待办内容" : "在上方输入便签内容")
                            .font(.ui(.title))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                    }

                    if draft.tags.isEmpty {
                        Text("输入 #标签 可自动归类")
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                    } else {
                        Text(draft.tags.map { "#\($0)" }.joined(separator: "  "))
                            .font(.ui(.body))
                            .foregroundStyle(palette.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Design.Space.xl)
            }

            if draft.hasContent {
                HStack {
                    Text("\(draft.cleanedContent.count) 字")
                        .font(.ui(.caption))
                        .monospacedDigit()
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                    Spacer(minLength: 0)
                    PPActionButton(
                        isTodo ? "改存为便签" : "改存为待办",
                        shortcut: isTodo ? "⇧↩" : "⌥↩",
                        variant: .ghost
                    ) {
                        viewModel.quickCreateEntryFromPanel(type: isTodo ? .note : .todo)
                    }
                }
                .padding(.horizontal, Design.Space.xl)
                .padding(.vertical, Design.Space.sm)
            }
        }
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
                    LazyVStack(spacing: 0) {
                        if viewModel.entries.isEmpty, viewModel.isLoadingEntries {
                            loadingState
                        } else if viewModel.entries.isEmpty {
                            emptyState
                                .frame(minHeight: max(0, listGeometry.size.height - listInset * 2))
                        } else {
                            if viewModel.isShowingGlobalFallback {
                                globalFallbackHeader
                            }
                            let selectedEntryId = viewModel.selectedEntry?.id
                            ForEach(viewModel.entries) { entry in
                                let index = viewModel.displayIndex(forEntryId: entry.id) ?? 0
                                EntrySearchRow(entry: entry, query: viewModel.resultQuery) { preview in
                                    PanelRow(
                                        entry: entry,
                                        preview: preview,
                                        index: index,
                                        isSelected: entry.id == selectedEntryId,
                                        isHoverEnabled: hoverEnabled,
                                        scopeBadgeText: scopeBadgeText(for: entry),
                                        density: appState.panelDensity,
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
                                }
                                .id(entry.id)
                            }
                        }
                    }
                    .padding(.horizontal, Design.Space.md)
                }
                // Preserve the gutter when scrolling to the first selected row.
                .padding(.vertical, listInset)
                .onChange(of: appState.panelDensity) { _, _ in
                    if let selectedEntry = viewModel.selectedEntry {
                        proxy.scrollTo(selectedEntry.id)
                    }
                }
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
                    .foregroundStyle(Constants.VisualStyle.textSecondary)

                    Text(projectLabel)
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if entry.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.icon(.micro, weight: .semibold))
                            .foregroundStyle(palette.accent)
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
                        // A captured note often takes its title from the first line.
                        // Keep the full body selectable and omit a redundant heading.
                        if !entry.title.isEmpty && entry.listSummary == entry.previewLine {
                            Text(entry.title)
                                .font(.ui(.heading, weight: .semibold))
                                .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.textTertiary : Constants.VisualStyle.text)
                                .strikethrough(entry.isCompleted, color: Constants.VisualStyle.textTertiary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Text(entryUsageDescription(entry))
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)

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
            Image(systemName: "magnifyingglass")
                .font(.icon(.micro, weight: .semibold))
                .foregroundStyle(palette.accent)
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
        VStack(spacing: 16) {
            VStack(spacing: Design.Space.xs) {
                Text(emptyStateTitle)
                    .font(.ui(.heading, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.text)
                Text(emptyStateHint)
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }
            .multilineTextAlignment(.center)

            HStack(spacing: Design.Space.sm) {
                if hasHiddenResults {
                    PPActionButton("查看全部类型", variant: .primary) {
                        viewModel.activeKindFilter = .all
                    }
                    if hasQuery {
                        PPActionButton("清除搜索", variant: .ghost) {
                            viewModel.query = ""
                        }
                    }
                } else if hasQuery {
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
        .padding(.vertical, 12)
    }

    private var hasHiddenResults: Bool {
        viewModel.activeKindFilter != .all && viewModel.countForFilter(.all) > 0
    }

    private var emptyStateTitle: String {
        if hasHiddenResults {
            return "「\(viewModel.activeKindFilter.displayName)」下没有匹配的词条"
        }
        if hasQuery {
            return "没有找到匹配的词条"
        }
        if viewModel.activeKindFilter != .all {
            return "还没有「\(viewModel.activeKindFilter.displayName)」类型的词条"
        }
        return "这个分组还没有词条"
    }

    private var emptyStateHint: String {
        if hasHiddenResults {
            return "其他类型中有 \(viewModel.countForFilter(.all)) 条可查看"
        }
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
            return palette.accent
        case .warning:
            return Constants.VisualStyle.warn
        case .error:
            return Constants.VisualStyle.danger
        }
    }

    private func statusBackground(for tone: QuickPanelViewModel.StatusTone) -> Color {
        switch tone {
        case .info:
            return palette.accentDim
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

    private var footerActions: some View {
        HStack(spacing: Design.Space.xs) {
            if !viewModel.entries.isEmpty {
                Text("\(viewModel.entries.count) 条")
                    .font(.ui(.caption))
                    .monospacedDigit()
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: Design.Space.md)

                PPActionButton("预览", shortcut: "⌘Y", variant: .ghost, size: .regular) {
                    viewModel.togglePreview()
                }
                PPActionButton("复制", shortcut: "⌘C", variant: .ghost, size: .regular) {
                    viewModel.copySelectionOnly()
                }
                PPActionButton("执行", shortcut: "↩", variant: .primary, size: .regular) {
                    viewModel.executeSelection(force: true, triggerSource: .pointerClick)
                }
            } else {
                hint(keys: "Tab", label: "切换分组")
                Spacer(minLength: 0)
                hint(keys: "Esc", label: "关闭面板")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: isCompactHeader ? 36 : 40)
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

private func entryUsageDescription(_ entry: Entry) -> String {
    guard let lastUsed = entry.lastUsedAt else { return "尚未使用" }
    return "已用 \(entry.useCount) 次 · 上次使用 \(PPRelativeTimeFormatter.relativeString(from: lastUsed))"
}

private struct PanelRow: View {
    @Environment(\.appPalette) private var palette
    let entry: Entry
    let preview: EntrySearchPreview
    let index: Int
    let isSelected: Bool
    let isHoverEnabled: Bool
    let scopeBadgeText: String?
    let density: ListDensity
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
        preview: EntrySearchPreview,
        index: Int,
        isSelected: Bool,
        isHoverEnabled: Bool,
        scopeBadgeText: String?,
        density: ListDensity,
        availableWidth: CGFloat,
        onTap: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onPreview: @escaping () -> Void,
        onToggleComplete: @escaping () -> Void,
        onTogglePin: @escaping () -> Void
    ) {
        self.entry = entry
        self.preview = preview
        self.index = index
        self.isSelected = isSelected
        self.isHoverEnabled = isHoverEnabled
        self.scopeBadgeText = scopeBadgeText
        self.density = density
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

    private var effectiveHovered: Bool {
        isHoverEnabled && isHovered
    }

    private var titleColor: Color {
        isSelected ? Constants.VisualStyle.onAccent : Constants.VisualStyle.text
    }

    private var secondaryColor: Color {
        isSelected ? Constants.VisualStyle.onAccent.opacity(0.87) : Constants.VisualStyle.textTertiary
    }

    private var displayDensity: ListDensity {
        density == .compact && preview.detail != nil ? .standard : density
    }

    private var rowHeight: CGFloat {
        switch displayDensity {
        case .compact: return 32
        case .standard: return 48
        case .detailed: return 64
        }
    }

    var body: some View {
        let type = Constants.EntryType.resolve(entry.type)

        HStack(spacing: Design.Space.md) {
            if type == .todo || entry.isCompleted {
                Button(action: onToggleComplete) {
                    Image(systemName: entry.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.ui(.title, weight: .medium))
                        .foregroundStyle(secondaryColor)
                        .frame(width: 24, height: rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .ppHelp(entry.isCompleted ? "标记为未完成" : "完成并划掉")
            } else {
                Image(systemName: type.symbolName)
                    .font(.ui(.title, weight: .medium))
                    .foregroundStyle(secondaryColor)
                    .frame(width: 24, height: rowHeight)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
                    .accessibilityHidden(true)
            }

            Button(action: onTap) {
                HStack(spacing: Design.Space.md) {
                    rowText
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // Keep text still as the shortcut gives way to three hover actions.
                    Group {
                        if index < 9 {
                            KbdLabel(text: "⌘\(index + 1)", ink: secondaryColor)
                        } else {
                            Color.clear.frame(height: 1)
                        }
                    }
                        .frame(width: Constants.Layout.compactControlHeight * 3 + 4, alignment: .trailing)
                        .opacity(effectiveHovered ? 0 : 1)
                }
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .padding(.leading, Design.Space.md)
        .roundedHitTarget(cornerRadius: Design.rowCornerRadius)
        .overlay(alignment: .trailing) {
            if effectiveHovered {
                quickActionStrip
                    .padding(.trailing, Design.Space.sm)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: Design.rowCornerRadius, style: .continuous)
                .fill(
                    isSelected
                        ? palette.accent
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
            Divider()
            Text(entryUsageDescription(entry))
        }
    }

    private var quickActionStrip: some View {
        HStack(spacing: 2) {
            rowQuickActionButton(
                systemImage: "doc.on.doc",
                help: "仅复制内容 (⌘C)",
                action: onCopy
            )
            rowQuickActionButton(
                systemImage: "eye",
                help: "预览全文 (⌘Y)",
                action: onPreview
            )
            rowQuickActionButton(
                systemImage: entry.isPinned ? "pin.fill" : "pin",
                help: entry.isPinned ? "取消置顶" : "置顶词条",
                action: onTogglePin
            )
        }
        .fixedSize()
    }

    private func rowQuickActionButton(
        systemImage: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.icon(.small))
                .foregroundStyle(titleColor)
                .frame(width: Constants.Layout.compactControlHeight, height: Constants.Layout.compactControlHeight)
                .hoverHighlight(cornerRadius: 4, fill: titleColor.opacity(0.12))
                .roundedHitTarget(cornerRadius: 4)
        }
        .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 4))
        .ppHelp(help)
    }

    private var titleLabel: some View {
        HStack(spacing: Design.Space.xs) {
            (preview.title?.text ?? Text(verbatim: entry.title.isEmpty ? entry.previewLine : entry.title))
                .font(.ui(.title, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(entry.isCompleted ? secondaryColor : titleColor)
                .strikethrough(entry.isCompleted, color: secondaryColor)
                .lineLimit(1)
                .truncationMode(.tail)
            if entry.isPinned {
                Image(systemName: "pin.fill")
                    .font(.icon(.micro, weight: .semibold))
                    .foregroundStyle(secondaryColor)
            }
        }
    }

    @ViewBuilder
    private var rowText: some View {
        switch displayDensity {
        case .compact:
            HStack(spacing: Design.Space.md) {
                titleLabel
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let scopeName {
                    Text(scopeName)
                        .font(.ui(.caption))
                        .foregroundStyle(secondaryColor)
                        .lineLimit(1)
                        .frame(maxWidth: min(availableWidth * 0.22, 140), alignment: .trailing)
                        .layoutPriority(1)
                } else if availableWidth >= 540, let preview = summary ?? tagList {
                    Text(preview)
                        .font(.ui(.caption))
                        .foregroundStyle(secondaryColor)
                        .lineLimit(1)
                        .frame(width: availableWidth * 0.32, alignment: .leading)
                }
            }
        case .standard, .detailed:
            let text = summary
            let type = Constants.EntryType.resolve(entry.type).displayName
            VStack(alignment: .leading, spacing: 2) {
                titleLabel
                if let detail = preview.detail {
                    detail.text
                        .font(.ui(.caption))
                        .foregroundStyle(secondaryColor)
                        .lineLimit(1)
                } else if displayDensity == .standard {
                    metadataLine([scopeName, text ?? tagList ?? type])
                } else {
                    metadataLine([text ?? type])
                }
                if displayDensity == .detailed {
                    metadataLine([scopeName, text == nil ? nil : type, entryUsageDescription(entry), tagList])
                }
            }
        }
    }

    private func metadataLine(_ parts: [String?]) -> some View {
        Text(parts.compactMap { $0 }.joined(separator: " · "))
            .font(.ui(.caption))
            .monospacedDigit()
            .foregroundStyle(secondaryColor)
            .lineLimit(1)
    }

    private var scopeName: String? {
        guard let scopeBadgeText,
              !entry.title.hasPrefix(scopeBadgeText + "："),
              !entry.title.hasPrefix(scopeBadgeText + ":") else { return nil }
        let prefix = scopeBadgeText.prefix(10)
        let ellipsis = prefix.endIndex < scopeBadgeText.endIndex ? "…" : ""
        return "\(prefix)\(ellipsis)"
    }

    private var summary: String? {
        let summary = entry.listSummary
        return summary.isEmpty ? nil : summary
    }

    private var tagList: String? {
        guard !entry.tags.isEmpty else { return nil }
        return entry.tags.prefix(3).map { "#\($0)" }.joined(separator: "  ")
    }
}

// MARK: - Lightweight Click Controls (Local Hover Feedback Only)

private struct ScopeDropdownItemRow: View {
    @Environment(\.appPalette) private var palette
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
                    .foregroundStyle(isActive ? palette.accent : Constants.VisualStyle.textSecondary)
                    .frame(width: 15, alignment: .center)

                Text(name)
                    .font(.ui(.body, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? palette.accent : Constants.VisualStyle.text)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if isActive {
                    Image(systemName: "checkmark")
                        .font(.icon(.micro, weight: .bold))
                        .foregroundStyle(palette.accent)
                }
            }
            .padding(.horizontal, Design.Space.md)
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
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
    }
}
