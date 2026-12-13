import SwiftUI
import AppKit

enum WorkspacePage: String, CaseIterable {
    case dashboard = "项目总览", external = "外部服务", settings = "设置"
    var icon: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .external: return "antenna.radiowaves.left.and.right"
        case .settings: return "gearshape"
        }
    }
}

enum ProjectFilter: String, CaseIterable { case all = "全部", active = "运行中", inactive = "未运行" }

struct ModernMainView: View {
    @ObservedObject var store: ProjectStore
    @Binding var selected: UUID?
    @Binding var logProject: UUID?
    @Binding var page: WorkspacePage
    @Binding var showUpdates: Bool
    @ViewState private var editing: Project?
    @ViewState private var searchText = ""
    @ViewState private var searchFocused = false
    @ViewState private var filter = ProjectFilter.all
    @ViewState private var refreshing = false
    @AppStorage("railCollapsed") private var collapsed = false
    @AppStorage("theme") private var theme: ThemeMode = .system
    @AppStorage("seed") private var seed: Seed = .automatic
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var focus: Control?
    private enum Control: Hashable { case edit, logs, add, refresh, update, project(UUID) }

    private var project: Project? { store.projects.first { $0.id == selected } }
    private var matching: [Project] {
        store.projects.filter { item in
            searchText.isEmpty || item.name.localizedCaseInsensitiveContains(searchText) ||
            item.path.localizedCaseInsensitiveContains(searchText) ||
            store.browserEndpoints(item).contains { $0.url.contains(searchText) }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = DockLayout(size: proxy.size, collapsed: collapsed)
            ZStack(alignment: .bottom) {
                HStack(spacing: 0) {
                    if !layout.phone { sidebar(layout) }
                    VStack(spacing: 0) {
                        toolbar(layout)
                        if store.scanFailed {
                            Label("未能读取进程列表，端口状态暂时不可用。请刷新重试。", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 13)).foregroundStyle(ModernTheme.warning)
                                .padding(12).background(ModernTheme.warningBg, in: Capsule())
                        }
                        content(layout)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if layout.phone && (logProject == nil || logProject != selected) { dock }
            }
            .environment(\.dockLayout, layout)
            .foregroundStyle(ModernTheme.textPrimary)
            .background(ModernTheme.background)
            .tint(ModernTheme.primary)
            .id(seed.rawValue + theme.rawValue)
            .sheet(item: $editing, onDismiss: { focus = project == nil ? .add : .edit }) { item in
                ModernProjectEditor(project: item, size: proxy.size) { updated in
                    try store.update(updated)
                    openProject(updated)
                    Task { await store.refresh() }
                }
            }
            .sheet(item: $store.confirmation) { confirmation in
                ConfirmationPanel(confirmation: confirmation, size: proxy.size)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .alert("DevDock", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("好") { store.error = nil }
        } message: { Text(store.error ?? "") }
        .onChange(of: selected) { id in if id != logProject { logProject = nil } }
        .onChange(of: logProject) { id in if id == nil && selected != nil { focus = .logs } }
        .onChange(of: showUpdates) { active in if !active { focus = .update } }
        .onChange(of: store.projects.map(\.id)) { ids in
            if let selected, !ids.contains(selected) { navigate(.dashboard) }
        }
        .background {
            HStack {
                Button("扫描目录") { store.importFolder() }.keyboardShortcut("n")
                Button("搜索项目") {
                    navigate(.dashboard)
                    DispatchQueue.main.async { searchFocused = true }
                }.keyboardShortcut("f")
                Button("总览") { navigate(.dashboard) }.keyboardShortcut("d")
                Button("日志") { if let project { toggleLogs(project) } }.keyboardShortcut("l")
                Button("设置") { navigate(.settings) }.keyboardShortcut(",")
                Button("启停所选项目") {
                    if let project, !store.busy.contains(project.id) {
                        if !store.isActive(project) { store.launch(project) }
                        else if store.canStop(project) { store.requestStop(project) }
                    }
                }.keyboardShortcut(.return, modifiers: .command)
            }
            .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func content(_ layout: DockLayout) -> some View {
        if let project {
            ModernProjectDetail(store: store, project: project, showingLogs: Binding(
                get: { logProject == project.id }, set: { logProject = $0 ? project.id : nil }
            ), onEdit: { editing = project })
            .id(project.id)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: layout.gap) {
                    switch page {
                    case .dashboard:
                        DashboardView(store: store, matching: matching, searchText: $searchText,
                                      searchFocused: $searchFocused, filter: $filter, open: openProject,
                                      add: { store.importFolder() }, manual: manualAddProject, edit: { editing = $0 },
                                      external: { navigate(.external) })
                    case .external:
                        ExternalList(store: store, open: openProject) { service in
                            prepareEditor(URL(fileURLWithPath: service.directory), suggestion: service.suggestedCommand)
                        }
                    case .settings:
                        SettingsView(theme: $theme, seed: $seed, showUpdates: $showUpdates)
                            .toggleStyle(DockSwitch()).font(.system(size: 17))
                            .focused($focus, equals: .update)
                    }
                }
                .frame(maxWidth: layout.maxWidth)
                .padding(.horizontal, layout.margin).padding(.top, 6)
                .padding(.bottom, layout.phone ? 98 : 28)
                .frame(maxWidth: .infinity)
            }.id(page)
        }
    }

    private func toolbar(_ layout: DockLayout) -> some View {
        HStack(spacing: 4) {
            if let project {
                IconActionButton(icon: "chevron.left", size: 36, helpText: "返回项目总览") { navigate(.dashboard) }
                Text(project.name).lineLimit(1).help(project.name)
                Spacer(minLength: 0)
                IconActionButton(icon: "terminal", title: layout.available >= 640 ? "日志" : nil,
                                 isActive: logProject == project.id, helpText: "切换日志面板 ⌘L") { toggleLogs(project) }
                    .focused($focus, equals: .logs)
                ProjectMenu(store: store, project: project, edit: { editing = project },
                            logs: { logProject = project.id }).focused($focus, equals: .edit)
            } else {
                Text(page.rawValue)
                Spacer(minLength: 4)
                if page == .dashboard, store.activeCount > 0, layout.available >= 640 {
                    Button("全部停止") { store.requestStopAll() }.buttonStyle(ModernButtonStyle(variant: .ghost, size: .small))
                        .disabled(!store.projects.contains { store.canStop($0) && !store.busy.contains($0.id) })
                }
                if page != .settings {
                    IconActionButton(icon: refreshing ? "clock" : "arrow.clockwise", helpText: "刷新进程和端口 ⌘R") {
                        refreshing = true
                        Task { await store.refresh(); refreshing = false }
                    }.keyboardShortcut("r").disabled(refreshing).focused($focus, equals: .refresh)
                }
                if page == .dashboard {
                    if store.scanning { ProgressView().controlSize(.small) } else {
                        addMenu(iconOnly: layout.available < 640).focused($focus, equals: .add)
                    }
                }
            }
        }
        .font(.system(size: 24, weight: .bold))
        .frame(maxWidth: layout.maxWidth).frame(height: 54)
        .padding(.horizontal, layout.margin)
        .padding(.top, layout.phone ? 27 : layout.expanded ? 17 : 29)
        .padding(.bottom, layout.compact ? 3 : 8)
    }

    private func addMenu(iconOnly: Bool) -> some View {
        NativeMenuButton(items: [
            MenuAction(title: "扫描项目目录…") { store.importFolder() },
            MenuAction(title: "手动添加项目…") { manualAddProject() }
        ], style: ModernButtonStyle(variant: .secondary, size: iconOnly ? .medium : .small),
                         accessibilityTitle: "添加项目") {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                if !iconOnly { Text("添加项目") }
            }
        }
    }

    private func sidebar(_ layout: DockLayout) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                if layout.expanded {
                    Image(systemName: "terminal.fill").font(.system(size: 24)).foregroundStyle(ModernTheme.primary)
                    Text("DevDock").font(.system(size: 19, weight: .bold))
                    Spacer(minLength: 0)
                }
                if layout.size.width > 840 {
                    IconActionButton(icon: "sidebar.left", size: 36, helpText: layout.expanded ? "收起侧栏" : "展开侧栏") {
                        withAnimation(reduced ? nil : .easeInOut(duration: 0.25)) { collapsed.toggle() }
                    }
                } else {
                    Image(systemName: "terminal.fill").font(.system(size: 24)).foregroundStyle(ModernTheme.primary)
                }
            }
            .padding(.horizontal, layout.expanded ? 18 : 0)
            .frame(height: 54).padding(.top, 30).padding(.bottom, 7)
            navButton(.dashboard, layout)
            navButton(.external, layout)
            if layout.expanded {
                HStack {
                    Text("我的项目")
                    Spacer()
                    Text("\(store.projects.count)").monospacedDigit()
                }
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(ModernTheme.textSecondary)
                .padding(.horizontal, 23).padding(.top, 22).padding(.bottom, 4)
                List {
                    ForEach(matching) { item in
                        sidebarProject(item)
                            .listRowSeparator(.hidden).listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 10))
                            .moveDisabled(!searchText.isEmpty)
                    }
                    .onMove { indices, destination in
                        if searchText.isEmpty { store.moveProjects(from: indices, to: destination) }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 44)
            } else {
                Spacer()
            }
            navButton(.settings, layout).padding(.bottom, 14)
        }
        .frame(width: layout.rail)
        .frame(maxHeight: .infinity)
        .background(ModernTheme.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(ModernTheme.border).frame(width: 1) }
    }

    private func sidebarProject(_ item: Project) -> some View {
        Button { openProject(item, false) } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder").font(.system(size: 16))
                Text(item.name).font(.system(size: 14, weight: selected == item.id ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
                if store.isActive(item) || store.notices[item.id] != nil {
                    Image(systemName: store.notices[item.id] == nil ? "circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 9)).foregroundStyle(store.notices[item.id] == nil ? ModernTheme.success : ModernTheme.danger)
                }
            }
            .padding(.horizontal, 14).frame(height: 44)
            .modifier(NavigationBackground(selected: selected == item.id))
        }
        .buttonStyle(PressStyle()).help("\(item.name) · \(store.status(item))")
        .accessibilityValue(store.status(item)).focused($focus, equals: .project(item.id))
        .contextMenu {
            Button(store.isActive(item) ? "停止项目" : "启动项目") {
                if store.isActive(item) { store.requestStop(item) } else { store.launch(item) }
            }.disabled(store.busy.contains(item.id) || (store.isActive(item) && !store.canStop(item)))
            Button("重启项目") { store.requestStop(item, restart: true) }.disabled(!store.canRestart(item) || store.busy.contains(item.id))
            Button("查看日志") { openProject(item, true) }
            Button("编辑启动配置…") { editing = item }.disabled(store.isActive(item) || store.busy.contains(item.id))
            Button("在访达中显示") { NSWorkspace.shared.open(URL(fileURLWithPath: item.path)) }
            if let index = store.projects.firstIndex(where: { $0.id == item.id }) {
                Divider()
                Button("上移") { store.moveProjects(from: IndexSet(integer: index), to: index - 1) }
                    .disabled(index == 0 || !searchText.isEmpty)
                Button("下移") { store.moveProjects(from: IndexSet(integer: index), to: index + 2) }
                    .disabled(index == store.projects.count - 1 || !searchText.isEmpty)
            }
            Divider()
            Button("移除项目", role: .destructive) { store.remove(item) }
                .disabled(store.isActive(item) || store.busy.contains(item.id))
        }
    }

    private func navButton(_ target: WorkspacePage, _ layout: DockLayout) -> some View {
        let active = selected == nil && page == target
        return Button { navigate(target) } label: {
            HStack(spacing: 10) {
                Image(systemName: target.icon).font(.system(size: 19, weight: .medium)).frame(width: 22)
                if layout.expanded {
                    Text(target.rawValue).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if target == .external && store.unregistered.count > 0 {
                        Text("\(store.unregistered.count)").font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 7).padding(.vertical, 3).background(ModernTheme.surface, in: Capsule())
                    }
                }
            }
            .padding(.horizontal, layout.expanded ? 13 : 0)
            .frame(maxWidth: .infinity).frame(height: 46)
            .modifier(NavigationBackground(selected: active))
        }
        .buttonStyle(PressStyle()).padding(.horizontal, 10)
        .help(target.rawValue).accessibilityLabel(target.rawValue).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var dock: some View {
        HStack(spacing: 4) {
            ForEach(WorkspacePage.allCases, id: \.self) { target in
                let active = page == target && selected == nil
                Button { navigate(target) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: target.icon).font(.system(size: 28)).frame(height: 29)
                        Text(target.rawValue).font(.system(size: 10, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(active ? ModernTheme.primarySoft : .clear, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                    .foregroundStyle(active ? ModernTheme.primary : ModernTheme.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle()).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(5).frame(maxWidth: 360)
        .background(Capsule().fill(ModernTheme.surface).shadow(color: .black.opacity(0.18), radius: 16, y: 6))
        .padding(.horizontal, 22).padding(.bottom, 14)
    }

    private func navigate(_ destination: WorkspacePage) {
        page = destination
        selected = nil
        logProject = nil
    }
    private func openProject(_ item: Project, _ logs: Bool = false) {
        selected = item.id
        logProject = logs ? item.id : nil
    }
    private func toggleLogs(_ project: Project) { logProject = logProject == project.id ? nil : project.id }

    private func prepareEditor(_ url: URL, suggestion: String? = nil) {
        editing = Discovery.project(at: url) ?? Project(
            name: url.lastPathComponent, path: url.path, units: [LaunchUnit(name: "项目", command: suggestion ?? "")])
    }

    private func manualAddProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.title = "选择项目目录"
        if panel.runModal() == .OK, let url = panel.url { prepareEditor(url) }
    }
}

private struct NavigationBackground: ViewModifier {
    let selected: Bool
    @ViewState private var hovering = false
    func body(content: Content) -> some View {
        content.foregroundStyle(selected ? ModernTheme.textPrimary : ModernTheme.textSecondary)
            .background(selected ? ModernTheme.selected : hovering ? ModernTheme.surfaceSubtle : .clear,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(ModernTheme.accent).frame(width: 4, height: 21) }
            }
            .contentShape(Rectangle()).onHover { hovering = $0 }
    }
}

struct SettingsView: View {
    @Binding var theme: ThemeMode
    @Binding var seed: Seed
    @Binding var showUpdates: Bool
    @AppStorage("showTrends") private var showTrends = true
    @AppStorage("followLogs") private var follow = true

    var body: some View {
        DockCard {
            VStack(alignment: .leading, spacing: 16) {
                Label("外观", systemImage: "circle.lefthalf.filled")
                SegmentGroup(options: ThemeMode.allCases, selection: $theme, label: { $0.rawValue })
                Label("主题色", systemImage: "paintpalette")
                SegmentGroup(options: Seed.allCases, selection: $seed, label: { $0.rawValue })
                Toggle(isOn: $showTrends) { Label("显示趋势曲线", systemImage: "chart.xyaxis.line") }
            }
        }
        DockCard {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $follow) { Label("日志自动跟随", systemImage: "arrow.down.to.line") }
                Button { showUpdates = true } label: {
                    HStack {
                        Label("检查更新", systemImage: "arrow.down.circle")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(PressStyle())
            }
        }
    }
}

private struct ConfirmationPanel: View {
    let confirmation: StopConfirmation
    let size: CGSize
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(confirmation.title).font(.system(size: 19, weight: .semibold))
                .lineLimit(2).truncationMode(.middle).help(confirmation.title)
            ScrollView {
                Text(confirmation.details).font(.system(size: 14)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: min(180, size.height * 0.36))
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ModernButtonStyle(variant: .secondary))
                Button("确认停止") { dismiss(); confirmation.action() }.buttonStyle(ModernButtonStyle(variant: .danger))
            }
        }
        .padding(22).frame(width: min(460, size.width - 12))
        .foregroundStyle(ModernTheme.textPrimary).background(ModernTheme.surface)
    }
}
