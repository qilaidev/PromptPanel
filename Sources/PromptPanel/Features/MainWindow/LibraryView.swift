import AppKit
import SwiftUI

struct LibraryView: View {
    @Environment(\.appPalette) private var palette
    @ObservedObject var viewModel: MainWindowViewModel
    @FocusState private var isEntrySearchFocused: Bool
    @Binding var sidebarWidth: CGFloat
    let visibleSidebar: CGFloat
    private var showsSidebar: Bool { visibleSidebar > 0 }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let isQuickJotFocused = SwiftUI.State(initialValue: false)
    private static let defaultGroupControlHeight: CGFloat = 40
    private static let defaultGroupInset = Design.Space.xs
    static let defaultGroupFooterHeight = defaultGroupControlHeight + 2 * defaultGroupInset
    static var savedSidebarWidth: CGFloat {
        storedWidth(forKey: sidebarWidthKey, range: sidebarRange, fallback: 204)
    }

    static func sidebarLimit(in width: CGFloat) -> ClosedRange<CGFloat> {
        sidebarRange.limited(to: width - minimumEditorWidth - entriesRange.lowerBound - 2 * Constants.Layout.hairline)
    }

    private let entriesWidth = SwiftUI.State(initialValue: LibraryView.storedWidth(
        forKey: LibraryView.entriesWidthKey, range: LibraryView.entriesRange, fallback: 332
    ))

    private static let sidebarWidthKey = "libraryColumnWidth.sidebar"
    private static let entriesWidthKey = "libraryColumnWidth.entries"
    private static let sidebarRange: ClosedRange<CGFloat> = 168...272
    private static let entriesRange: ClosedRange<CGFloat> = 280...440
    private static let minimumEditorWidth: CGFloat = 416

    private static func storedWidth(forKey key: String, range: ClosedRange<CGFloat>, fallback: CGFloat) -> CGFloat {
        let stored = CGFloat(UserDefaults.standard.double(forKey: key))
        return stored > 0 ? min(max(stored, range.lowerBound), range.upperBound) : fallback
    }

    init(viewModel: MainWindowViewModel, sidebarWidth: Binding<CGFloat>, visibleSidebar: CGFloat) {
        self.viewModel = viewModel
        self._sidebarWidth = sidebarWidth
        self.visibleSidebar = visibleSidebar
    }

    var body: some View {
        GeometryReader { geometry in
            // 缩窄窗口只临时压缩列表，给编辑器留出操作空间。重新拉宽后恢复用户拖好的列宽。
            let dividers = Constants.Layout.hairline * (showsSidebar ? 2 : 1)
            let space = geometry.size.width - Self.minimumEditorWidth - dividers
            let entriesLimit = Self.entriesRange.limited(to: space - visibleSidebar)

            HStack(spacing: 0) {
                if showsSidebar {
                    projectsColumn
                        .frame(width: visibleSidebar)
                        .background(Constants.VisualStyle.sidebar)

                    ResizableColumnDivider(
                        width: $sidebarWidth,
                        range: Self.sidebarLimit(in: geometry.size.width),
                        defaultWidth: 204
                    )
                    .zIndex(1)
                }

                entriesColumn
                    .frame(width: min(entriesWidth.wrappedValue, entriesLimit.upperBound))
                    .background(Constants.VisualStyle.surface)

                ResizableColumnDivider(width: entriesWidth.projectedValue, range: entriesLimit, defaultWidth: 332)
                    .zIndex(1)

                PreviewPane(viewModel: viewModel, inlineSession: viewModel.inlineSession)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Constants.VisualStyle.surfaceRaised)
            }
        }
        .onChange(of: sidebarWidth) { _, width in
            UserDefaults.standard.set(Double(width), forKey: Self.sidebarWidthKey)
        }
        .onChange(of: entriesWidth.wrappedValue) { _, width in
            UserDefaults.standard.set(Double(width), forKey: Self.entriesWidthKey)
        }
        .alert(
            "清理 \(viewModel.pendingClearCompletedIds?.count ?? 0) 条已完成记录？",
            isPresented: Binding(
                get: { viewModel.pendingClearCompletedIds != nil },
                set: { if !$0 { viewModel.pendingClearCompletedIds = nil } }
            )
        ) {
            Button("清理", role: .destructive) {
                viewModel.confirmClearCompletedEntries()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只清理当前搜索和筛选范围内的已完成记录。30 天内可在「设置 → 云端同步 → 最近删除」中恢复。")
        }
    }

    private var horizontalDivider: some View {
        Rectangle()
            .fill(Constants.VisualStyle.divider)
            .frame(height: Constants.Layout.hairline)
    }

    // MARK: - Column 1: Native macOS Sidebar (Inbox / Categories / Projects / Archived)

    private var projectsColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("内容库")
                .font(.ui(.display, weight: .semibold))
                .foregroundStyle(Constants.VisualStyle.sidebarText)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 18)
                .padding(.vertical, Design.Space.xs)
            projectGroups
            Rectangle()
                .fill(Constants.VisualStyle.sidebarHover)
                .frame(height: Constants.Layout.hairline)
                .padding(.horizontal, Design.Space.lg)
            defaultGroupButton
        }
    }

    private var defaultGroupButton: some View {
        let name = viewModel.projectName(for: viewModel.currentProjectId)
        return Button {
            viewModel.isContextDropdownOpen.toggle()
        } label: {
            HStack(spacing: Design.Space.md) {
                Image(systemName: "scope")
                    .font(.icon(.base))
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: Design.Space.xs) {
                    ViewThatFits(in: .horizontal) {
                        Text("快捷面板默认分组")
                        Text("面板默认分组")
                    }
                    .font(.ui(.micro))
                    .lineLimit(1)
                    .foregroundStyle(Constants.VisualStyle.sidebarMuted)
                    Text(name)
                        .font(.ui(.body, weight: .medium))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.icon(.micro, weight: .medium))
                    .foregroundStyle(Constants.VisualStyle.sidebarMuted)
            }
            .foregroundStyle(Constants.VisualStyle.sidebarText)
            .padding(.horizontal, Design.Space.md)
            .frame(height: Self.defaultGroupControlHeight)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(viewModel.isContextDropdownOpen ? Constants.VisualStyle.sidebarHover : .clear)
            )
            .hoverHighlight(fill: Constants.VisualStyle.sidebarHover)
            .roundedHitTarget(cornerRadius: 6)
        }
        .buttonStyle(.plain)
        .ppHelp("切换快捷面板默认分组，当前为「\(name)」")
        .padding(.horizontal, Design.Space.lg)
        .padding(.vertical, Self.defaultGroupInset)
    }

    private var projectGroups: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.lg) {
                // Section 1: 全部与速记
                VStack(alignment: .leading, spacing: 2) {
                    SidebarGroupRow(
                        title: "全部内容",
                        systemImage: "tray.2",
                        count: viewModel.totalEntryCount,
                        isSelected: viewModel.selectedProjectId == MainWindowViewModel.allProjectsSelection,
                        isCurrentContext: false
                    ) {
                        viewModel.selectedProjectId = MainWindowViewModel.allProjectsSelection
                    }

                    if let inbox = viewModel.inboxProject {
                        SidebarGroupRow(
                            title: inbox.name,
                            systemImage: "checklist",
                            count: viewModel.entryCount(forProjectId: inbox.id),
                            isSelected: viewModel.selectedProjectId == inbox.id,
                            isCurrentContext: inbox.id == viewModel.currentProjectId,
                            onSetCurrentContext: {
                                viewModel.setCurrentProject(inbox.id)
                            },
                            onDropEntryIds: { ids in
                                viewModel.moveEntries(withIds: ids, toProjectId: inbox.id) > 0
                            }
                        ) {
                            viewModel.selectedProjectId = inbox.id
                        }
                        .contextMenu {
                            Button("设为快捷面板默认分组") {
                                viewModel.setCurrentProject(inbox.id)
                            }
                            Button("新建待办或笔记") {
                                viewModel.selectedProjectId = inbox.id
                                guard viewModel.selectedProjectId == inbox.id else { return }
                                viewModel.startCreateEntry()
                            }
                        }
                    }
                }

                // Section 2: 常用类型 (Reusable Categories)
                VStack(alignment: .leading, spacing: 2) {
                    SidebarSectionHeader(title: "常用类型") {
                        viewModel.startCreateProject(kind: .category)
                    }

                    ForEach(viewModel.categoryProjects) { category in
                        SidebarGroupRow(
                            title: category.name,
                            systemImage: category.effectiveIconName,
                            count: viewModel.entryCount(forProjectId: category.id),
                            isSelected: viewModel.selectedProjectId == category.id,
                            isCurrentContext: category.id == viewModel.currentProjectId,
                            onSetCurrentContext: {
                                viewModel.setCurrentProject(category.id)
                            },
                            onDropEntryIds: { ids in
                                viewModel.moveEntries(withIds: ids, toProjectId: category.id) > 0
                            }
                        ) {
                            viewModel.selectedProjectId = category.id
                        }
                        .contextMenu {
                            projectContextMenu(for: category)
                        }
                    }
                }

                // Section 3: 项目 (Active Projects)
                VStack(alignment: .leading, spacing: 2) {
                    SidebarSectionHeader(title: "项目") {
                        viewModel.startCreateProject(kind: .project)
                    }

                    if viewModel.activeProjects.isEmpty {
                        Text("暂无项目")
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.sidebarMuted)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(viewModel.activeProjects) { project in
                            SidebarGroupRow(
                                title: project.name,
                                systemImage: project.effectiveIconName,
                                count: viewModel.entryCount(forProjectId: project.id),
                                isSelected: viewModel.selectedProjectId == project.id,
                                isCurrentContext: project.id == viewModel.currentProjectId,
                                onSetCurrentContext: {
                                    viewModel.setCurrentProject(project.id)
                                },
                                onDropEntryIds: { ids in
                                    viewModel.moveEntries(withIds: ids, toProjectId: project.id) > 0
                                }
                            ) {
                                viewModel.selectedProjectId = project.id
                            }
                            .contextMenu {
                                projectContextMenu(for: project)
                            }
                        }
                    }
                }

                // Section 4: 已归档 (Archived Projects)
                if !viewModel.archivedProjects.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                                viewModel.isArchivedSectionExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("已归档 \(viewModel.archivedProjects.count)")
                                    .font(.ui(.caption, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Constants.VisualStyle.sidebarMuted)
                                Spacer()
                                Image(systemName: viewModel.isArchivedSectionExpanded ? "chevron.down" : "chevron.right")
                                    .font(.icon(.micro, weight: .semibold))
                                    .foregroundStyle(Constants.VisualStyle.sidebarMuted)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text(viewModel.isArchivedSectionExpanded ? "收起" : "展开"))

                        if viewModel.isArchivedSectionExpanded {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(viewModel.archivedProjects) { archived in
                                    SidebarGroupRow(
                                        title: archived.name,
                                        systemImage: "archivebox",
                                        count: viewModel.entryCount(forProjectId: archived.id),
                                        isSelected: viewModel.selectedProjectId == archived.id,
                                        isCurrentContext: false
                                    ) {
                                        viewModel.selectedProjectId = archived.id
                                    }
                                    .contextMenu {
                                        projectContextMenu(for: archived)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Design.Space.lg)
            .padding(.vertical, Design.Space.sm)
        }
    }

    @ViewBuilder
    private func projectContextMenu(for project: Project) -> some View {
        if !project.isArchived {
            Button("设为快捷面板默认分组") {
                viewModel.setCurrentProject(project.id)
            }
            .disabled(project.id == viewModel.currentProjectId)
        }

        Button("打开参考词库 (⌘⇧N)") {
            viewModel.selectedProjectId = project.id
            guard viewModel.selectedProjectId == project.id else { return }
            viewModel.openReferenceWindow()
        }

        Divider()

        Button("重命名…") {
            viewModel.startRenameProject(project)
        }

        if !project.isSystemProtected {
            if project.groupKind == .project {
                Button("转为「常用类型」") {
                    viewModel.setProjectGroupKind(project, kind: .category)
                }
                Button(project.isArchived ? "取消归档" : "归档项目") {
                    viewModel.toggleArchiveProject(project)
                }
            } else if project.groupKind == .category {
                Button("转为「项目」") {
                    viewModel.setProjectGroupKind(project, kind: .project)
                }
            }

            Divider()

            Button("删除…", role: .destructive) {
                viewModel.requestDeleteProject(project)
            }
        }
    }

    // MARK: - Column 2: Entries List

    private var entriesColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Design.Space.md) {
                searchBar
                createSplitButton
            }
            .padding(.horizontal, Design.Space.lg)
            .padding(.top, Design.Space.md)
            filterRow
            horizontalDivider
            entriesList
            horizontalDivider

            // 速记固定在列表底部，展开操作区时搜索框和首条结果保持原位。
            quickJotBar
                .padding(.horizontal, Design.Space.md)
                .padding(.vertical, Design.Space.sm)
                .frame(minHeight: Self.defaultGroupFooterHeight)
        }
    }

    private var quickJotBar: some View {
        let isJotEmpty = viewModel.quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isQuickJotExpanded = !isJotEmpty || isQuickJotFocused.wrappedValue
        let canToggleInboxRouting: Bool = {
            guard viewModel.selectedProjectId != MainWindowViewModel.allProjectsSelection,
                  let selected = viewModel.selectedProject,
                  !selected.isArchived,
                  selected.id != viewModel.inboxProject?.id else {
                return false
            }
            return true
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    viewModel.quickCaptureAsTodo.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: viewModel.quickCaptureAsTodo ? "checklist" : "note.text")
                            .font(.icon(.micro, weight: .semibold))
                        Text(viewModel.quickCaptureAsTodo ? "待办" : "便签")
                            .font(.ui(.micro, weight: .semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 6)
                    .frame(height: Constants.Layout.compactControlHeight)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(palette.accentDim)
                    )
                }
                .buttonStyle(.plain)
                .help("切换速记类型（便签 / 待办）")

                ZStack(alignment: .leading) {
                    if viewModel.quickCaptureText.isEmpty {
                        Text(
                            viewModel.quickCaptureAsTodo
                                ? "输入待办，回车保存"
                                : "随手记，回车保存，支持 #标签"
                        )
                        .font(.ui(.body))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                    }

                    QuickJotInputField(
                        text: $viewModel.quickCaptureText,
                        isFocused: isQuickJotFocused.projectedValue,
                        onSubmitNote: {
                            _ = viewModel.submitQuickCapture(type: viewModel.quickCaptureAsTodo ? .todo : .note)
                        },
                        onSubmitTodo: {
                            _ = viewModel.submitQuickCapture(type: .todo)
                        }
                    )
                    .frame(height: 18)
                }

            }

            if isQuickJotExpanded {
                HStack(spacing: 6) {
                    if canToggleInboxRouting {
                        Button {
                            viewModel.quickCapturePreferInbox.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Text("存到 \(viewModel.quickCaptureDestinationName)")
                                    .font(.ui(.caption))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.icon(.micro))
                            }
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("切换保存位置（当前分组 / 速记与待办）")
                    } else {
                        Text("存到 \(viewModel.quickCaptureDestinationName)")
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if isJotEmpty {
                        PPActionButton("待办", systemImage: "doc.on.clipboard", variant: .ghost) {
                            _ = viewModel.quickJotFromClipboard(type: .todo)
                        }
                        .fixedSize()
                        .help("将系统剪贴板文本一键存为待办事项")

                        PPActionButton("便签", systemImage: "doc.on.clipboard", variant: .ghost) {
                            _ = viewModel.quickJotFromClipboard(type: .note)
                        }
                        .fixedSize()
                        .help("将系统剪贴板文本一键存为便签")
                    } else {
                        PPActionButton(
                            "存待办",
                            shortcut: viewModel.quickCaptureAsTodo ? "↩" : "⌥↩",
                            variant: viewModel.quickCaptureAsTodo ? .soft : .ghost
                        ) {
                            _ = viewModel.submitQuickCapture(type: .todo)
                        }
                        .fixedSize()
                        .help(viewModel.quickCaptureAsTodo ? "存为待办事项 (Enter)" : "存为待办事项 (⌥Enter)")

                        PPActionButton(
                            "存便签",
                            shortcut: viewModel.quickCaptureAsTodo ? nil : "↩",
                            variant: viewModel.quickCaptureAsTodo ? .ghost : .soft
                        ) {
                            _ = viewModel.submitQuickCapture(type: .note)
                        }
                        .fixedSize()
                        .help(viewModel.quickCaptureAsTodo ? "存为便签记录" : "存为便签记录 (Enter)")
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, isQuickJotExpanded ? 5 : 3)
        .frame(minHeight: Constants.Layout.regularControlHeight)
        .focusableInputSurface(isFocused: isQuickJotExpanded, cornerRadius: 6)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isQuickJotExpanded)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.icon(.small))
                .foregroundStyle(isEntrySearchFocused ? palette.accent : Constants.VisualStyle.textTertiary)
            TextField("搜索标题、内容或 #标签", text: $viewModel.entrySearchText, prompt: Text("搜索内容或 #标签"))
                .textFieldStyle(.plain)
                .font(.ui(.body))
                .foregroundStyle(Constants.VisualStyle.text)
                .focused($isEntrySearchFocused)
                .onExitCommand {
                    if viewModel.entrySearchText.isEmpty {
                        isEntrySearchFocused = false
                    } else {
                        viewModel.entrySearchText = ""
                    }
                }
            if viewModel.entrySearchText.isEmpty && !isEntrySearchFocused {
                KbdLabel(text: "⌘F")
            } else if !viewModel.entrySearchText.isEmpty {
                Button {
                    viewModel.entrySearchText = ""
                    isEntrySearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.icon(.small))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .ppHelp("清空搜索")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Constants.Layout.regularControlHeight)
        .focusableInputSurface(isFocused: isEntrySearchFocused, cornerRadius: 6)
        .onChange(of: viewModel.searchFocusToken) { _, _ in
            isEntrySearchFocused = true
        }
    }

    /// 新建与「从剪贴板新建」合成一个拆分按钮，放在搜索框右侧。
    private var createSplitButton: some View {
        HStack(spacing: 0) {
            Button {
                viewModel.startCreateEntry()
            } label: {
                Image(systemName: "plus")
                    .font(.icon(.base, weight: .semibold))
                    .frame(width: 30, height: Constants.Layout.regularControlHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 0))
            .ppHelp("新建词条 (⌘N)")

            Rectangle()
                .fill(palette.accentBorder)
                .frame(width: Constants.Layout.hairline, height: 16)

            Menu {
                createMenuItems
            } label: {
                Image(systemName: "chevron.down")
                    .font(.icon(.micro, weight: .semibold))
                    .frame(width: 22, height: Constants.Layout.regularControlHeight)
                    .contentShape(Rectangle())
            }
            .ppMenu(cornerRadius: 0)
            .ppHelp("更多新建方式：待办、从剪贴板存入")
        }
        .foregroundStyle(palette.accent)
        .background(palette.accentDim)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    @ViewBuilder
    private var createMenuItems: some View {
        Button {
            viewModel.startCreateEntry()
        } label: {
            Label("新建词条 (⌘N)", systemImage: "square.and.pencil")
        }

        Button {
            viewModel.startCreateEntry(preferredType: .todo)
        } label: {
            Label("新建待办事项", systemImage: "checklist")
        }

        Divider()

        let targetId = viewModel.newEntryTargetProjectId

        Button {
            viewModel.createQuickEntryFromClipboard(intoProjectId: targetId, type: .prompt)
        } label: {
            Label("剪贴板存为提示词 · \(viewModel.projectName(for: targetId))", systemImage: "doc.on.clipboard")
        }

        if let inbox = viewModel.inboxProject {
            Button {
                viewModel.createQuickEntryFromClipboard(intoProjectId: inbox.id, type: .todo)
            } label: {
                Label("剪贴板存为待办 · \(inbox.name)", systemImage: "checklist")
            }
            Button {
                viewModel.createQuickEntryFromClipboard(intoProjectId: inbox.id, type: .note)
            } label: {
                Label("剪贴板存为便签 · \(inbox.name)", systemImage: "note.text")
            }
        }
    }

    /// 类型和标签各有固定的菜单入口，组合筛选时两项选择始终可见。
    private var filterRow: some View {
        HStack(spacing: 2) {
            kindMenu
            if !viewModel.topTags.isEmpty || viewModel.entryTagFilter != nil {
                tagMenu
            }
            if viewModel.entryTagFilter != nil || viewModel.entryKindFilter != nil {
                QuietIconButton(systemImage: "xmark.circle", help: "清除类型和标签筛选") {
                    viewModel.clearEntryFilters()
                }
            }

            Spacer(minLength: 0)

            viewOptionsMenu
        }
        .padding(.horizontal, Design.Space.md)
        .frame(height: 34)
    }

    private var kindMenu: some View {
        let selection = viewModel.entryKindFilter.flatMap(Constants.EntryType.init(rawValue:))
        return Menu {
            Picker("词条类型", selection: $viewModel.entryKindFilter) {
                Text("全部类型 (\(viewModel.entryKindCounts.values.reduce(0, +)))").tag(String?.none)
                ForEach(viewModel.availableEntryKinds, id: \.rawValue) { kind in
                    Label("\(kind.displayName) (\(viewModel.entryCount(forKind: kind)))", systemImage: kind.symbolName)
                        .tag(Optional(kind.rawValue))
                }
            }
            .pickerStyle(.inline)
        } label: {
            filterLabel(selection?.displayName ?? "全部类型", active: selection != nil)
        }
        .ppMenu()
        .disabled(viewModel.availableEntryKinds.isEmpty && selection == nil)
        .accessibilityLabel(selection.map { "类型筛选，\($0.displayName)" } ?? "全部类型")
        .help("筛选词条类型")
    }

    private var tagMenu: some View {
        Menu {
            Picker("常用标签", selection: $viewModel.entryTagFilter) {
                Text("全部标签 (\(viewModel.allTagsEntryCount))").tag(String?.none)
                ForEach(viewModel.topTags) { facet in
                    Text("#\(facet.tag) (\(facet.count))").tag(Optional(facet.tag))
                }
            }
            .pickerStyle(.inline)
        } label: {
            filterLabel(viewModel.entryTagFilter.map { "#\($0)" } ?? "标签", active: viewModel.entryTagFilter != nil)
        }
        .ppMenu()
        .accessibilityLabel(viewModel.entryTagFilter.map { "标签筛选，#\($0)" } ?? "全部标签")
        .help(viewModel.entryTagFilter.map { "已筛选 #\($0)" } ?? "筛选常用标签，也可在搜索框输入 #标签")
    }

    private func filterLabel(_ text: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.ui(.caption, weight: active ? .medium : .regular))
                .lineLimit(1)
                .frame(maxWidth: 56)
            Image(systemName: "chevron.down")
                .font(.icon(.nano, weight: .semibold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(active ? palette.accent : Constants.VisualStyle.textSecondary)
        .frame(height: Constants.Layout.compactControlHeight)
        .padding(.horizontal, 6)
        .background(active ? palette.accentDim : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .hoverHighlight(isEnabled: !active)
        .roundedHitTarget(cornerRadius: 6)
    }

    private var showsCompletedControls: Bool {
        viewModel.hideCompletedEntries || viewModel.completedEntryCount > 0 || viewModel.selectedProjectId == viewModel.inboxProject?.id
    }

    private var viewOptionsMenu: some View {
        Menu {
            Picker("排序", selection: $viewModel.entrySortMode) {
                ForEach(MainWindowViewModel.EntrySortMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)

            Divider()
            Picker("列表密度", selection: Binding(
                get: { viewModel.libraryDensity },
                set: { viewModel.setLibraryDensity($0) }
            )) {
                ForEach(ListDensity.allCases, id: \.self) { density in
                    Text(density.title).tag(density)
                }
            }
            .pickerStyle(.inline)

            if showsCompletedControls {
                Divider()
                Button {
                    viewModel.hideCompletedEntries.toggle()
                } label: {
                    Label(
                        viewModel.hideCompletedEntries ? "显示已完成项 (\(viewModel.completedEntryCount))" : "隐藏已完成项 (\(viewModel.completedEntryCount))",
                        systemImage: viewModel.hideCompletedEntries ? "eye" : "eye.slash"
                    )
                }
                let clearableCount = viewModel.completedEntryCount
                if clearableCount > 0 {
                    Button(role: .destructive) {
                        viewModel.requestClearCompletedEntries()
                    } label: {
                        Label("清理已完成 (\(clearableCount))…", systemImage: "trash")
                    }
                }
            }
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.icon(.small))
                    Text(viewModel.entrySortMode.title)
                        .font(.ui(.caption))
                }
                .padding(.horizontal, 6)
                .fixedSize()
                Image(systemName: "arrow.up.arrow.down")
                    .font(.icon(.small))
                    .frame(width: Constants.Layout.compactControlHeight)
            }
            .foregroundStyle(viewModel.hideCompletedEntries ? palette.accent : Constants.VisualStyle.textSecondary)
            .frame(height: Constants.Layout.compactControlHeight)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(viewModel.hideCompletedEntries ? palette.accentDim : Color.clear)
            )
            .hoverHighlight(cornerRadius: 6, isEnabled: !viewModel.hideCompletedEntries)
        }
        .ppMenu()
        .accessibilityLabel("排序与显示")
        .accessibilityValue("\(viewModel.entrySortMode.title)，\(viewModel.libraryDensity.title)")
        .ppHelp(
            "排序与显示（当前\(viewModel.entrySortMode.title)，列表密度：\(viewModel.libraryDensity.title)\(viewModel.hideCompletedEntries ? "，已隐藏完成项" : "")）"
        )
    }

    private var entriesList: some View {
        let selectedEntryId = viewModel.selectedEntry?.id
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if viewModel.displayedEntries.isEmpty {
                        emptyState
                    } else {
                        ForEach(viewModel.displayedEntries) { entry in
                            EntrySearchRow(entry: entry, query: viewModel.resultQuery) { preview in
                                EntryListRow(
                                    entry: entry,
                                    preview: preview,
                                    density: viewModel.libraryDensity,
                                    isSelected: entry.id == selectedEntryId,
                                    projectName: viewModel.libraryDensity == .detailed || viewModel.selectedProjectId == MainWindowViewModel.allProjectsSelection
                                        ? viewModel.projectName(forEntry: entry)
                                        : nil,
                                    onTap: {
                                        viewModel.selectedEntryId = entry.id
                                    },
                                    onToggleComplete: {
                                        viewModel.toggleEntryCompleted(entry)
                                    },
                                    onCopy: {
                                        viewModel.copyEntryContent(entry)
                                    },
                                    onTogglePin: {
                                        viewModel.togglePin(entry)
                                    }
                                )
                            }
                            .draggable(entry.id)
                            .contextMenu {
                                Button("复制内容 (⇧⌘C)") {
                                    viewModel.copyEntryContent(entry)
                                }
                                Button("编辑词条 (⌘E)") {
                                    viewModel.selectedEntryId = entry.id
                                    guard viewModel.selectedEntryId == entry.id else { return }
                                    viewModel.startEditEntry(entry)
                                }
                                Button(entry.isCompleted ? "标记为未完成" : "标记为已完成") {
                                    viewModel.toggleEntryCompleted(entry)
                                }
                                Button(entry.isPinned ? "取消置顶" : "置顶") {
                                    viewModel.togglePin(entry)
                                }
                                Menu("移动到分组…") {
                                    ForEach(viewModel.targetProjects(excluding: entry.projectId)) { target in
                                        Button(target.name) {
                                            viewModel.updateEntryProject(entry, toProjectId: target.id)
                                        }
                                    }
                                }
                                Menu("克隆到…") {
                                    ForEach(viewModel.targetProjects(excluding: entry.projectId)) { target in
                                        Button(target.name) {
                                            viewModel.cloneEntry(entry, toProjectId: target.id)
                                        }
                                    }
                                }
                                Divider()
                                Button("删除词条", role: .destructive) {
                                    viewModel.requestDeleteEntry(entry)
                                }
                            }
                            .id(entry.id)
                        }
                    }
                }
            }
            .onChange(of: viewModel.libraryDensity, initial: true) { _, _ in
                // 从设置返回或切换密度时保持当前词条可见，不重置编辑焦点。
                if let selectedEntryId { proxy.scrollTo(selectedEntryId) }
            }
            .onChange(of: viewModel.programmaticScrollRevision) { _, _ in
                guard let id = viewModel.selectedEntry?.id else { return }
                proxy.scrollTo(id, anchor: viewModel.programmaticScrollAnchor)
            }
        }
    }

    private var hasActiveFilters: Bool {
        !viewModel.entrySearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewModel.entryKindFilter != nil
            || viewModel.entryTagFilter != nil
    }

    private var emptyState: some View {
        let hiddenCount = viewModel.hideCompletedEntries ? viewModel.completedEntryCount : 0
        return VStack(spacing: Design.Space.md) {
            if hiddenCount > 0 {
                Text("已隐藏 \(hiddenCount) 条已完成记录")
                PPActionButton("显示已完成项", variant: .soft) {
                    viewModel.hideCompletedEntries = false
                }
            } else if hasActiveFilters {
                Image(systemName: "magnifyingglass")
                    .font(.icon(.large))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                    .accessibilityHidden(true)
                Text("没有匹配的词条")
                if !viewModel.entrySearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if viewModel.entryKindFilter != nil || viewModel.entryTagFilter != nil {
                        PPActionButton("仅清除筛选", variant: .soft) {
                            viewModel.clearEntryFilters()
                        }
                    } else if viewModel.selectedProjectId != MainWindowViewModel.allProjectsSelection {
                        PPActionButton("在全部内容中搜索", variant: .soft) {
                            viewModel.selectedProjectId = MainWindowViewModel.allProjectsSelection
                        }
                    }
                }
                PPActionButton("清空搜索和筛选", variant: .ghost) {
                    viewModel.entrySearchText = ""
                    viewModel.clearEntryFilters()
                    isEntrySearchFocused = true
                }
            } else {
                Text("暂无词条")
                Text("在底部速记栏记下便签或待办")
                    .font(.ui(.caption))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }
        }
        .font(.ui(.body, weight: .medium))
        .foregroundStyle(Constants.VisualStyle.textSecondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}

// MARK: - Sidebar Subviews

private struct SidebarSectionHeader: View {
    let title: String
    let onAdd: (() -> Void)?

    var body: some View {
        HStack {
            Text(title)
                .font(.ui(.caption, weight: .medium))
                .foregroundStyle(Constants.VisualStyle.sidebarMuted)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let onAdd {
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .font(.icon(.small, weight: .medium))
                        .foregroundStyle(Constants.VisualStyle.sidebarMuted)
                        .frame(width: 22, height: 22)
                        .hoverHighlight(cornerRadius: 5, fill: Constants.VisualStyle.sidebarHover)
                        .roundedHitTarget(cornerRadius: 5)
                }
                .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 5))
                .ppHelp("新建\(title)")
            }
        }
        .padding(.leading, 8)
        // 与下方条数右对齐：按钮 22pt 宽、图标居中，右侧少缩进 3pt。
        .padding(.trailing, 3)
    }
}

private struct SidebarGroupRow: View {
    @Environment(\.appPalette) private var palette
    let title: String
    let systemImage: String
    let count: Int
    let isSelected: Bool
    let isCurrentContext: Bool
    var onSetCurrentContext: (() -> Void)? = nil
    var onDropEntryIds: (([String]) -> Bool)? = nil
    let action: () -> Void

    private var isHoveredState = SwiftUI.State<Bool>(initialValue: false)
    private var isDropTargetedState = SwiftUI.State<Bool>(initialValue: false)

    init(
        title: String,
        systemImage: String,
        count: Int,
        isSelected: Bool,
        isCurrentContext: Bool,
        onSetCurrentContext: (() -> Void)? = nil,
        onDropEntryIds: (([String]) -> Bool)? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.count = count
        self.isSelected = isSelected
        self.isCurrentContext = isCurrentContext
        self.onSetCurrentContext = onSetCurrentContext
        self.onDropEntryIds = onDropEntryIds
        self.action = action
    }

    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    private var isDropTargeted: Bool {
        get { isDropTargetedState.wrappedValue }
        nonmutating set { isDropTargetedState.wrappedValue = newValue }
    }

    private var showsSetContextButton: Bool {
        isHovered && !isCurrentContext && onSetCurrentContext != nil
    }

    private var highlighted: Bool { isSelected || isDropTargeted }

    private var rowBackgroundFill: Color {
        if highlighted {
            return palette.sidebarSelected
        }
        if isHovered {
            return Constants.VisualStyle.sidebarHover
        }
        return Color.clear
    }

    private var rowBorderColor: Color {
        if isDropTargeted {
            return Constants.VisualStyle.sidebarMuted
        }
        return Color.clear
    }

    var body: some View {
        let baseRow = Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.icon(.base))
                    .foregroundStyle(highlighted ? Constants.VisualStyle.sidebarActiveText : Constants.VisualStyle.sidebarMuted)
                    .frame(width: 16)

                Text(title)
                    .font(.ui(.body, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(highlighted ? Constants.VisualStyle.sidebarActiveText : Constants.VisualStyle.sidebarText)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if isCurrentContext {
                    Image(systemName: "scope")
                        .font(.icon(.micro, weight: .semibold))
                        .foregroundStyle(highlighted ? Constants.VisualStyle.sidebarActiveText : Constants.VisualStyle.sidebarMuted)
                        .help("快捷面板当前分组")
                }

                Text("\(count)")
                    .font(.ui(.caption))
                    .monospacedDigit()
                    .foregroundStyle(highlighted ? Constants.VisualStyle.sidebarActiveText : Constants.VisualStyle.sidebarMuted)
                    .fixedSize()
                    .frame(minWidth: 18, alignment: .trailing)
                    .opacity(showsSetContextButton ? 0 : 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(rowBackgroundFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(rowBorderColor, lineWidth: isDropTargeted ? 1 : Constants.Layout.hairline)
        )
        .overlay(alignment: .trailing) {
            if showsSetContextButton, let onSetCurrentContext {
                Button(action: onSetCurrentContext) {
                    Image(systemName: "scope")
                        .font(.icon(.micro, weight: .semibold))
                        .foregroundStyle(highlighted ? Constants.VisualStyle.sidebarActiveText : Constants.VisualStyle.sidebarText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 5)
                .ppHelp("设为快捷面板当前分组")
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }

        if let onDropEntryIds {
            baseRow.dropDestination(for: String.self) { items, _ in
                onDropEntryIds(items)
            } isTargeted: { targeted in
                if isDropTargeted != targeted {
                    isDropTargeted = targeted
                }
            }
        } else {
            baseRow
        }
    }
}

private final class FocusTrackingTextField: NSTextField {
    var onFocusDidBegin: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            onFocusDidBegin?()
        }
        return became
    }
}

private struct QuickJotInputField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let onSubmitNote: () -> Void
    let onSubmitTodo: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusTrackingTextField()
        field.delegate = context.coordinator
        field.onFocusDidBegin = { [weak coordinator = context.coordinator] in
            coordinator?.setFocused(true)
        }
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: PPDesign.TextSize.body.rawValue)
        field.textColor = .labelColor
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("速记，回车保存，按 Option 和回车可存为待办")
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if let trackingField = nsView as? FocusTrackingTextField {
            trackingField.onFocusDidBegin = { [weak coordinator = context.coordinator] in
                coordinator?.setFocused(true)
            }
        }
        context.coordinator.onSubmitNote = onSubmitNote
        context.coordinator.onSubmitTodo = onSubmitTodo
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isFocused: $isFocused, onSubmitNote: onSubmitNote, onSubmitTodo: onSubmitTodo)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        @Binding var text: String
        @Binding var isFocused: Bool
        var onSubmitNote: () -> Void
        var onSubmitTodo: () -> Void

        init(
            text: Binding<String>,
            isFocused: Binding<Bool>,
            onSubmitNote: @escaping () -> Void,
            onSubmitTodo: @escaping () -> Void
        ) {
            self._text = text
            self._isFocused = isFocused
            self.onSubmitNote = onSubmitNote
            self.onSubmitTodo = onSubmitTodo
        }

        func setFocused(_ focused: Bool) {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.isFocused != focused {
                    self.isFocused = focused
                }
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            setFocused(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            setFocused(false)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() {
                return false
            }
            let flags = (NSApp.currentEvent?.modifierFlags ?? []).intersection([.command, .shift, .option, .control])
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)),
                 #selector(NSResponder.insertLineBreak(_:)),
                 #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                if flags == [.option] {
                    onSubmitTodo()
                    return true
                } else if flags.isEmpty {
                    onSubmitNote()
                    return true
                }
                return false
            case #selector(NSResponder.cancelOperation(_:)):
                if !text.isEmpty {
                    text = ""
                    control.stringValue = ""
                } else {
                    control.window?.makeFirstResponder(nil)
                }
                return true
            default:
                return false
            }
        }
    }
}

// MARK: - Date Formatting Helpers (Explicit Time Display)

enum EntryDateFormat {
    static let shortDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static let fullDateTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    static func shortDay(_ date: Date) -> String {
        shortDate.string(from: date)
    }

    static func full(_ date: Date) -> String {
        fullDateTime.string(from: date)
    }
}

// MARK: - Native Entry List Row

private struct EntryListRow: View {
    @Environment(\.appPalette) private var palette
    let entry: Entry
    let preview: EntrySearchPreview
    let density: ListDensity
    let isSelected: Bool
    let projectName: String?
    let onTap: () -> Void
    let onToggleComplete: () -> Void
    let onCopy: () -> Void
    let onTogglePin: () -> Void

    let isHovered = SwiftUI.State(initialValue: false)

    private var rowHeight: CGFloat {
        switch density {
        case .compact: return preview.detail == nil ? 34 : 52
        case .standard: return 52
        case .detailed: return 68
        }
    }

    private var type: Constants.EntryType { Constants.EntryType.resolve(entry.type) }

    private var title: String {
        entry.title.isEmpty ? entry.previewLine : entry.title
    }

    private var rowBackgroundColor: Color {
        if isSelected { return palette.accentDim }
        if isHovered.wrappedValue { return Constants.VisualStyle.surfaceHover }
        return .clear
    }

    var body: some View {
        let summary = density == .compact ? "" : entry.listSummary
        HStack(alignment: .top, spacing: Design.Space.xs) {
            leadingControl
                .padding(.top, density == .compact ? 4 : 3)
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 3) {
                    if let projectName, !isHovered.wrappedValue, density == .compact {
                        // Show the group only when it won't truncate the title.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 0) {
                                titleLine.fixedSize()
                                Spacer(minLength: 12)
                                Text(projectName)
                                    .font(.ui(.micro))
                                    .foregroundStyle(Constants.VisualStyle.textQuaternary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            titleLine
                        }
                    } else {
                        titleLine
                    }
                    if let detail = preview.detail {
                        detail.text
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.textSecondary)
                            .lineLimit(1)
                            .frame(height: 16)
                        if density == .detailed { metadataLine }
                    } else if density != .compact {
                        supportingLines(summary: summary)
                    }
                }
                // 只在显示操作时为两个 26pt 按钮留位，长标题平时可占整行。
                .padding(.trailing, isHovered.wrappedValue ? 2 * Constants.Layout.compactControlHeight + 6 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .fullHitTarget()
            }
            .buttonStyle(.plain)
            .help(rowHelp)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .overlay(alignment: .trailing) {
                if isHovered.wrappedValue {
                    HStack(spacing: 2) {
                        QuietIconButton(systemImage: "doc.on.doc", help: "复制内容", action: onCopy)
                        QuietIconButton(
                            systemImage: entry.isPinned ? "pin.slash" : "pin",
                            tint: entry.isPinned ? palette.accent : Constants.VisualStyle.textSecondary,
                            help: entry.isPinned ? "取消置顶" : "置顶",
                            action: onTogglePin
                        )
                    }
                }
            }
        }
        .padding(.leading, Design.Space.md)
        .padding(.trailing, 12)
        .frame(height: rowHeight)
        .background(rowBackgroundColor)
        .overlay(alignment: .leading) {
            if isSelected {
                Rectangle().fill(palette.accent).frame(width: 3)
            }
        }
        .overlay(alignment: .bottom) {
            if density != .compact && !isSelected {
                Rectangle().fill(Constants.VisualStyle.rowDivider)
                    .frame(height: Constants.Layout.hairline)
                    .padding(.leading, Design.Space.md + 24 + Design.Space.xs)
                    .padding(.trailing, 12)
            }
        }
        .onHover { isHovered.wrappedValue = $0 }
    }

    @ViewBuilder
    private var leadingControl: some View {
        if type == .todo || entry.isCompleted {
            Button(action: onToggleComplete) {
                Image(systemName: entry.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.icon(.base))
                    .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.success : Constants.VisualStyle.textTertiary)
                    .frame(width: 24, height: Constants.Layout.compactControlHeight)
                    .fullHitTarget()
            }
            .buttonStyle(.plain)
            .ppHelp(entry.isCompleted ? "标记为未完成" : "标记为已完成")
        } else {
            Image(systemName: type.symbolName)
                .font(.icon(.base))
                .foregroundStyle(isSelected ? palette.accent : Constants.VisualStyle.textTertiary)
                .frame(width: 24, height: Constants.Layout.compactControlHeight)
                .accessibilityLabel(Text(type.displayName))
        }
    }

    private var titleLine: some View {
        HStack(spacing: Design.Space.xs) {
            (preview.title?.text ?? Text(verbatim: title))
                .font(.ui(density == .compact ? .body : .title, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.textTertiary : Constants.VisualStyle.text)
                .strikethrough(entry.isCompleted)
                .lineLimit(1)
            if entry.isPinned {
                Image(systemName: "pin.fill")
                    .font(.icon(.micro))
                    .foregroundStyle(palette.accent)
                    .accessibilityLabel("已置顶")
            }
        }
        .frame(height: 18)
    }

    @ViewBuilder
    private func supportingLines(summary: String) -> some View {
        // 速记常常只有标题。标准模式直接用分组和时间代替重复的摘要。
        if !summary.isEmpty || density == .detailed {
            HStack(spacing: Design.Space.xs) {
                if density == .standard, let projectName {
                    Text(verbatim: projectName)
                        .frame(maxWidth: 88, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                    Text("·")
                }
                Text(summary.isEmpty ? "\(type.displayName) · 使用 \(entry.useCount) 次" : summary)
                    .strikethrough(entry.isCompleted)
            }
            .font(.ui(.caption))
            .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.textQuaternary : Constants.VisualStyle.textTertiary)
            .lineLimit(1)
            .frame(height: 16)
        }
        if density == .detailed || summary.isEmpty {
            metadataLine
        }
    }

    private var metadataLine: some View {
        HStack(spacing: Design.Space.md) {
            Text(projectName ?? type.displayName)
            if !entry.tags.isEmpty {
                Text(entry.tags.prefix(3).map { "#\($0)" }.joined(separator: "  "))
            }
            Spacer(minLength: 0)
            Text(entry.lastUsedAt.map { PPRelativeTimeFormatter.relativeString(from: $0) }
                ?? EntryDateFormat.shortDay(entry.createdAt))
                .monospacedDigit()
                .fixedSize()
        }
        .font(.ui(.micro))
        .foregroundStyle(Constants.VisualStyle.textQuaternary)
        .lineLimit(1)
        .frame(height: 14)
    }

    private var rowHelp: String {
        let context = projectName ?? entry.lastUsedAt.map { "上次使用 \(EntryDateFormat.full($0))" }
            ?? "创建于 \(EntryDateFormat.full(entry.createdAt))"
        return "\(title) · \(context)"
    }
}

// MARK: - Column 3: Native Detail, Explicit Time Bar, Direct Inline Editor & Version History

private struct PreviewPane: View {
    @Environment(\.appPalette) private var palette
    @ObservedObject var viewModel: MainWindowViewModel
    @ObservedObject var inlineSession: InlineEditorSession

    var body: some View {
        if let entry = viewModel.selectedEntry {
            GeometryReader { geometry in
                detailContent(for: entry, inset: min(24, max(16, geometry.size.width * 0.04)))
            }
            .onAppear {
                viewModel.syncInlineDraft(with: entry)
            }
            .onChange(of: entry) { _, newValue in
                viewModel.syncInlineDraft(with: newValue)
            }
        } else {
            emptyState
        }
    }

    private var emptyState: some View {
        VStack(spacing: Design.Space.xl) {
            Image(systemName: "square.and.pencil")
                .font(.icon(.hero, weight: .light))
                .foregroundStyle(Constants.VisualStyle.textQuaternary)
                .accessibilityHidden(true)
            Text("新建词条，或从参考词库中选取")
                .font(.ui(.title, weight: .medium))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
            HStack(spacing: Design.Space.md) {
                PPActionButton("新建词条", shortcut: "⌘N", variant: .primary, size: .regular) {
                    viewModel.startCreateEntry()
                }
                PPActionButton("参考词库", shortcut: "⇧⌘N", variant: .secondary, size: .regular) {
                    viewModel.openReferenceWindow()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 归属与类型。宽度不够时先收起图标，最后才截断分组名。
    private func detailBreadcrumb(for entry: Entry, kind currentKind: Constants.EntryType, showsIcons: Bool) -> some View {
        HStack(spacing: 2) {
            inlineProjectMenu(for: entry, showsIcon: showsIcons)
                .help("移动分组，当前为「\(viewModel.projectName(for: inlineSession.projectId))」")

            Text("/")
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textQuaternary)
                .accessibilityHidden(true)

            Menu {
                ForEach(Constants.EntryType.allCases, id: \.rawValue) { kind in
                    Button {
                        viewModel.updateEntryType(entry, toType: kind.rawValue)
                    } label: {
                        Label(kind.displayName, systemImage: kind.symbolName)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    if showsIcons {
                        Image(systemName: currentKind.symbolName)
                            .font(.icon(.small))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                    }
                    Text(currentKind.displayName)
                        .font(.ui(.caption, weight: .medium))
                        .foregroundStyle(Constants.VisualStyle.text)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.icon(.nano, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                }
                .padding(.horizontal, 6)
                .frame(height: Constants.Layout.compactControlHeight)
                .hoverHighlight(cornerRadius: 6)
                .roundedHitTarget(cornerRadius: 6)
            }
            .ppMenu()
            .help("词条类型")
        }
    }

    private func inlineProjectMenu(for entry: Entry, showsIcon: Bool) -> some View {
        Menu {
            ForEach(viewModel.projects.filter { !$0.isArchived || $0.id == inlineSession.projectId }) { project in
                Button {
                    viewModel.updateEntryProject(entry, toProjectId: project.id)
                } label: {
                    Label(project.name, systemImage: project.effectiveIconName)
                }
            }
        } label: {
            HStack(spacing: 5) {
                if showsIcon {
                    Image(systemName: "folder")
                        .font(.icon(.small))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                }
                Text(viewModel.projectName(for: inlineSession.projectId))
                    .font(.ui(.caption, weight: .medium))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.icon(.nano, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }
            .padding(.horizontal, 6)
            .frame(height: Constants.Layout.compactControlHeight)
            .hoverHighlight(cornerRadius: 6)
            .roundedHitTarget(cornerRadius: 6)
        }
        .menuStyle(.button)
        .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 6))
        .menuIndicator(.hidden)
    }

    /// 勾选框只对待办类内容有意义；其他类型改放进「更多」菜单，不在工具条上占位。
    private func supportsCompletion(_ entry: Entry, kind: Constants.EntryType) -> Bool {
        kind == .todo || kind == .note || inlineSession.isCompleted || entry.projectId == viewModel.inboxProject?.id
    }

    private func detailToolbar(for entry: Entry, kind currentKind: Constants.EntryType) -> some View {
        HStack(spacing: Design.Space.xxs) {
            ViewThatFits(in: .horizontal) {
                detailBreadcrumb(for: entry, kind: currentKind, showsIcons: true).fixedSize()
                detailBreadcrumb(for: entry, kind: currentKind, showsIcons: false).fixedSize()
                detailBreadcrumb(for: entry, kind: currentKind, showsIcons: false)
            }
            .layoutPriority(1)

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                if supportsCompletion(entry, kind: currentKind) {
                    QuietIconButton(
                        systemImage: inlineSession.isCompleted ? "checkmark.circle.fill" : "circle",
                        tint: inlineSession.isCompleted ? Constants.VisualStyle.success : Constants.VisualStyle.textSecondary,
                        help: inlineSession.isCompleted ? "标记为未完成" : "标记为已完成"
                    ) {
                        viewModel.toggleEntryCompleted(entry)
                    }
                }

                QuietIconButton(
                    systemImage: inlineSession.isPinned ? "pin.fill" : "pin",
                    tint: inlineSession.isPinned ? palette.accent : Constants.VisualStyle.textSecondary,
                    help: inlineSession.isPinned ? "取消置顶" : "置顶此词条"
                ) {
                    viewModel.togglePin(entry)
                }

                Menu {
                    if !supportsCompletion(entry, kind: currentKind) {
                        Button("标记为已完成") {
                            viewModel.toggleEntryCompleted(entry)
                        }
                        Divider()
                    }

                    let cloneTargets = viewModel.targetProjects(excluding: entry.projectId)
                    Menu("克隆到…") {
                        let inboxTargets = cloneTargets.filter { $0.groupKind == .inbox }
                        let categoryTargets = cloneTargets.filter { $0.groupKind == .category }
                        let projectTargets = cloneTargets.filter { $0.groupKind == .project }

                        if !inboxTargets.isEmpty {
                            Section("速记与待办") {
                                ForEach(inboxTargets) { target in
                                    Button(target.name) {
                                        viewModel.cloneEntry(entry, toProjectId: target.id)
                                    }
                                }
                            }
                        }
                        if !projectTargets.isEmpty {
                            Section("项目") {
                                ForEach(projectTargets) { target in
                                    Button(target.name) {
                                        viewModel.cloneEntry(entry, toProjectId: target.id)
                                    }
                                }
                            }
                        }
                        if !categoryTargets.isEmpty {
                            Section("常用类型") {
                                ForEach(categoryTargets) { target in
                                    Button(target.name) {
                                        viewModel.cloneEntry(entry, toProjectId: target.id)
                                    }
                                }
                            }
                        }
                    }
                    .disabled(cloneTargets.isEmpty)

                    Button("在弹窗中编辑…") {
                        viewModel.startEditEntry(entry)
                    }

                    Divider()

                    Button("删除此词条", role: .destructive) {
                        viewModel.requestDeleteEntry(entry)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.icon(.base))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                        .frame(width: Constants.Layout.compactControlHeight, height: Constants.Layout.compactControlHeight)
                        .hoverHighlight(cornerRadius: 6)
                        .roundedHitTarget(cornerRadius: 6)
                }
                .ppMenu()
                .ppHelp("更多操作（克隆、删除）")

                PPActionButton("复制", systemImage: "doc.on.doc", variant: .primary, size: .regular) {
                    viewModel.copyEntryContent(entry)
                }
                .fixedSize()
                .padding(.leading, Design.Space.xs)
                .help("复制词条内容 (⇧⌘C)")
            }
            .fixedSize()
            .layoutPriority(2)
        }
    }

    private func historyButton(for entry: Entry) -> some View {
        let versionLabel = viewModel.selectedEntryVersions.first.map { "历史 v\($0.versionNumber)" } ?? "版本历史"
        return Button {
            viewModel.isShowingVersionPopover.toggle()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.icon(.small))
                Text(versionLabel)
                    .font(.ui(.caption, weight: .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(Constants.VisualStyle.textSecondary)
            .padding(.horizontal, 6)
            .frame(height: Constants.Layout.compactControlHeight)
            .hoverHighlight(cornerRadius: 6)
            .roundedHitTarget(cornerRadius: 6)
        }
        .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 6))
        .fixedSize()
        .ppHelp("版本历史（共 \(viewModel.selectedEntryVersions.count) 个版本）")
        .popover(isPresented: $viewModel.isShowingVersionPopover, arrowEdge: .top) {
            VersionHistoryPopover(
                versions: viewModel.selectedEntryVersions,
                currentTitle: entry.title,
                currentContent: entry.content,
                onCopyVersion: { version in
                    NSPasteboard.general.clearContents()
                    viewModel.bannerMessage = NSPasteboard.general.setString(version.content, forType: .string)
                        ? "已复制 v\(version.versionNumber) 内容"
                        : "无法写入剪贴板，请重试。"
                },
                onRestoreVersion: { version in
                    viewModel.restoreEntryVersion(version)
                    viewModel.isShowingVersionPopover = false
                }
            )
        }
    }

    private func detailContent(for entry: Entry, inset: CGFloat) -> some View {
        let isDirty = viewModel.hasUnsavedInlineChanges(for: entry)
        let currentKind = Constants.EntryType.resolve(inlineSession.type)

        return VStack(alignment: .leading, spacing: 0) {
            detailToolbar(for: entry, kind: currentKind)
                .padding(.leading, inset - 6)
                .padding(.trailing, inset)
                .frame(height: 46)

            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)

            // Inline Editable Title & Tags
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                TextField("标题", text: $inlineSession.title, prompt: Text("标题（留空取首行）"), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.ui(.display, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .lineLimit(1...3)
                    .frame(minHeight: 32)

                HStack(spacing: 6) {
                    Image(systemName: "tag")
                        .font(.icon(.small))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .accessibilityHidden(true)
                    TextField("标签", text: $inlineSession.tagsText, prompt: Text("添加标签，用逗号分隔"))
                        .textFieldStyle(.plain)
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                        .help("多个标签用逗号分隔，单个标签不超过 10 字")
                }
            }
            .padding(.horizontal, inset)
            .padding(.top, 16)
            .padding(.bottom, Design.Space.md)

            // NSTextView 留出 5pt 的行首内边距，抵消后正文和标题对齐。
            TextEditor(text: $inlineSession.content)
                .font(.ui(.heading, mono: currentKind == .code))
                .foregroundStyle(Constants.VisualStyle.text)
                .lineSpacing(currentKind == .code ? 3 : 6)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("词条正文")
                .padding(.horizontal, inset - 5)
                .padding(.vertical, Design.Space.xs)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Constants.VisualStyle.surfaceRaised)
                // 每个词条用独立的编辑器，否则切换后按 ⌘Z 会把上一条的文字撤销进当前词条。
                .id(entry.id)

            detailStatusBar(for: entry, isDirty: isDirty)
        }
    }

    /// 窄窗口下先舍弃创建日期，再舍弃其余时间，字数和保存状态始终可见。
    private func detailStatusBar(for entry: Entry, isDirty: Bool) -> some View {
        let count = "\(inlineSession.content.count) 字"
        let modified = "修改于 \(EntryDateFormat.shortDay(entry.updatedAt))"
        let usage = entry.lastUsedAt != nil
            ? "\(PPRelativeTimeFormatter.relativeString(from: entry.lastUsedAt))使用，共 \(entry.useCount) 次"
            : "未使用"
        let hasSource = !(entry.sourceEntryId ?? "").isEmpty

        return HStack(spacing: Design.Space.md) {
            ViewThatFits(in: .horizontal) {
                statusItems(
                    [count, "创建于 \(EntryDateFormat.shortDay(entry.createdAt))", modified, usage]
                        + (hasSource ? ["来自常用类型"] : [])
                )
                statusItems([count, modified, usage])
                statusItems([count, usage])
                statusItems([count])
            }

            Spacer(minLength: 0)

            autoSaveStatusView(for: entry, isDirty: isDirty)
                .fixedSize()
            historyButton(for: entry)
        }
        .font(.ui(.micro))
        .monospacedDigit()
        .foregroundStyle(Constants.VisualStyle.textTertiary)
        .padding(.horizontal, Constants.Layout.sectionInset)
        // The other columns put their separator outside the footer.
        .frame(height: LibraryView.defaultGroupFooterHeight + Constants.Layout.hairline)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)
        }
    }

    private func statusItems(_ items: [String]) -> some View {
        HStack(spacing: Design.Space.lg) {
            ForEach(items, id: \.self) { item in
                Text(item)
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private func autoSaveStatusView(for entry: Entry, isDirty: Bool) -> some View {
        switch inlineSession.saveState {
        case .saving:
            HStack(spacing: 4) {
                Circle()
                    .fill(palette.accent)
                    .frame(width: 5, height: 5)
                Text("保存中…")
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
            }
        case .pending:
            Button {
                _ = viewModel.commitInlineChanges(for: entry)
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Constants.VisualStyle.warn)
                        .frame(width: 5, height: 5)
                    Text("待保存 (⌘S)")
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .help("点击或按 ⌘S 立即保存")
        case .failed:
            Button {
                _ = viewModel.commitInlineChanges(for: entry)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.icon(.micro))
                    Text("保存失败，点击重试")
                }
                .foregroundStyle(Constants.VisualStyle.danger)
            }
            .buttonStyle(.plain)
            .help("修改仍保留在编辑区，点击或按 ⌘S 重试")
        case .invalid:
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.circle")
                    .font(.icon(.micro))
                Text("内容不能为空")
            }
            .foregroundStyle(Constants.VisualStyle.warn)
        case .saved:
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle")
                    .font(.icon(.micro))
                Text("已自动保存")
            }
            .foregroundStyle(Constants.VisualStyle.textTertiary)
        case .idle:
            if isDirty {
                Button {
                    _ = viewModel.commitInlineChanges(for: entry)
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Constants.VisualStyle.warn)
                            .frame(width: 5, height: 5)
                        Text("待保存 (⌘S)")
                            .foregroundStyle(Constants.VisualStyle.textSecondary)
                    }
                }
                .buttonStyle(.plain)
                .help("点击或按 ⌘S 立即保存")
            }
        }
    }
}

// MARK: - Version History Popover

private struct VersionHistoryPopover: View {
    @Environment(\.appPalette) private var palette
    let versions: [EntryVersion]
    let currentTitle: String
    let currentContent: String
    let onCopyVersion: (EntryVersion) -> Void
    let onRestoreVersion: (EntryVersion) -> Void
    let expandedVersion = SwiftUI.State<String?>(initialValue: nil)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("版本历史", systemImage: "clock.arrow.circlepath")
                    .font(.ui(.title, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.text)
                Spacer()
                Text("\(versions.count) 个版本")
                    .font(.ui(.caption))
                    .monospacedDigit()
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
            }
            .padding(12)

            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)

            if versions.isEmpty {
                Text("暂无历史版本")
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 100)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(versions) { version in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("v\(version.versionNumber)")
                                        .font(.ui(.body, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(palette.accent)
                                    Text(EntryDateFormat.full(version.createdAt))
                                        .font(.ui(.caption))
                                        .monospacedDigit()
                                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                                    if let note = version.changeNote, !note.isEmpty {
                                        Text("· \(note)")
                                            .font(.ui(.caption))
                                            .foregroundStyle(Constants.VisualStyle.textSecondary)
                                    }
                                    Spacer()
                                    Text("\(version.content.count) 字")
                                        .font(.ui(.micro))
                                        .monospacedDigit()
                                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                                }

                                Text(version.title)
                                    .font(.ui(.body, weight: .medium))
                                    .foregroundStyle(Constants.VisualStyle.text)
                                    .lineLimit(1)

                                let expanded = expandedVersion.wrappedValue == version.id
                                Text(expanded ? version.content : Entry.makePreviewLine(from: version.content))
                                    .font(.ui(.body))
                                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                                    .lineSpacing(3)
                                    .lineLimit(expanded ? nil : 3)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                HStack {
                                    PPActionButton(expanded ? "收起" : "查看全文", variant: .ghost) {
                                        expandedVersion.wrappedValue = expanded ? nil : version.id
                                    }
                                    Spacer()
                                    PPActionButton("复制", variant: .secondary, size: .compact) {
                                        onCopyVersion(version)
                                    }

                                    if version.content != currentContent || version.title != currentTitle {
                                        PPActionButton("恢复此版本", variant: .primary, size: .compact) {
                                            onRestoreVersion(version)
                                        }
                                    } else {
                                        Text("当前版本")
                                            .font(.ui(.micro))
                                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                                    }
                                }
                            }
                            .padding(Design.Space.xl)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(Constants.VisualStyle.divider)
                                    .frame(height: Constants.Layout.hairline)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 420, height: 390)
        .background(Constants.VisualStyle.surfaceRaised)
    }
}

private extension ClosedRange where Bound == CGFloat {
    func limited(to width: CGFloat) -> Self {
        lowerBound...Swift.max(lowerBound, Swift.min(width, upperBound))
    }
}

private struct ResizableColumnDivider: View {
    @Environment(\.appPalette) private var palette
    @Binding var width: CGFloat
    private let dragStartWidth = SwiftUI.State<CGFloat?>(initialValue: nil)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let range: ClosedRange<CGFloat>
    let defaultWidth: CGFloat

    private var _isHovered = SwiftUI.State(initialValue: false)
    private var _isDragging = SwiftUI.State(initialValue: false)

    init(
        width: Binding<CGFloat>,
        range: ClosedRange<CGFloat>,
        defaultWidth: CGFloat
    ) {
        self._width = width
        self.range = range
        self.defaultWidth = defaultWidth
    }

    private var isHovered: Bool {
        get { _isHovered.wrappedValue }
        nonmutating set { _isHovered.wrappedValue = newValue }
    }

    private var isDragging: Bool {
        get { _isDragging.wrappedValue }
        nonmutating set { _isDragging.wrappedValue = newValue }
    }

    var body: some View {
        // 布局上只占一根发丝线，9pt 的拖动热区浮在两侧列上面；
        // 以前热区直接占 7pt 宽，两边底色不同，会露出一条缝。
        Rectangle()
            .fill(Constants.VisualStyle.divider)
            .frame(width: Constants.Layout.hairline)
            .frame(maxHeight: .infinity)
            .overlay { dragHandle }
    }

    private var dragHandle: some View {
        Rectangle()
            .fill(isDragging || isHovered ? palette.accentBorder : Color.clear)
            .frame(width: 2)
            .frame(width: 9)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
        }
        .onDisappear {
            if isHovered {
                isHovered = false
                NSCursor.pop()
            }
        }
        .onTapGesture(count: 2) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                width = defaultWidth
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth.wrappedValue == nil {
                        dragStartWidth.wrappedValue = min(width, range.upperBound)
                    }
                    isDragging = true
                    let base = dragStartWidth.wrappedValue ?? width
                    let next = min(max(base + value.translation.width, range.lowerBound), range.upperBound)
                    if abs(next - width) >= 0.5 {
                        width = next
                    }
                }
                .onEnded { _ in
                    dragStartWidth.wrappedValue = nil
                    isDragging = false
                }
        )
    }
}
