import AppKit
import SwiftUI

struct ReferenceLibraryWindowView: View {
    private var palette: AppPalette { viewModel.appPalette }
    @ObservedObject var viewModel: MainWindowViewModel
    @FocusState private var isSearchFocused: Bool
    private let expandedEntryId = SwiftUI.State<String?>(initialValue: nil)

    init(viewModel: MainWindowViewModel) {
        self.viewModel = viewModel
    }

    private var activeTargetProjects: [Project] {
        viewModel.targetProjects(excluding: "")
    }

    private var effectiveTargetProjectId: String {
        if !viewModel.referenceTargetProjectId.isEmpty,
           activeTargetProjects.contains(where: { $0.id == viewModel.referenceTargetProjectId }) {
            return viewModel.referenceTargetProjectId
        }
        if viewModel.selectedProjectId != MainWindowViewModel.allProjectsSelection,
           activeTargetProjects.contains(where: { $0.id == viewModel.selectedProjectId }) {
            return viewModel.selectedProjectId
        }
        if activeTargetProjects.contains(where: { $0.id == viewModel.currentProjectId }) {
            return viewModel.currentProjectId
        }
        return activeTargetProjects.first?.id ?? viewModel.currentProjectId
    }

    private var sourceFilterLabel: String {
        if viewModel.referenceSourceProjectId == MainWindowViewModel.allProjectsSelection {
            return "全部来源"
        }
        let name = viewModel.projectName(for: viewModel.referenceSourceProjectId)
        return name.isEmpty ? "全部来源" : name
    }

    private var targetProjectLabel: String {
        let name = viewModel.projectName(for: effectiveTargetProjectId)
        return name.isEmpty ? "选择目标" : name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            windowHeader
            headerToolbar

            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)

            // 提示条原本只在主窗口显示，在这里收藏或复制后看不到任何反馈。
            if let bannerMessage = viewModel.bannerMessage {
                SettingsBanner(
                    message: bannerMessage,
                    isBusy: viewModel.activeMaintenanceTask != nil,
                    onDismiss: { viewModel.bannerMessage = nil }
                )
                .padding(.horizontal, 14)
                .padding(.vertical, Design.Space.sm)
            }

            referenceEntriesList

            Rectangle()
                .fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)
            clipboardQuickImportStrip
        }
        // 预览要与点击时真正写入的剪贴板内容一致，窗口重新获得焦点就刷新。
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            viewModel.refreshClipboardPreview()
        }
        // 顶栏兼任标题栏，内容要顶到窗口上沿。
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 540, minHeight: 560)
        .background(Constants.VisualStyle.surfaceRaised)
        .tint(palette.accent)
        .environment(\.appPalette, palette)
        .preferredColorScheme(viewModel.appTheme.preferredColorScheme)
        .onAppear {
            if viewModel.referenceTargetProjectId.isEmpty
                || !activeTargetProjects.contains(where: { $0.id == viewModel.referenceTargetProjectId }) {
                viewModel.referenceTargetProjectId = effectiveTargetProjectId
            }
            if viewModel.referenceSourceProjectId != MainWindowViewModel.allProjectsSelection
                && !activeTargetProjects.contains(where: { $0.id == viewModel.referenceSourceProjectId }) {
                viewModel.referenceSourceProjectId = MainWindowViewModel.allProjectsSelection
            }
            viewModel.refreshClipboardPreview()
            viewModel.refreshReferenceEntries(immediate: true)
            isSearchFocused = true
        }
        .onChange(of: viewModel.referenceSourceProjectId) { _, _ in
            expandedEntryId.wrappedValue = nil
            viewModel.refreshReferenceEntries()
        }
        .onChange(of: viewModel.referenceSearchText) { _, _ in
            expandedEntryId.wrappedValue = nil
            viewModel.refreshReferenceEntries()
        }
        .onChange(of: viewModel.projects) { _, _ in
            if !activeTargetProjects.contains(where: { $0.id == viewModel.referenceTargetProjectId }) {
                viewModel.referenceTargetProjectId = effectiveTargetProjectId
            }
            if viewModel.referenceSourceProjectId != MainWindowViewModel.allProjectsSelection
                && !activeTargetProjects.contains(where: { $0.id == viewModel.referenceSourceProjectId }) {
                viewModel.referenceSourceProjectId = MainWindowViewModel.allProjectsSelection
            }
        }
    }

    // MARK: - Top Toolbar (Source Filter, Search & Target Project)

    private var windowHeader: some View {
        HStack(spacing: Design.Space.md) {
            Text("参考词库")
                .font(.ui(.heading, weight: .semibold))
                .foregroundStyle(Constants.VisualStyle.text)
                .accessibilityAddTraits(.isHeader)
            Text("\(viewModel.referenceEntries.count) 条")
                .font(.ui(.caption))
                .monospacedDigit()
                .foregroundStyle(Constants.VisualStyle.textTertiary)
            Spacer(minLength: 0)
            targetProjectMenu
        }
        .padding(.leading, WindowChrome.trafficLightInset)
        .padding(.trailing, Design.Space.xl)
        .frame(height: Constants.Layout.headerHeight)
        .background(Constants.VisualStyle.surface)
    }

    private var headerToolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.icon(.small))
                    .foregroundStyle(isSearchFocused ? palette.accent : Constants.VisualStyle.textTertiary)
                TextField("搜索标题、正文或 #标签", text: $viewModel.referenceSearchText)
                    .textFieldStyle(.plain)
                    .font(.ui(.body))
                    .foregroundStyle(Constants.VisualStyle.text)
                    .focused($isSearchFocused)
                    .onExitCommand {
                        if viewModel.referenceSearchText.isEmpty { isSearchFocused = false }
                        else { viewModel.referenceSearchText = "" }
                    }
                if !viewModel.referenceSearchText.isEmpty {
                    Button {
                        viewModel.referenceSearchText = ""
                        isSearchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.icon(.small))
                            .foregroundStyle(Constants.VisualStyle.textTertiary)
                            .frame(width: 18, height: 18)
                            .hoverHighlight(cornerRadius: 4)
                    }
                    .buttonStyle(PPInteractiveButtonStyle(cornerRadius: 4))
                    .ppHelp("清空搜索")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: Constants.Layout.regularControlHeight)
            .focusableInputSurface(isFocused: isSearchFocused, cornerRadius: 6)
            sourceFilterMenu
        }
        .padding(.horizontal, Design.Space.xl)
        .padding(.top, Design.Space.xs)
        .padding(.bottom, Design.Space.lg)
        .background(Constants.VisualStyle.surface)
    }

    private var sourceFilterMenu: some View {
        Menu {
            Button {
                viewModel.referenceSourceProjectId = MainWindowViewModel.allProjectsSelection
            } label: {
                menuItemLabel("全部来源", isSelected: viewModel.referenceSourceProjectId == MainWindowViewModel.allProjectsSelection)
            }

            if let inbox = viewModel.inboxProject, !inbox.isArchived {
                Divider()
                Section("速记与待办") {
                    Button {
                        viewModel.referenceSourceProjectId = inbox.id
                    } label: {
                        menuItemLabel(inbox.name, isSelected: viewModel.referenceSourceProjectId == inbox.id)
                    }
                }
            }

            if !viewModel.categoryProjects.isEmpty {
                Divider()
                Section("常用类型") {
                    ForEach(viewModel.categoryProjects) { category in
                        Button {
                            viewModel.referenceSourceProjectId = category.id
                        } label: {
                            menuItemLabel(category.name, isSelected: viewModel.referenceSourceProjectId == category.id)
                        }
                    }
                }
            }

            if !viewModel.activeProjects.isEmpty {
                Divider()
                Section("项目") {
                    ForEach(viewModel.activeProjects) { project in
                        Button {
                            viewModel.referenceSourceProjectId = project.id
                        } label: {
                            menuItemLabel(project.name, isSelected: viewModel.referenceSourceProjectId == project.id)
                        }
                    }
                }
            }
        } label: {
            toolbarMenuLabel(prefix: "来源", title: sourceFilterLabel, maxWidth: 160)
        }
        .ppMenu()
        .help("筛选来源分组：\(sourceFilterLabel)")
    }

    private var targetProjectMenu: some View {
        Menu {
            if !viewModel.activeProjects.isEmpty {
                Section("项目") {
                    ForEach(viewModel.activeProjects) { project in
                        Button {
                            viewModel.referenceTargetProjectId = project.id
                        } label: {
                            menuItemLabel(project.name, isSelected: effectiveTargetProjectId == project.id)
                        }
                    }
                }
            }

            if !viewModel.categoryProjects.isEmpty {
                Section("常用类型") {
                    ForEach(viewModel.categoryProjects) { category in
                        Button {
                            viewModel.referenceTargetProjectId = category.id
                        } label: {
                            menuItemLabel(category.name, isSelected: effectiveTargetProjectId == category.id)
                        }
                    }
                }
            }

            if let inbox = viewModel.inboxProject, !inbox.isArchived {
                Section("速记与待办") {
                    Button {
                        viewModel.referenceTargetProjectId = inbox.id
                    } label: {
                        menuItemLabel(inbox.name, isSelected: effectiveTargetProjectId == inbox.id)
                    }
                }
            }
        } label: {
            toolbarMenuLabel(prefix: "存入", title: targetProjectLabel, maxWidth: 200)
        }
        .ppMenu()
        .help("目标存入与克隆分组：\(targetProjectLabel)")
    }

    private func toolbarMenuLabel(prefix: String, title: String, maxWidth: CGFloat) -> some View {
        HStack(spacing: 5) {
            Text(prefix)
                .font(.ui(.caption))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
            Text(title)
                .font(.ui(.body, weight: .medium))
                .foregroundStyle(Constants.VisualStyle.text)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.down")
                .font(.icon(.micro, weight: .semibold))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: maxWidth, alignment: .trailing)
        .frame(height: Constants.Layout.regularControlHeight)
        .hoverHighlight(cornerRadius: 6)
    }

    @ViewBuilder
    private func menuItemLabel(_ title: String, isSelected: Bool) -> some View {
        if isSelected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    // MARK: - System Clipboard Strip

    private var clipboardQuickImportStrip: some View {
        let fullTargetName = viewModel.projectName(for: effectiveTargetProjectId)

        return HStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
                .font(.icon(.small))
                .foregroundStyle(Constants.VisualStyle.textTertiary)
                .accessibilityLabel(Text("剪贴板"))

            Text(
                viewModel.clipboardPreviewText.isEmpty
                    ? "剪贴板里没有文字"
                    : viewModel.clipboardPreviewText.replacingOccurrences(of: "\n", with: " ")
            )
            .font(.ui(.caption))
            .foregroundStyle(viewModel.clipboardPreviewText.isEmpty ? Constants.VisualStyle.textTertiary : Constants.VisualStyle.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)

            QuietIconButton(systemImage: "arrow.clockwise", help: "刷新剪贴板内容") {
                viewModel.refreshClipboardPreview()
            }

            if !viewModel.clipboardPreviewText.isEmpty {
                if let inbox = viewModel.inboxProject, !inbox.isArchived {
                    PPActionButton("记入待办", variant: .ghost, size: .compact) {
                        viewModel.createQuickEntryFromClipboard(
                            intoProjectId: inbox.id, type: .todo, preview: viewModel.clipboardPreviewText
                        )
                        viewModel.refreshReferenceEntries()
                    }
                    .fixedSize()
                    .help("将剪贴板内容存入「\(inbox.name)」")
                }

                PPActionButton(
                    "存为词条",
                    variant: .primary,
                    size: .compact
                ) {
                    viewModel.createQuickEntryFromClipboard(
                        intoProjectId: effectiveTargetProjectId,
                        type: .prompt,
                        preview: viewModel.clipboardPreviewText
                    )
                    viewModel.refreshReferenceEntries()
                }
                .fixedSize()
                .help("将剪贴板内容存入「\(fullTargetName)」")
            }
        }
        .padding(.horizontal, Design.Space.xl)
        .padding(.vertical, Design.Space.lg)
        .background(Constants.VisualStyle.surface)
    }

    // MARK: - Reference Entries List

    private var referenceEntriesList: some View {
        Group {
            if viewModel.referenceEntries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.icon(.hero, weight: .light))
                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                    Text("没有匹配的参考词条")
                        .font(.ui(.title, weight: .semibold))
                        .foregroundStyle(Constants.VisualStyle.textSecondary)
                    if !viewModel.referenceSearchText.isEmpty
                        || viewModel.referenceSourceProjectId != MainWindowViewModel.allProjectsSelection {
                        PPActionButton("重置筛选条件", variant: .secondary, size: .compact) {
                            viewModel.referenceSearchText = ""
                            viewModel.referenceSourceProjectId = MainWindowViewModel.allProjectsSelection
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(viewModel.referenceEntries) { entry in
                            let isExpanded = expandedEntryId.wrappedValue == entry.id
                            EntrySearchRow(entry: entry, query: viewModel.referenceResultQuery) { preview in
                                ReferenceEntryRow(
                                    entry: entry,
                                    preview: preview,
                                    sourceName: viewModel.projectName(for: entry.projectId),
                                    targetName: viewModel.projectName(for: effectiveTargetProjectId),
                                    isAlreadyInTarget: entry.projectId == effectiveTargetProjectId,
                                    isExpanded: isExpanded,
                                    onTogglePreview: {
                                        expandedEntryId.wrappedValue = isExpanded ? nil : entry.id
                                    },
                                    onCloneToTarget: {
                                        _ = viewModel.cloneEntry(entry, toProjectId: effectiveTargetProjectId)
                                        viewModel.refreshReferenceEntries()
                                    },
                                    onCopy: {
                                        viewModel.copyEntryContent(entry)
                                        viewModel.refreshClipboardPreview()
                                    }
                                )
                            }
                        }
                    }
                }
                .background(Constants.VisualStyle.surfaceRaised)
            }
        }
    }
}

private struct ReferenceEntryRow: View {
    @Environment(\.appPalette) private var palette
    let entry: Entry
    let preview: EntrySearchPreview
    let sourceName: String
    let targetName: String
    let isAlreadyInTarget: Bool
    let isExpanded: Bool
    let onTogglePreview: () -> Void
    let onCloneToTarget: () -> Void
    let onCopy: () -> Void

    var body: some View {
        let type = Constants.EntryType.resolve(entry.type)
        let title = Text(verbatim: entry.title.isEmpty ? entry.previewLine : entry.title)
        VStack(alignment: .leading, spacing: Design.Space.md) {
            HStack(spacing: Design.Space.md) {
                Button(action: onTogglePreview) {
                    HStack(alignment: .firstTextBaseline, spacing: Design.Space.md) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.icon(.micro, weight: .semibold))
                            .frame(width: 12)
                            .foregroundStyle(isExpanded ? palette.accent : Constants.VisualStyle.textTertiary)
                        VStack(alignment: .leading, spacing: Design.Space.xs) {
                            HStack(alignment: .firstTextBaseline, spacing: Design.Space.md) {
                                (isExpanded ? title : preview.title?.text ?? title)
                                    .font(.ui(isExpanded ? .heading : .title, weight: .semibold))
                                    .foregroundStyle(Constants.VisualStyle.text)
                                    .lineLimit(isExpanded ? nil : 1)
                                if !isExpanded {
                                    Spacer(minLength: 0)
                                    Text(sourceName)
                                        .font(.ui(.micro))
                                        .foregroundStyle(Constants.VisualStyle.textTertiary)
                                        .lineLimit(1)
                                        .frame(maxWidth: 88, alignment: .trailing)
                                        .help(sourceName)
                                }
                            }

                            if isExpanded {
                                Text("\(sourceName)  ·  \(type.displayName)  ·  使用 \(entry.useCount) 次  ·  \(EntryDateFormat.shortDay(entry.createdAt))")
                                    .font(.ui(.caption))
                                    .monospacedDigit()
                                    .foregroundStyle(Constants.VisualStyle.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else if preview.detail != nil || !entry.listSummary.isEmpty {
                                (preview.detail?.text ?? Text(verbatim: entry.listSummary))
                                    .font(.ui(.body))
                                    .foregroundStyle(Constants.VisualStyle.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .fullHitTarget()
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "已展开" : "已收起")
                .help(isExpanded ? "收起正文" : "展开查看全文")

                HStack(spacing: Design.Space.xs) {
                    PPActionButton(isAlreadyInTarget ? "再次克隆" : "克隆", variant: .ghost, action: onCloneToTarget)
                        .disabled(targetName.isEmpty)
                        .help(isAlreadyInTarget ? "再次克隆到「\(targetName)」" : "克隆到「\(targetName)」")
                    PPActionButton("复制", systemImage: "doc.on.doc", variant: .soft, action: onCopy)
                }
                .fixedSize()
            }

            if isExpanded {
                Text(verbatim: entry.content)
                    .font(.ui(.heading, mono: type == .code))
                    .lineSpacing(type == .code ? 3 : 6)
                    .foregroundStyle(Constants.VisualStyle.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 20)
                    .padding(.vertical, Design.Space.sm)
            }
        }
        .padding(.horizontal, Design.Space.xl)
        .padding(.vertical, 12)
        .hoverHighlight(cornerRadius: 0, isEnabled: !isExpanded)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Constants.VisualStyle.divider)
                .frame(height: Constants.Layout.hairline)
                .padding(.leading, Design.Space.xl + 20)
        }
    }
}
