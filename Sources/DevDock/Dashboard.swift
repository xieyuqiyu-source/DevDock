import AppKit
import SwiftUI

struct DashboardView: View {
    @ObservedObject var store: ProjectStore
    let matching: [Project]
    @Binding var searchText: String
    @Binding var searchFocused: Bool
    @Binding var filter: ProjectFilter
    let open: (Project, Bool) -> Void
    let add: () -> Void
    let manual: () -> Void
    let edit: (Project) -> Void
    let external: () -> Void
    @Environment(\.dockLayout) private var layout

    private var filtered: [Project] {
        matching.filter { filter == .all || store.isActive($0) == (filter == .active) }
    }

    var body: some View {
        let featured = store.projects.first(where: store.isActive) ?? store.projects.first
        OverviewStrip(store: store, project: featured, add: add, open: {
            if let featured { open(featured, false) } else { add() }
        })
        if !store.unregistered.isEmpty {
            Button(action: external) {
                HStack(spacing: 12) {
                    Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(ModernTheme.primary)
                    Text("发现 \(store.unregistered.count) 个未归入项目的服务")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(ModernTheme.primary)
                }
                .padding(.horizontal, 20).frame(minHeight: 48)
                .background(ModernTheme.primarySoft, in: RoundedRectangle(cornerRadius: layout.insetRadius, style: .continuous))
                .contentShape(Rectangle())
            }.buttonStyle(PressStyle())
        }
        if !store.projects.isEmpty {
            let stack: AnyLayout = layout.columns == 1 ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
            stack {
                SegmentGroup(options: ProjectFilter.allCases, selection: $filter, label: { $0.rawValue })
                    .frame(maxWidth: layout.columns == 1 ? .infinity : 360)
                if layout.columns > 1 { Spacer(minLength: 0) }
                ModernSearchBar(text: $searchText, placeholder: "搜索项目、路径或端口", shortcutHint: "⌘F",
                                requestedFocus: $searchFocused)
                    .frame(maxWidth: layout.columns == 1 ? .infinity : 286)
            }
            .padding(.vertical, 4)
            DockCard {
                VStack(spacing: 4) {
                    HStack {
                        Text("项目列表")
                        Text("\(filtered.count)").monospacedDigit().foregroundStyle(ModernTheme.textSecondary)
                        Spacer()
                        if layout.available < 640 && store.activeCount > 0 {
                            Button("全部停止") { store.requestStopAll() }.buttonStyle(ModernButtonStyle(variant: .ghost, size: .xs))
                                .disabled(!store.projects.contains { store.canStop($0) && !store.busy.contains($0.id) })
                        }
                    }.font(layout.heading).padding(.bottom, 7)
                    if filtered.isEmpty {
                        EmptyStateView(icon: "magnifyingglass", title: "没有匹配的项目", detail: "请调整筛选条件或搜索内容。")
                    } else {
                        ForEach(filtered) { item in
                            ProjectRow(store: store, project: item, open: { open(item, false) },
                                       logs: { open(item, true) }, edit: { edit(item) })
                        }
                    }
                }
            }
        } else {
            DockCard {
                VStack(spacing: 14) {
                    EmptyStateView(icon: "folder.badge.plus", title: "添加本地项目", detail: "选择项目或工作区目录，自动查找开发入口。")
                    HStack {
                        Button("扫描目录", action: add).buttonStyle(ModernButtonStyle())
                        Button("手动添加", action: manual).buttonStyle(ModernButtonStyle(variant: .secondary))
                    }
                }.frame(maxWidth: .infinity)
            }
        }
    }
}

struct OverviewStrip: View {
    @ObservedObject var store: ProjectStore
    let project: Project?
    var detail = false
    var add: () -> Void = {}
    let open: () -> Void
    @Environment(\.dockLayout) private var layout

    var body: some View {
        let stack: AnyLayout = layout.columns == 4 ? AnyLayout(HStackLayout(spacing: layout.gap)) : AnyLayout(VStackLayout(spacing: layout.gap))
        let height: CGFloat = layout.compact || layout.columns < 4 ? 164 : 190
        stack {
            StatusCard(store: store, project: project, detail: detail, add: add, open: open).frame(height: height)
            if layout.columns == 1 {
                MergedMetricCard(
                    leftTitle: detail ? "运行项" : "运行项目",
                    leftIcon: "square.stack.3d.up",
                    leftValue: count(ports: false),
                    leftTotal: detail ? project?.enabledUnits.count : store.projects.count,
                    leftHistory: history(ports: false),
                    rightTitle: "监听端口",
                    rightIcon: "network",
                    rightValue: count(ports: true),
                    rightHistory: history(ports: true)
                )
                .frame(height: 132)
            } else {
                HStack(spacing: layout.gap) { metric(ports: false); metric(ports: true) }
                    .frame(height: layout.columns == 4 ? height : 142)
            }
        }
    }

    private func history(ports: Bool) -> [Int] {
        store.samples.compactMap { sample in
            if detail, let project, let counts = sample.byProject[project.id] {
                return ports ? counts.ports : counts.units
            }
            return detail ? nil : (ports ? sample.ports : sample.projects)
        }
    }

    @ViewBuilder private func metric(ports: Bool) -> some View {
        let value = count(ports: ports)
        let title = ports ? "监听端口" : detail ? "运行项" : "运行项目"
        let icon = ports ? "network" : "square.stack.3d.up"
        let series = history(ports: ports)
        let fallback: String? = detail ? (ports
            ? (value == 0 ? "暂无监听端口" : "当前活跃端口")
            : "已启用 \(project?.enabledUnits.count ?? 0) 个单元") : nil
        let metric = MetricView(title: title, icon: icon, value: value,
                                total: ports ? nil : (detail ? project?.enabledUnits.count : store.projects.count),
                                values: series, secondary: ports, footnote: fallback)
        DockCard(padded: false) { metric }
    }

    private func count(ports: Bool) -> Int {
        if detail, let project {
            if ports { return store.portCount(project) }
            return project.enabledUnits.filter(store.isActive).count
        }
        return ports ? store.portCount : store.activeCount
    }
}

private struct StatusCard: View {
    @ObservedObject var store: ProjectStore
    let project: Project?
    var detail = false
    let add: () -> Void
    let open: () -> Void
    @Environment(\.dockLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let active = project.map(store.isActive) == true
        let busy = project.map { store.busy.contains($0.id) } == true
        let stop = active || busy
        let status = project.map(store.status) ?? "未添加"
        let action = project == nil ? "扫描目录" : stop ? "停止" : "启动"
        let diameter: CGFloat = layout.columns == 1 ? 80 : layout.compact ? 90 : 104
        DockCard(padded: false) {
            ZStack(alignment: .trailing) {
                GeometryReader { proxy in
                    let width = min(proxy.size.width * 0.48, diameter * 1.92)
                    StatusWave(active: stop).fill(ModernTheme.accent.opacity(0.13))
                        .frame(width: width).frame(maxWidth: .infinity, alignment: .trailing)
                        .animation(reduced ? nil : .easeInOut(duration: 0.24), value: stop)
                }
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 7) {
                            Image(systemName: "square.stack.3d.up.fill").font(.system(size: 17))
                                .foregroundStyle(ModernTheme.primary)
                            Text("项目状态").font(layout.heading).foregroundStyle(ModernTheme.textSecondary)
                        }
                        Spacer(minLength: 0)
                        StatusBadge(visual: .forProject(status))
                        if detail {
                            Text(project?.name ?? "开始使用")
                                .font(.system(size: layout.phone ? 21 : 24, weight: .bold))
                                .lineLimit(1).truncationMode(.middle)
                                .help(project?.name ?? "")
                        } else {
                            Button(action: open) {
                                HStack(spacing: 5) {
                                    Text(project?.name ?? "开始使用").font(.system(size: layout.phone ? 21 : 24, weight: .bold))
                                        .lineLimit(1).truncationMode(.middle)
                                    if project != nil { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)) }
                                }
                                .contentShape(Rectangle())
                            }.buttonStyle(PressStyle(cornerRadius: 8)).help(project?.name ?? "扫描项目目录")
                        }
                        Text(subtitle).font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(ModernTheme.textSecondary).lineLimit(1).truncationMode(.middle).help(subtitle)
                    }
                    Spacer(minLength: 0)
                    Button {
                        guard let project else { add(); return }
                        if stop { store.requestStop(project) } else { store.launch(project) }
                    } label: {
                        ZStack {
                            Petal().fill(ModernTheme.accent)
                            Image(systemName: project == nil ? "plus" : stop ? "stop.fill" : "play.fill")
                                .font(.system(size: diameter * 0.34, weight: .bold))
                                .foregroundStyle(ModernTheme.onFill).offset(x: stop || project == nil ? 0 : 2)
                        }
                        .frame(width: diameter, height: diameter)
                        .contentShape(Circle())
                    }
                    .buttonStyle(PressStyle(isCircle: true))
                    .accessibilityLabel(action + " " + (project?.name ?? ""))
                    .help(action + " " + (project?.name ?? ""))
                    .disabled(project.map { store.phases[$0.id] == "正在停止" || (!busy && active && !store.canStop($0)) } ?? store.scanning)
                }
                .padding(.leading, layout.h).padding(.trailing, layout.columns == 1 ? 18 : 26)
                .padding(.vertical, layout.v)
            }
        }
    }

    private var subtitle: String {
        guard let project else { return "扫描本地开发目录" }
        let ports = store.browserEndpoints(project).compactMap { URL(string: $0.url)?.port }.map { ":\($0)" }
        if !ports.isEmpty { return ports.joined(separator: "   ") }
        return ModernTheme.abbreviatedPath(project.path)
    }
}

private struct Petal: Shape {
    func path(in rect: CGRect) -> Path {
        var curve = Path()
        for point in 0...360 {
            let angle = CGFloat(point) * .pi / 180
            let radius = min(rect.width, rect.height) * (0.466 + 0.032 * cos(12 * angle))
            let next = CGPoint(x: rect.midX + radius * cos(angle), y: rect.midY + radius * sin(angle))
            if point == 0 { curve.move(to: next) } else { curve.addLine(to: next) }
        }
        curve.closeSubpath()
        return curve
    }
}

private struct StatusWave: Shape {
    var phase: CGFloat
    init(active: Bool) { phase = active ? 1 : 0 }
    var animatableData: CGFloat { get { phase } set { phase = newValue } }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to: CGPoint(x: w * (0.16 + phase * 0.23), y: 0))
        p.addCurve(to: CGPoint(x: w * (0.33 - phase * 0.27), y: h),
                   control1: CGPoint(x: -w * 0.4, y: h * 0.55), control2: CGPoint(x: w * 0.53, y: h * 0.59))
        p.addLine(to: CGPoint(x: w, y: h))
        p.addLine(to: CGPoint(x: w, y: 0))
        p.closeSubpath()
        return p
    }
}

private struct MergedMetricCard: View {
    let leftTitle: String
    let leftIcon: String
    let leftValue: Int
    let leftTotal: Int?
    let leftHistory: [Int]
    let rightTitle: String
    let rightIcon: String
    let rightValue: Int
    let rightHistory: [Int]
    @AppStorage("showTrends") private var showTrends = true
    @Environment(\.dockLayout) private var layout

    var body: some View {
        DockCard(padded: false) {
            ZStack(alignment: .bottom) {
                HStack(alignment: .top, spacing: 12) {
                    header(title: leftTitle, icon: leftIcon, value: leftValue, total: leftTotal)
                    header(title: rightTitle, icon: rightIcon, value: rightValue, total: nil)
                }
                .padding(.horizontal, layout.h).padding(.top, layout.v)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if showTrends && (!leftHistory.isEmpty || !rightHistory.isEmpty) {
                    ZStack {
                        if !rightHistory.isEmpty {
                            HistoryChart(values: rightHistory, secondary: true)
                        }
                        if !leftHistory.isEmpty {
                            HistoryChart(values: leftHistory, secondary: false)
                        }
                    }
                    .frame(height: 44)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private func header(title: String, icon: String, value: Int, total: Int?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(ModernTheme.primary)
                Text(title).font(layout.heading).foregroundStyle(ModernTheme.textSecondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(value)").font(.system(size: layout.numberSize, weight: .bold)).tracking(-0.02 * layout.numberSize)
                Text(total.map { "/ \($0)" } ?? "个").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ModernTheme.textSecondary)
            }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct MetricView: View {
    let title: String
    let icon: String
    let value: Int
    let total: Int?
    let values: [Int]
    let secondary: Bool
    var footnote: String? = nil
    @AppStorage("showTrends") private var showTrends = true
    @Environment(\.dockLayout) private var layout
    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: layout.columns == 4 ? 12 : 6) {
                HStack(spacing: 7) {
                    Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(ModernTheme.primary)
                    Text(title).font(layout.heading).foregroundStyle(ModernTheme.textSecondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(value)").font(.system(size: layout.numberSize, weight: .bold)).tracking(-0.02 * layout.numberSize)
                    Text(total.map { "/ \($0)" } ?? "个").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ModernTheme.textSecondary)
                }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if (!showTrends || values.isEmpty), let footnote {
                    Text(footnote).font(.system(size: 12)).foregroundStyle(ModernTheme.textTertiary).lineLimit(1)
                }
            }
            .padding(.horizontal, layout.h).padding(.vertical, layout.v)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if showTrends && !values.isEmpty {
                HistoryChart(values: values, secondary: secondary)
                    .frame(height: layout.columns == 4 ? 62 : 40).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct HistoryChart: View {
    let values: [Int]
    let secondary: Bool
    var body: some View {
        Canvas { context, size in
            let series = values.count == 1 ? values + values : values
            let peak = CGFloat(max(series.max() ?? 1, 1))
            let topPad: CGFloat = 4
            let bottomPad: CGFloat = 12
            let span = max(4, size.height - topPad - bottomPad)
            let points = series.enumerated().map { index, value in
                CGPoint(x: size.width * CGFloat(index) / CGFloat(max(1, series.count - 1)),
                        y: topPad + span * (1 - CGFloat(value) / peak))
            }
            guard var last = points.first else { return }
            var path = Path()
            path.move(to: last)
            for point in points.dropFirst() {
                let middle = (last.x + point.x) / 2
                path.addCurve(to: point, control1: CGPoint(x: middle, y: last.y), control2: CGPoint(x: middle, y: point.y))
                last = point
            }
            let color = ModernTheme.accent.opacity(secondary ? 0.45 : 1)
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.addLine(to: CGPoint(x: 0, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .linearGradient(Gradient(colors: [color.opacity(0.22), color.opacity(0.02)]),
                                                      startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
    }
}

struct ProjectRow: View {
    @ObservedObject var store: ProjectStore
    let project: Project
    let open: () -> Void
    let logs: () -> Void
    let edit: () -> Void
    @Environment(\.dockLayout) private var layout
    @ViewState private var hovering = false

    var body: some View {
        let busy = store.busy.contains(project.id)
        let active = store.isActive(project)
        let status = store.status(project)
        let compact = layout.available < 640
        HStack(spacing: compact ? 5 : 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    if layout.available >= 340 { ProjectIconView(name: project.name, size: compact ? 36 : 42) }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(project.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        if compact { StatusBadge(visual: .forProject(status), compact: true) }
                        else {
                            Text(ModernTheme.abbreviatedPath(project.path)).font(.system(size: 12))
                                .foregroundStyle(ModernTheme.textSecondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle()).help("\(project.name)\n\(project.path)")
            if !compact {
                if layout.available >= 800 { ServiceLinks(endpoints: store.browserEndpoints(project)) }
                StatusBadge(visual: .forProject(status)).fixedSize()
            }
            if !compact || layout.available > 385 {
                IconActionButton(icon: "terminal", size: 36, helpText: "查看 \(project.name) 的日志", action: logs)
            }
            Button {
                if busy || active { store.requestStop(project) } else { store.launch(project) }
            } label: {
                Image(systemName: busy || active ? "stop.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 36, height: 36).foregroundStyle(ModernTheme.primary)
                    .background(ModernTheme.primarySoft, in: Circle())
            }.buttonStyle(PressStyle(isCircle: true))
                .accessibilityLabel("\(busy || active ? "停止" : "启动") \(project.name)")
                .help(busy || active ? "停止项目" : "启动项目")
                .disabled(store.phases[project.id] == "正在停止" || (!busy && active && !store.canStop(project)))
            ProjectMenu(store: store, project: project, edit: edit, logs: logs)
        }
        .padding(.horizontal, compact ? 8 : 13).padding(.vertical, 8)
        .background(hovering ? ModernTheme.surfaceHover : ModernTheme.surfaceSubtle,
                    in: RoundedRectangle(cornerRadius: layout.insetRadius, style: .continuous))
        .onHover { hovering = $0 }
    }
}

struct ServiceLinks: View {
    let endpoints: [Endpoint]
    @ViewState private var hovered = false
    var body: some View {
        let items = endpoints.compactMap { endpoint -> MenuAction? in
            guard let url = URL(string: endpoint.url) else { return nil }
            return MenuAction(title: "\(endpoint.name) · \(endpoint.url)", icon: "arrow.up.right.square") { NSWorkspace.shared.open(url) }
        }
        if let first = endpoints.first, let url = URL(string: first.url) {
            if endpoints.count == 1 {
                Link(destination: url) {
                    Label(":\(String(url.port ?? (url.scheme == "https" ? 443 : 80)))", systemImage: "arrow.up.right")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(ModernTheme.primary)
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(hovered ? ModernTheme.primarySoft : .clear, in: Capsule())
                }
                .onHover { hovered = $0 }
                .help(first.url)
            } else {
                NativeMenuButton(items: items, alignment: .trailing, hoverShape: .capsule, accessibilityTitle: "打开本地服务") {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold))
                        Text("\(endpoints.count) 个地址").font(.system(size: 13, weight: .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.75)
                    }
                    .foregroundStyle(ModernTheme.primary)
                    .padding(.horizontal, 10).frame(height: 32)
                }
            }
        }
    }
}

struct ProjectMenu: View {
    @ObservedObject var store: ProjectStore
    let project: Project
    let edit: () -> Void
    let logs: () -> Void
    private var items: [MenuAction] {
        let editable = !store.isActive(project) && !store.busy.contains(project.id)
        return [
            MenuAction(title: "查看日志", icon: "terminal", action: logs),
            MenuAction(title: "重启项目", isEnabled: store.canRestart(project) && !store.busy.contains(project.id), icon: "arrow.clockwise") {
                store.requestStop(project, restart: true)
            },
            MenuAction(title: "编辑启动配置…", isEnabled: editable, icon: "pencil", action: edit),
            .separator,
            MenuAction(title: "在访达中显示", icon: "folder") { NSWorkspace.shared.open(URL(fileURLWithPath: project.path)) },
            MenuAction(title: "在终端中打开目录", icon: "apple.terminal") {
                if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                    NSWorkspace.shared.open([URL(fileURLWithPath: project.path)], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
                }
            },
            MenuAction(title: "打开日志归档目录", icon: "doc.text") { NSWorkspace.shared.open(store.logsURL) },
            .separator,
            MenuAction(title: "移除项目", role: .destructive, isEnabled: editable, icon: "trash") { store.remove(project) }
        ]
    }
    var body: some View {
        NativeMenuButton(items: items, alignment: .trailing, hoverShape: .circle, accessibilityTitle: "\(project.name) 的更多操作") {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36).contentShape(Circle()).foregroundStyle(ModernTheme.textSecondary)
        }.help("更多操作")
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 32)).foregroundStyle(ModernTheme.primary)
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(ModernTheme.textSecondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 18)
    }
}

struct ExternalList: View {
    @ObservedObject var store: ProjectStore
    let open: (Project, Bool) -> Void
    let edit: (Project) -> Void
    let add: (ExternalService) -> Void
    @Environment(\.dockLayout) private var layout

    var body: some View {
        let known = store.projects.filter(store.isExternal)
        if store.unregistered.isEmpty && known.isEmpty {
            DockCard {
                EmptyStateView(icon: "antenna.radiowaves.left.and.right", title: "未发现外部服务",
                               detail: "这里显示从终端、编辑器或 AI 工具启动的本机开发服务。")
            }
        }
        if !store.unregistered.isEmpty {
            Text("未归入项目 · \(store.unregistered.count)").font(layout.heading).padding(.leading, 8)
            ForEach(store.unregistered) { service in
                DockCard {
                    VStack(alignment: .leading, spacing: 12) {
                        let narrow = layout.available < 420
                        let headerLayout: AnyLayout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                        headerLayout {
                            HStack(spacing: 10) {
                                ProjectIconView(name: service.name, size: 38)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(service.name).font(.system(size: 16, weight: .semibold)).lineLimit(narrow ? 2 : 1).help(service.name)
                                    Text(service.source ?? "外部启动").font(.system(size: 12)).foregroundStyle(ModernTheme.textSecondary)
                                }
                                Spacer(minLength: 0)
                            }
                            HStack(spacing: 8) {
                                Button("导入") { add(service) }
                                    .buttonStyle(ModernButtonStyle(variant: .secondary, size: .xs))
                                Button("停止") { store.requestStop(service) }
                                    .buttonStyle(ModernButtonStyle(variant: .danger, size: .xs))
                                    .disabled(!service.canStop || store.stoppingServices.contains(service.launcher))
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(ModernTheme.abbreviatedPath(service.directory)).font(.system(size: 12.5))
                                .foregroundStyle(ModernTheme.textSecondary).textSelection(.enabled)
                            Text(service.summary).font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(ModernTheme.textPrimary).textSelection(.enabled)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ModernTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        ForEach(service.listeners, id: \.self) { socket in
                            if let address = socket.localURL, let url = URL(string: address) {
                                Link(destination: url) { Label(address, systemImage: "arrow.up.right.square") }
                                    .foregroundStyle(ModernTheme.primary).font(.system(size: 13.5, weight: .semibold))
                            }
                        }
                        if !service.canStop {
                            Text("共享目录、监听端口或启动器归属不明确，仅显示状态。")
                                .font(.system(size: 13)).foregroundStyle(ModernTheme.warning)
                        }
                        ForEach(service.logFiles, id: \.self) { url in
                            Button("在访达中查看 \(url.lastPathComponent)") {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            }.buttonStyle(ModernButtonStyle(variant: .secondary, size: .xs))
                        }
                    }
                }
            }
        }
        if !known.isEmpty {
            DockCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已关联项目 · \(known.count)").font(layout.heading).padding(.bottom, 6)
                    ForEach(known) { item in
                        ProjectRow(store: store, project: item, open: { open(item, false) },
                                   logs: { open(item, true) }, edit: { edit(item) })
                    }
                }
            }
        }
    }
}
