import AppKit
import SwiftUI

struct LibraryView: View {
    @ObservedObject var viewModel: MainWindowViewModel
    @FocusState private var isEntrySearchFocused: Bool
    private var isQuickJotFocusedState = SwiftUI.State<Bool>(initialValue: false)
    private var sidebarWidthState = SwiftUI.State<CGFloat>(
        initialValue: LibraryView.storedWidth(forKey: LibraryView.sidebarWidthKey, range: 168...272, fallback: 204)
    )
    private var entriesWidthState = SwiftUI.State<CGFloat>(
        initialValue: LibraryView.storedWidth(forKey: LibraryView.entriesWidthKey, range: 280...440, fallback: 332)
    )
    private var sidebarDragStartState = SwiftUI.State<CGFloat?>(initialValue: nil)
    private var entriesDragStartState = SwiftUI.State<CGFloat?>(initialValue: nil)

    private static let sidebarWidthKey = "libraryColumnWidth.sidebar"
    private static let entriesWidthKey = "libraryColumnWidth.entries"

    private static func storedWidth(forKey key: String, range: ClosedRange<CGFloat>, fallback: CGFloat) -> CGFloat {
        let stored = CGFloat(UserDefaults.standard.double(forKey: key))
        return stored > 0 ? min(max(stored, range.lowerBound), range.upperBound) : fallback
    }

    init(viewModel: MainWindowViewModel) {
        self.viewModel = viewModel
    }

    private var isQuickJotFocused: Bool {
        get { isQuickJotFocusedState.wrappedValue }
        nonmutating set { isQuickJotFocusedState.wrappedValue = newValue }
    }

    private var sidebarWidth: CGFloat {
        get { sidebarWidthState.wrappedValue }
        nonmutating set { sidebarWidthState.wrappedValue = newValue }
    }

    private var entriesWidth: CGFloat {
        get { entriesWidthState.wrappedValue }
        nonmutating set { entriesWidthState.wrappedValue = newValue }
    }

    var body: some View {
        HStack(spacing: 0) {
            projectsColumn
                .frame(width: sidebarWidth)
                .background(
                    ZStack {
                        VisualEffectMaterialView(
                            material: .sidebar,
                            blendingMode: .withinWindow,
                            state: .followsWindowActiveState
                        )
                        Constants.VisualStyle.sidebar.opacity(0.65)
                    }
                )

            ResizableColumnDivider(
                width: sidebarWidthState.projectedValue,
                dragStartWidth: sidebarDragStartState.projectedValue,
                range: 168...272,
                defaultWidth: 204
            )
            .zIndex(1)

            entriesColumn
                .frame(width: entriesWidth)
                .background(Constants.VisualStyle.surface)

            ResizableColumnDivider(
                width: entriesWidthState.projectedValue,
                dragStartWidth: entriesDragStartState.projectedValue,
                range: 280...440,
                defaultWidth: 332
            )
            .zIndex(1)

            PreviewPane(viewModel: viewModel, inlineSession: viewModel.inlineSession)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Constants.VisualStyle.surfaceRaised)
        }
        .onChange(of: sidebarWidth) { _, width in
            UserDefaults.standard.set(Double(width), forKey: Self.sidebarWidthKey)
        }
        .onChange(of: entriesWidth) { _, width in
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
            Text("只清理当前搜索和筛选范围内的已完成记录。30 天内可在「设置 → 云端同步 → 高级操作」中恢复。")
        }
    }

    private var horizontalDivider: some View {
        Rectangle()
            .fill(Constants.VisualStyle.divider)
            .frame(height: Constants.Layout.hairline)
    }

    // MARK: - Column 1: Native macOS Sidebar (Inbox / Categories / Projects / Archived)

    private var projectsColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.xl) {
                // Section 1: 全部与速记
                VStack(alignment: .leading, spacing: 2) {
                    SidebarGroupRow(
                        title: "全部内容",
                        systemImage: "tray.2",
                        count: viewModel.totalEntryCount,
                        isSelected: viewModel.selectedProjectId == MainWindowViewModel.allProjectsSelection,
                        isCurrentContext: false,
                        badgeText: nil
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
                            badgeText: nil,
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
                            Button("设为快捷面板当前上下文") {
                                viewModel.selectedProjectId = inbox.id
                                viewModel.setCurrentProjectToSelected()
                            }
                            Button("新建待办或笔记") {
                                viewModel.selectedProjectId = inbox.id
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
                            badgeText: nil,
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
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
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
                                badgeText: nil,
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
                            withAnimation(.easeInOut(duration: 0.15)) {
                                viewModel.isArchivedSectionExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("已归档 \(viewModel.archivedProjects.count)")
                                    .font(.ui(.micro, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                                Spacer()
                                Image(systemName: viewModel.isArchivedSectionExpanded ? "chevron.down" : "chevron.right")
                                    .font(.icon(.micro, weight: .semibold))
                                    .foregroundStyle(Constants.VisualStyle.textTertiary)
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
                                        isCurrentContext: false,
                                        badgeText: nil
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
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func projectContextMenu(for project: Project) -> some View {
        if !project.isArchived {
            Button("设为快捷面板当前上下文") {
                viewModel.selectedProjectId = project.id
                viewModel.setCurrentProjectToSelected()
            }
            .disabled(project.id == viewModel.currentProjectId)
        }

        Button("打开参考窗口 (⌘⇧N)") {
            viewModel.selectedProjectId = project.id
            viewModel.openReferenceWindow()
        }

        Divider()

        Button("重命名…") {
            viewModel.selectedProjectId = project.id
            viewModel.startRenameSelectedProject()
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
            VStack(alignment: .leading, spacing: Design.Space.md) {
                HStack(spacing: Design.Space.md) {
                    searchBar
                    createSplitButton
                }
                quickJotBar
            }
            .padding(.horizontal, Design.Space.lg)
            .padding(.top, Design.Space.lg)
            .padding(.bottom, Design.Space.xs)

            filterRow
            horizontalDivider

            entriesList
        }
    }

    private var quickJotBar: some View {
        let isJotEmpty = viewModel.quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isQuickJotExpanded = !isJotEmpty || isQuickJotFocused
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
                    .foregroundStyle(viewModel.quickCaptureAsTodo ? Constants.VisualStyle.warn : Constants.VisualStyle.accent)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(viewModel.quickCaptureAsTodo ? Constants.VisualStyle.warnDim : Constants.VisualStyle.accentDim)
                    )
                }
                .buttonStyle(.plain)
                .help("点击切换回车默认保存类型（便签 / 待办）")

                ZStack(alignment: .leading) {
                    if viewModel.quickCaptureText.isEmpty {
                        Text(
                            viewModel.quickCaptureAsTodo
                                ? "记待办，回车即存，支持 #标签"
                                : "记便签，回车即存，⌥↩ 存为待办"
                        )
                        .font(.ui(.body))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                    }

                    QuickJotInputField(
                        text: $viewModel.quickCaptureText,
                        isFocused: isQuickJotFocusedState.projectedValue,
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
                        .help("点击切换速记落盘位置（当前分组 / 速记与待办）")
                    } else {
                        Text("存到 \(viewModel.quickCaptureDestinationName)")
                            .font(.ui(.caption))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if isJotEmpty {
                        PPActionButton("剪贴板待办", variant: .ghost) {
                            _ = viewModel.quickJotFromClipboard(type: .todo)
                        }
                        .fixedSize()
                        .help("将系统剪贴板文本一键存为待办事项")

                        PPActionButton("剪贴板便签", variant: .ghost) {
                            _ = viewModel.quickJotFromClipboard(type: .note)
                        }
                        .fixedSize()
                        .help("将系统剪贴板文本一键存为便签")
                    } else {
                        PPActionButton(
                            "存待办",
                            shortcut: viewModel.quickCaptureAsTodo ? "↩" : "⌥↩",
                            variant: viewModel.quickCaptureAsTodo ? .softWarn : .ghost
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
        .padding(.vertical, isQuickJotExpanded ? 6 : 0)
        .frame(minHeight: Constants.Layout.regularControlHeight)
        .focusableInputSurface(isFocused: isQuickJotExpanded, cornerRadius: 6)
        .animation(.easeInOut(duration: 0.14), value: isQuickJotExpanded)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.icon(.small))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
            TextField("搜索标题、内容或 #标签", text: $viewModel.entrySearchText, prompt: Text("搜索标题、内容或 #标签"))
                .textFieldStyle(.plain)
                .font(.ui(.body))
                .foregroundStyle(Constants.VisualStyle.text)
                .focused($isEntrySearchFocused)
            if viewModel.entrySearchText.isEmpty {
                KbdLabel(text: "⌘F")
            } else {
                Button {
                    viewModel.entrySearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.icon(.small))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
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
                .fill(Color.white.opacity(0.28))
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
        .foregroundStyle(.white)
        .background(Constants.VisualStyle.accentSolid)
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

        let targetId = viewModel.selectedProjectId == MainWindowViewModel.allProjectsSelection
            ? viewModel.currentProjectId
            : viewModel.selectedProjectId

        Button {
            viewModel.createQuickEntryFromClipboard(intoProjectId: targetId, type: .prompt)
        } label: {
            Label("从剪贴板直接存为提示词", systemImage: "doc.on.clipboard")
        }

        if let inbox = viewModel.inboxProject {
            Button {
                viewModel.createQuickEntryFromClipboard(intoProjectId: inbox.id, type: .todo)
            } label: {
                Label("从剪贴板存为待办事项", systemImage: "checklist")
            }
            Button {
                viewModel.createQuickEntryFromClipboard(intoProjectId: inbox.id, type: .note)
            } label: {
                Label("从剪贴板存为临时记录", systemImage: "note.text")
            }
        }
    }

    /// 筛选、条数、排序与已完成项的显示都收在这一行。
    private var filterRow: some View {
        HStack(spacing: Design.Space.xs) {
            filterChips
                .frame(maxWidth: .infinity, alignment: .leading)

            if viewModel.displayedEntries.count != viewModel.entries.count {
                Text("\(viewModel.displayedEntries.count) 条")
                    .font(.ui(.micro))
                    .monospacedDigit()
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                    .fixedSize()
            }

            viewOptionsMenu
        }
        .padding(.trailing, Design.Space.md)
        .frame(height: 38)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                FilterChip(
                    label: "全部",
                    count: viewModel.entries.count,
                    isActive: viewModel.entryKindFilter == nil && viewModel.entryTagFilter == nil
                ) {
                    viewModel.clearEntryFilters()
                }
                if viewModel.availableEntryKinds.isEmpty == false {
                    Rectangle()
                        .fill(Constants.VisualStyle.divider)
                        .frame(width: Constants.Layout.hairline, height: 12)
                        .padding(.horizontal, 2)
                    ForEach(viewModel.availableEntryKinds, id: \.rawValue) { kind in
                        FilterChip(
                            label: kind.displayName,
                            systemImage: kind.symbolName,
                            count: viewModel.entryCount(forKind: kind),
                            isActive: viewModel.entryKindFilter == kind.rawValue
                        ) {
                            viewModel.toggleEntryKindFilter(kind)
                        }
                    }
                }
                if viewModel.topTags.isEmpty == false {
                    Rectangle()
                        .fill(Constants.VisualStyle.divider)
                        .frame(width: Constants.Layout.hairline, height: 12)
                        .padding(.horizontal, 2)
                    ForEach(viewModel.topTags) { facet in
                        FilterChip(
                            label: "#\(facet.tag)",
                            count: facet.count,
                            isActive: viewModel.entryTagFilter == facet.tag
                        ) {
                            viewModel.toggleEntryTagFilter(facet.tag)
                        }
                    }
                }
            }
            .padding(.leading, Design.Space.lg)
            .padding(.trailing, 20)
        }
        // 右侧渐隐，提示还能横向滚动，而不是把标签从中间切断。
        .mask(
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 20)
            }
        )
    }

    private var showsCompletedControls: Bool {
        viewModel.completedEntryCount > 0 || viewModel.selectedProjectId == viewModel.inboxProject?.id
    }

    private var viewOptionsMenu: some View {
        Menu {
            Picker("排序", selection: $viewModel.entrySortMode) {
                ForEach(MainWindowViewModel.EntrySortMode.allCases) { mode in
                    Text(mode.title).tag(mode)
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
                let clearableCount = viewModel.clearableCompletedEntryIds.count
                if clearableCount > 0 {
                    Button(role: .destructive) {
                        viewModel.requestClearCompletedEntries()
                    } label: {
                        Label("清理已完成 (\(clearableCount))…", systemImage: "trash")
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.icon(.small))
                .foregroundStyle(
                    viewModel.hideCompletedEntries ? Constants.VisualStyle.accent : Constants.VisualStyle.textSecondary
                )
                .frame(width: Constants.Layout.compactControlHeight, height: Constants.Layout.compactControlHeight)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(viewModel.hideCompletedEntries ? Constants.VisualStyle.accentDim : Color.clear)
                )
                .hoverHighlight(cornerRadius: 6, isEnabled: !viewModel.hideCompletedEntries)
        }
        .ppMenu()
        .ppHelp(
            "排序与显示（当前\(viewModel.entrySortMode.title)\(viewModel.hideCompletedEntries ? "，已隐藏完成项" : "")）"
        )
    }

    private var entriesList: some View {
        let selectedEntryId = viewModel.selectedEntry?.id
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    if viewModel.displayedEntries.isEmpty {
                        emptyState
                    } else {
                        ForEach(viewModel.displayedEntries) { entry in
                            EntryListRow(
                                entry: entry,
                                isSelected: entry.id == selectedEntryId,
                                projectName: viewModel.selectedProjectId == MainWindowViewModel.allProjectsSelection
                                    ? viewModel.projectName(forEntry: entry)
                                    : nil,
                                isInboxContext: entry.projectId == viewModel.inboxProject?.id,
                                showsTypeBadge: viewModel.entryKindFilter == nil,
                                onTap: {
                                    viewModel.selectedEntryId = entry.id
                                },
                                onToggleComplete: {
                                    viewModel.toggleEntryCompleted(entry)
                                },
                                onCopy: {
                                    viewModel.selectedEntryId = entry.id
                                    viewModel.copyEntryContent(entry)
                                },
                                onTogglePin: {
                                    viewModel.togglePin(entry)
                                }
                            )
                            .draggable(entry.id)
                            .contextMenu {
                                Button("复制内容 (⇧⌘C)") {
                                    viewModel.selectedEntryId = entry.id
                                    viewModel.copyEntryContent(entry)
                                }
                                Button("编辑词条 (⌘E)") {
                                    viewModel.selectedEntryId = entry.id
                                    viewModel.startEditEntry(entry)
                                }
                                Button(entry.isCompleted ? "标记为未完成" : "标记为已完成") {
                                    viewModel.toggleEntryCompleted(entry)
                                }
                                Button(entry.isPinned ? "取消置顶" : "置顶") {
                                    viewModel.togglePin(entry)
                                }
                                Menu("移动到项目…") {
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
                .padding(.horizontal, Design.Space.sm)
                .padding(.vertical, Design.Space.sm)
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
        VStack(spacing: Design.Space.xl) {
            Image(systemName: hasActiveFilters ? "magnifyingglass" : "tray")
                .font(.icon(.hero, weight: .light))
                .foregroundStyle(Constants.VisualStyle.textQuaternary)
                .accessibilityHidden(true)

            VStack(spacing: Design.Space.xs) {
                Text(hasActiveFilters ? "没有找到匹配的内容" : "这个分组还没有内容")
                    .font(.ui(.title, weight: .medium))
                    .foregroundStyle(Constants.VisualStyle.text)
                Text(hasActiveFilters ? "换个关键词，或清空筛选条件" : "新建一条，或在上方速记栏直接输入")
                    .font(.ui(.caption))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
            }
            .multilineTextAlignment(.center)

            HStack(spacing: Design.Space.sm) {
                if hasActiveFilters {
                    PPActionButton("清空筛选", variant: .soft) {
                        viewModel.entrySearchText = ""
                        viewModel.clearEntryFilters()
                    }
                }
                PPActionButton("新建词条", shortcut: "⌘N", variant: hasActiveFilters ? .secondary : .primary) {
                    viewModel.startCreateEntry()
                }
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }
}

// MARK: - Sidebar Subviews

private struct SidebarSectionHeader: View {
    let title: String
    let onAdd: (() -> Void)?

    var body: some View {
        HStack {
            Text(title)
                .font(.ui(.micro, weight: .semibold))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let onAdd {
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .font(.icon(.small, weight: .medium))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                        .frame(width: 22, height: 22)
                        .hoverHighlight(cornerRadius: 5)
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
    let title: String
    let systemImage: String
    let count: Int
    let isSelected: Bool
    let isCurrentContext: Bool
    let badgeText: String?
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
        badgeText: String?,
        onSetCurrentContext: (() -> Void)? = nil,
        onDropEntryIds: (([String]) -> Bool)? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.count = count
        self.isSelected = isSelected
        self.isCurrentContext = isCurrentContext
        self.badgeText = badgeText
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

    private var rowBackgroundFill: Color {
        if isDropTargeted {
            return Constants.VisualStyle.accentDim
        }
        if isSelected {
            return Constants.VisualStyle.accentDim
        }
        if isHovered {
            return Constants.VisualStyle.surfaceHover
        }
        return Color.clear
    }

    private var rowBorderColor: Color {
        if isDropTargeted {
            return Constants.VisualStyle.accent
        }
        return Color.clear
    }

    var body: some View {
        let baseRow = Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.icon(.base))
                    .foregroundStyle(isSelected ? Constants.VisualStyle.accent : Constants.VisualStyle.textSecondary)
                    .frame(width: 16)

                Text(title)
                    .font(.ui(.body, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .lineLimit(1)
                    .layoutPriority(1)

                Spacer(minLength: 0)

                if isCurrentContext {
                    // Same `scope` glyph as the header's 当前面板 pill and the hover
                    // "设为当前" button, so the three read as one concept. A text badge
                    // cost ~28pt and truncated ordinary project names in a 196pt sidebar.
                    Image(systemName: "scope")
                        .font(.icon(.micro, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.accent)
                        .help("快捷面板当前分组")
                } else if let badgeText {
                    Text(badgeText)
                        .font(.ui(.micro))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Constants.VisualStyle.tintSubtle)
                        )
                        .opacity(showsSetContextButton ? 0 : 1)
                }

                Text("\(count)")
                    .font(.ui(.caption))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Constants.VisualStyle.accent : Constants.VisualStyle.textTertiary)
                    .frame(minWidth: 18, alignment: .trailing)
                    .opacity(showsSetContextButton ? 0 : 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .frame(maxWidth: .infinity, alignment: .leading)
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
                        .foregroundStyle(Constants.VisualStyle.accent)
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Constants.VisualStyle.accentDim)
                        )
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
    static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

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

    static func lastUsed(_ date: Date?) -> String {
        PPRelativeTimeFormatter.relativeString(from: date)
    }

    static func shortDay(_ date: Date) -> String {
        shortDate.string(from: date)
    }

    static func full(_ date: Date) -> String {
        fullDateTime.string(from: date)
    }
}

// MARK: - Native Entry List Row

private struct EntryListRow: View {
    let entry: Entry
    let isSelected: Bool
    let projectName: String?
    let isInboxContext: Bool
    let showsTypeBadge: Bool
    let onTap: () -> Void
    let onToggleComplete: () -> Void
    let onCopy: () -> Void
    let onTogglePin: () -> Void

    private var isHoveredState = SwiftUI.State<Bool>(initialValue: false)

    init(
        entry: Entry,
        isSelected: Bool,
        projectName: String?,
        isInboxContext: Bool,
        showsTypeBadge: Bool = true,
        onTap: @escaping () -> Void,
        onToggleComplete: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onTogglePin: @escaping () -> Void
    ) {
        self.entry = entry
        self.isSelected = isSelected
        self.projectName = projectName
        self.isInboxContext = isInboxContext
        self.showsTypeBadge = showsTypeBadge
        self.onTap = onTap
        self.onToggleComplete = onToggleComplete
        self.onCopy = onCopy
        self.onTogglePin = onTogglePin
    }

    private var isHovered: Bool {
        get { isHoveredState.wrappedValue }
        nonmutating set { isHoveredState.wrappedValue = newValue }
    }

    private var showsCheckbox: Bool {
        isInboxContext || entry.type == Constants.EntryType.todo.rawValue || entry.type == Constants.EntryType.note.rawValue
    }

    private var rowBackgroundColor: Color {
        if isSelected {
            return Constants.VisualStyle.accentDim
        }
        if isHovered {
            return Constants.VisualStyle.surfaceHover
        }
        return Color.clear
    }

    var body: some View {
        let type = Constants.EntryType.resolve(entry.type)
        let level = Constants.EntryLevel.resolve(useCount: entry.useCount)
        HStack(alignment: .top, spacing: 8) {
            if showsCheckbox {
                Button(action: onToggleComplete) {
                    Image(systemName: entry.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.icon(.base))
                        .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.success : Constants.VisualStyle.textTertiary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .ppHelp(entry.isCompleted ? "标记为未完成" : "完成并划掉")
            } else {
                Image(systemName: type.symbolName)
                    .font(.icon(.base))
                    .foregroundStyle(isSelected ? Constants.VisualStyle.accent : Constants.VisualStyle.textTertiary)
                    .frame(width: 18, height: 18)
                    .accessibilityLabel(Text(type.displayName))
            }

            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(entry.title)
                            .font(.ui(.title, weight: .medium))
                            .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.textTertiary : Constants.VisualStyle.text)
                            .strikethrough(entry.isCompleted)
                            .lineLimit(1)

                        if entry.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.icon(.micro))
                                .foregroundStyle(Constants.VisualStyle.warn)
                        }

                        Spacer(minLength: 4)

                        ZStack(alignment: .trailing) {
                            if entry.useCount > 0 {
                                Text("\(entry.useCount)次")
                                    .font(.ui(.micro))
                                    .monospacedDigit()
                                    .foregroundStyle(entry.useCount >= 25 ? level.color : Constants.VisualStyle.textTertiary)
                                    .fixedSize()
                                    .opacity(isHovered ? 0 : 1)
                            }

                            if isHovered {
                                rowHoverActionStrip
                            }
                        }
                        // 悬停按钮比文字高，锁住行高，扫过列表时行距才不会跳。
                        .frame(height: 18)
                        .fixedSize()
                    }

                    Text(entry.previewLine)
                        .font(.ui(.body))
                        .foregroundStyle(entry.isCompleted ? Constants.VisualStyle.textTertiary : Constants.VisualStyle.textSecondary)
                        .strikethrough(entry.isCompleted)
                        .lineLimit(1)

                    // Explicit Time & Usage Row
                    HStack(spacing: 4) {
                        // 前导图标已经表明类型；只有被勾选框占了位置的才需要用文字补上。
                        if showsTypeBadge, showsCheckbox, type != .todo {
                            Text(type.displayName)
                                .fixedSize()
                            Text("·")
                                .fixedSize()
                        }

                        Text(PPRelativeTimeFormatter.relativeString(from: entry.lastUsedAt))
                            .fixedSize()

                        Text("·")
                            .fixedSize()

                        if let projectName {
                            Text(projectName)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else {
                            Text(EntryDateFormat.shortDay(entry.createdAt))
                                .monospacedDigit()
                                .fixedSize()
                        }

                        Spacer(minLength: 4)

                        if !entry.tags.isEmpty {
                            TagChipsInline(tags: entry.tags, max: 2)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .lineLimit(1)
                    .font(.ui(.micro))
                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, Design.Space.sm)
        .padding(.trailing, Design.Space.lg)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Design.rowCornerRadius, style: .continuous)
                .fill(rowBackgroundColor)
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
    }

    private var rowHoverActionStrip: some View {
        HStack(spacing: 2) {
            rowHoverButton("doc.on.doc", tint: Constants.VisualStyle.textSecondary, help: "复制内容", action: onCopy)
            rowHoverButton(
                entry.isPinned ? "pin.slash" : "pin",
                tint: entry.isPinned ? Constants.VisualStyle.warn : Constants.VisualStyle.textSecondary,
                help: entry.isPinned ? "取消置顶" : "置顶",
                action: onTogglePin
            )
        }
    }

    private func rowHoverButton(
        _ systemImage: String,
        tint: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.icon(.small))
                .foregroundStyle(tint)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Constants.VisualStyle.surfaceRaised)
                )
                .roundedHitTarget(cornerRadius: 5)
        }
        .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 5))
        .ppHelp(help)
    }
}

// MARK: - Column 3: Native Detail, Explicit Time Bar, Direct Inline Editor & Version History

private struct PreviewPane: View {
    @ObservedObject var viewModel: MainWindowViewModel
    @ObservedObject var inlineSession: InlineEditorSession

    var body: some View {
        if let entry = viewModel.selectedEntry {
            detailContent(for: entry)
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
            Image(systemName: "doc.text")
                .font(.icon(.hero, weight: .light))
                .foregroundStyle(Constants.VisualStyle.textQuaternary)
                .accessibilityHidden(true)
            Text("选择一条内容查看或编辑")
                .font(.ui(.title, weight: .medium))
                .foregroundStyle(Constants.VisualStyle.textSecondary)
            HStack(spacing: Design.Space.xl) {
                HStack(spacing: 4) {
                    KbdLabel(text: "⌘N")
                    Text("新建词条")
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                }
                HStack(spacing: 4) {
                    KbdLabel(text: "⌘F")
                    Text("搜索词库")
                        .font(.ui(.caption))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 归属与类型。宽度不够时先收起图标，最后才截断分组名。
    private func detailBreadcrumb(for entry: Entry, kind currentKind: Constants.EntryType, showsIcons: Bool) -> some View {
        HStack(spacing: 2) {
            inlineProjectMenu(for: entry, showsIcon: showsIcons)
                .help("归属分组")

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

    private func detailContent(for entry: Entry) -> some View {
        let isDirty = viewModel.hasUnsavedInlineChanges(for: entry)
        let latestVersionNumber = viewModel.selectedEntryVersions.first?.versionNumber ?? 1
        let currentKind = Constants.EntryType.resolve(inlineSession.type)

        return VStack(alignment: .leading, spacing: 0) {
            // 工具条：左边是归属与类型，右边是操作；创建时间等元信息移到底部状态栏。
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Design.Space.xxs) {
                    ViewThatFits(in: .horizontal) {
                        detailBreadcrumb(for: entry, kind: currentKind, showsIcons: true).fixedSize()
                        detailBreadcrumb(for: entry, kind: currentKind, showsIcons: false).fixedSize()
                        detailBreadcrumb(for: entry, kind: currentKind, showsIcons: false)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 4)

                    // Right visual group: compact icon actions, history pill, overflow menu, primary 复制 CTA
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
                            tint: inlineSession.isPinned ? Constants.VisualStyle.warn : Constants.VisualStyle.textSecondary,
                            help: inlineSession.isPinned ? "取消置顶" : "置顶此词条"
                        ) {
                            viewModel.togglePin(entry)
                        }

                        Button {
                            viewModel.isShowingVersionPopover.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.icon(.base))
                                Text("v\(latestVersionNumber)")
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
                        .ppHelp("版本历史（共 \(max(viewModel.selectedEntryVersions.count, 1)) 个版本）")
                        .popover(isPresented: $viewModel.isShowingVersionPopover, arrowEdge: .bottom) {
                            VersionHistoryPopover(
                                versions: viewModel.selectedEntryVersions,
                                currentTitle: entry.title,
                                currentContent: entry.content,
                                onCopyVersion: { version in
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(version.content, forType: .string)
                                    viewModel.bannerMessage = "已复制 v\(version.versionNumber) 内容"
                                },
                                onRestoreVersion: { version in
                                    viewModel.restoreEntryVersion(version)
                                    viewModel.isShowingVersionPopover = false
                                }
                            )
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

                        PPActionButton("复制", systemImage: "doc.on.doc", variant: .primary, size: .compact) {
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
            .padding(.leading, Design.Space.lg)
            .padding(.trailing, Constants.Layout.sectionInset)
            .frame(height: 46)

            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)

            // Inline Editable Title & Tags
            VStack(alignment: .leading, spacing: Design.Space.sm) {
                TextField("标题", text: $inlineSession.title, prompt: Text("输入标题（留空自动取首行）…"))
                    .textFieldStyle(.plain)
                    .font(.ui(.display, weight: .semibold))
                    .foregroundStyle(Constants.VisualStyle.text)
                    // 不写死高度时，SwiftUI 偶尔会按默认字号给输入框排版，把大号标题的上半截裁掉。
                    .frame(height: 30)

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
            .padding(.horizontal, Constants.Layout.sectionInset)
            .padding(.top, Design.Space.xl)
            .padding(.bottom, Design.Space.md)

            // Inline Editable Content Area (11pt + NSTextView's 5pt lineFragmentPadding == 16pt alignment)
            TextEditor(text: $inlineSession.content)
                .font(.ui(.title, mono: currentKind == .code))
                .foregroundStyle(Constants.VisualStyle.text)
                .lineSpacing(5)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 11)
                .padding(.vertical, Design.Space.md)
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
        }
        .font(.ui(.micro))
        .monospacedDigit()
        .foregroundStyle(Constants.VisualStyle.textTertiary)
        .padding(.horizontal, Constants.Layout.sectionInset)
        .frame(height: Constants.Layout.footerHeight)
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
                    .fill(Constants.VisualStyle.accent)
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
            .help("有未落盘修改，点击或按 ⌘S 立即保存")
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

// MARK: - Preview Toolbar Helpers

// MARK: - Version History Popover

private struct VersionHistoryPopover: View {
    let versions: [EntryVersion]
    let currentTitle: String
    let currentContent: String
    let onCopyVersion: (EntryVersion) -> Void
    let onRestoreVersion: (EntryVersion) -> Void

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
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(versions) { version in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("v\(version.versionNumber)")
                                        .font(.ui(.body, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(Constants.VisualStyle.accent)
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

                                Text(version.content)
                                    .font(.ui(.caption))
                                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                                    .lineLimit(3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(Constants.VisualStyle.inputFill)
                                    )

                                HStack {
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
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Constants.VisualStyle.surfaceRaised)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Constants.VisualStyle.border, lineWidth: Constants.Layout.hairline)
                            )
                        }
                    }
                    .padding(10)
                }
            }
        }
        .frame(width: 420, height: 380)
        .background(Constants.VisualStyle.surface)
    }
}

private struct ResizableColumnDivider: View {
    @Binding var width: CGFloat
    @Binding var dragStartWidth: CGFloat?
    let range: ClosedRange<CGFloat>
    let defaultWidth: CGFloat

    private var _isHovered = SwiftUI.State(initialValue: false)
    private var _isDragging = SwiftUI.State(initialValue: false)

    init(
        width: Binding<CGFloat>,
        dragStartWidth: Binding<CGFloat?>,
        range: ClosedRange<CGFloat>,
        defaultWidth: CGFloat
    ) {
        self._width = width
        self._dragStartWidth = dragStartWidth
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
            .fill(isDragging || isHovered ? Constants.VisualStyle.accentBorder : Color.clear)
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
            withAnimation(.easeOut(duration: 0.14)) {
                width = defaultWidth
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth == nil {
                        dragStartWidth = width
                    }
                    isDragging = true
                    let base = dragStartWidth ?? width
                    let next = min(max(base + value.translation.width, range.lowerBound), range.upperBound)
                    if abs(next - width) >= 0.5 {
                        width = next
                    }
                }
                .onEnded { _ in
                    dragStartWidth = nil
                    isDragging = false
                }
        )
    }
}

struct TagChipsInline: View {
    let tags: [String]
    let max: Int

    var body: some View {
        let visible = Array(tags.prefix(max))
        let overflow = tags.count - visible.count
        HStack(spacing: Design.Space.sm) {
            ForEach(visible, id: \.self) { tag in
                Text("#\(tag)")
            }
            if overflow > 0 {
                Text("+\(overflow)")
                    .monospacedDigit()
            }
        }
        .font(.ui(.micro))
        .foregroundStyle(Constants.VisualStyle.textTertiary)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
}
