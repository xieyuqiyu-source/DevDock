import SwiftUI
import AppKit

typealias ViewState<Value> = SwiftUI.State<Value>

struct MenuPanel: View {
    @ObservedObject var store: ProjectStore
    var openProject: (UUID?, Bool) -> Void
    var checkUpdates: () -> Void
    var quit: () -> Void
    @ViewState private var query = ""
    @AppStorage("seed") private var seed: Seed = .automatic
    @AppStorage("theme") private var theme: ThemeMode = .system
    var body: some View {
        let projects = store.projects.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.path.localizedCaseInsensitiveContains(query) }
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "terminal.fill").font(.system(size: 21)).foregroundStyle(ModernTheme.primary)
                Text("DevDock").font(.system(size: 17, weight: .semibold))
                Text("\(store.activeCount) 运行中").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ModernTheme.textSecondary)
                Spacer()
                IconActionButton(icon: "macwindow", size: 36, helpText: "打开主窗口 ⌘0") { openProject(nil, false) }
            }
            if store.projects.count > AppConfiguration.compactSearchThreshold || !query.isEmpty {
                ModernSearchBar(text: $query, placeholder: "搜索项目", compact: true)
            }
            if projects.isEmpty {
                VStack(spacing: 8) {
                    Text(store.projects.isEmpty ? "尚未添加本地项目" : "未找到匹配项目")
                        .font(.system(size: 13)).foregroundStyle(ModernTheme.textSecondary)
                    if store.projects.isEmpty {
                        Button("打开工作台导入项目") { openProject(nil, false) }
                            .buttonStyle(ModernButtonStyle(variant: .secondary, size: .xs))
                    } else {
                        Button("清除搜索") { query = "" }
                            .buttonStyle(ModernButtonStyle(variant: .secondary, size: .xs))
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 16)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(projects) { project in
                            MenuProjectRow(store: store, project: project, openProject: openProject)
                        }
                    }
                    .hideScrollBars()
                }
                .scrollIndicators(.hidden)
                .frame(height: CGFloat(min(projects.count, AppConfiguration.maxVisibleMenuItems)) * 64 - 4)
            }
            Rectangle().fill(ModernTheme.border.opacity(0.4)).frame(height: 0.5).padding(.top, 2)
            HStack {
                Button("管理项目") { openProject(nil, false) }
                Spacer()
                Button("检查更新", action: checkUpdates)
                Spacer()
                Button("退出 ⌘Q", action: quit).help("停止本次托管的服务并退出")
            }.buttonStyle(ModernButtonStyle(variant: .ghost, size: .xs))
        }
        .padding(14).frame(width: AppConfiguration.menuPanelWidth)
        .foregroundStyle(ModernTheme.textPrimary).background(ModernTheme.surface).tint(ModernTheme.primary)
        .id(seed.rawValue + theme.rawValue)
    }
}

private struct MenuProjectRow: View {
    @ObservedObject var store: ProjectStore
    let project: Project
    let openProject: (UUID?, Bool) -> Void
    private func stop(_ restart: Bool = false) {
        if store.isExternal(project) { openProject(project.id, false) }
        store.requestStop(project, restart: restart)
    }
    var body: some View {
        let active = store.isActive(project)
        let busy = store.busy.contains(project.id)
        let endpoints = store.browserEndpoints(project)
        let canStop = store.phases[project.id] != "正在停止" && (busy || store.canStop(project))
        HStack(spacing: 6) {
            Button { openProject(project.id, false) } label: {
                HStack {
                    ProjectIconView(name: project.name, size: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(project.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(store.status(project)).font(.system(size: 12)).lineLimit(1).foregroundStyle(ModernTheme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(PressStyle()).help(project.name)
            if !busy && !active {
                Button("启动") { store.launch(project) }.buttonStyle(ModernButtonStyle(variant: .secondary, size: .xs))
            } else if endpoints.isEmpty || busy {
                Button("停止") { stop() }.buttonStyle(ModernButtonStyle(variant: .danger, size: .xs)).disabled(!canStop)
            } else { ServiceLinks(endpoints: endpoints) }
            NativeMenuButton(items: [
                MenuAction(title: "项目详情", icon: "macwindow") { openProject(project.id, false) },
                MenuAction(title: "查看日志", icon: "terminal") { openProject(project.id, true) },
                MenuAction(title: "在访达中显示", icon: "folder") { NSWorkspace.shared.open(URL(fileURLWithPath: project.path)) },
                .separator,
                MenuAction(title: "停止项目", isEnabled: canStop, icon: "stop.fill") { stop() },
                MenuAction(title: "重启项目", isEnabled: !busy && store.canRestart(project), icon: "arrow.clockwise") { stop(true) }
            ], alignment: .trailing, hoverShape: .circle, accessibilityTitle: "\(project.name) 的更多操作") {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ModernTheme.textSecondary)
                    .frame(width: 32, height: 32).contentShape(Circle())
            }
        }.padding(.horizontal, 10).frame(height: 60)
            .background(ModernTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
