import SwiftUI
import AppKit

struct ModernProjectDetail: View {
    @ObservedObject var store: ProjectStore
    let project: Project
    @Binding var showingLogs: Bool
    let onEdit: () -> Void
    @Environment(\.dockLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewState private var expanded = false
    @ViewState private var customHeight = AppConfiguration.defaultLogDrawerHeight
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let available = proxy.size.height
            let initial = layout.phone ? available * (expanded ? 0.90 : 0.56) : customHeight
            let height = min(available * 0.94, max(min(AppConfiguration.minLogDrawerHeight, available * 0.56), initial + drag))
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: layout.gap) {
                        OverviewStrip(store: store, project: project, detail: true) { }
                        if let notice = store.notices[project.id] {
                            Label(notice, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 14)).foregroundStyle(ModernTheme.danger)
                                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                .background(ModernTheme.dangerBg, in: RoundedRectangle(cornerRadius: layout.insetRadius))
                                .textSelection(.enabled)
                        }
                        DockCard {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("项目目录").font(layout.heading)
                                    Spacer()
                                    IconActionButton(icon: "folder", size: 36, helpText: "在访达中打开项目") {
                                        NSWorkspace.shared.open(URL(fileURLWithPath: project.path))
                                    }
                                    if store.isActive(project) {
                                        Button("重启") { store.requestStop(project, restart: true) }
                                            .disabled(!store.canRestart(project) || store.busy.contains(project.id))
                                            .buttonStyle(ModernButtonStyle(variant: .secondary, size: .small))
                                    } else {
                                        IconActionButton(icon: "pencil", title: "编辑", size: 36, helpText: "编辑启动配置", action: onEdit)
                                            .disabled(store.busy.contains(project.id))
                                    }
                                }
                                Text(ModernTheme.abbreviatedPath(project.path))
                                    .font(.system(size: 14)).textSelection(.enabled).foregroundStyle(ModernTheme.textSecondary)
                                if let started = store.startedAt(project) {
                                    Text("启动于 " + started.formatted(date: .abbreviated, time: .standard))
                                        .font(.system(size: 12)).foregroundStyle(ModernTheme.textSecondary)
                                }
                                if !project.note.isEmpty {
                                    Text(project.note).font(.system(size: 13)).foregroundStyle(ModernTheme.textSecondary).textSelection(.enabled)
                                }
                            }
                        }
                        ForEach(project.enabledUnits) { unit in
                            ServiceCard(store: store, project: project, unit: unit)
                        }
                    }
                    .frame(maxWidth: layout.maxWidth)
                    .padding(.horizontal, layout.margin).padding(.top, 6)
                    .padding(.bottom, layout.phone && !showingLogs ? 104 : 24)
                    .frame(maxWidth: .infinity)
                    .hideScrollBars()
                }
                .scrollIndicators(.hidden)
                if showingLogs {
                    VStack(spacing: 0) {
                        Button {
                            withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) {
                                expanded.toggle()
                                customHeight = expanded ? available * 0.82 : AppConfiguration.defaultLogDrawerHeight
                            }
                        } label: {
                            Capsule().fill(ModernTheme.textTertiary.opacity(0.6)).frame(width: 44, height: 4)
                                .frame(maxWidth: .infinity).frame(height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle(cornerRadius: 8))
                        .accessibilityLabel(expanded ? "缩小日志面板" : "展开日志面板")
                        .help("拖动调整日志面板，点击切换高度")
                        .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                            .updating($drag) { value, state, _ in state = -value.translation.height }
                            .onEnded { value in
                                if layout.phone { expanded = value.translation.height < 0 }
                                else { customHeight = max(AppConfiguration.minLogDrawerHeight, min(available * 0.94, initial - value.translation.height)) }
                            })
                        EnhancedLogViewer(store: store, project: project, onClose: { showingLogs = false })
                    }
                    .frame(height: height)
                    .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(ModernTheme.surface)
                        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .strokeBorder(ModernTheme.border.opacity(0.4), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.14), radius: 14, y: -4))
                    .padding(.horizontal, layout.phone ? 0 : 10).padding(.bottom, layout.phone ? 0 : 8)
                } else if !layout.phone {
                    LogBarTrigger { showingLogs = true }
                }
            }
        }
    }
}

private struct LogBarTrigger: View {
    let open: () -> Void
    @ViewState private var hovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: "terminal").foregroundStyle(ModernTheme.primary)
                Text("日志与运行记录").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("⌘L").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ModernTheme.textSecondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(ModernTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Image(systemName: "chevron.up").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ModernTheme.textSecondary)
            }
            .padding(.horizontal, 22).frame(height: 44)
            .background(hovered ? ModernTheme.surfaceSubtle : ModernTheme.surface)
            .overlay(alignment: .top) { Rectangle().fill(ModernTheme.border.opacity(0.45)).frame(height: 0.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(cornerRadius: 0))
        .onHover { hovered = $0 }
    }
}

private struct ServiceCard: View {
    @ObservedObject var store: ProjectStore
    let project: Project
    let unit: LaunchUnit
    @Environment(\.dockLayout) private var layout
    @ViewState private var showConfig = false
    var body: some View {
        let active = store.isActive(unit)
        let busy = store.busy.contains(project.id)
        DockCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(unit.name).font(.system(size: 17, weight: .semibold)).lineLimit(1).help(unit.name)
                    Spacer(minLength: 4)
                    if active && !busy && store.canStop(unit) {
                        IconActionButton(icon: "arrow.clockwise", size: 36, helpText: "重启启动项") {
                            store.requestStop(project, only: unit.id, restart: true)
                        }
                    }
                    Button(active ? "停止" : "启动") {
                        if active { store.requestStop(project, only: unit.id) } else { store.launch(project, only: unit.id) }
                    }
                    .buttonStyle(ModernButtonStyle(variant: active ? .danger : .secondary, size: .small))
                    .disabled(busy || (active && !store.canStop(unit)))
                }
                if let pid = store.processID(unit) {
                    Text("\(store.isExternal(unit) ? "外部运行" : "DevDock 托管") · PID \(String(pid))")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(ModernTheme.textSecondary)
                }
                ForEach(store.services(for: unit)) { service in
                    VStack(alignment: .leading, spacing: 5) {
                        Text((service.source.map { $0 + " · " } ?? "") + service.summary)
                        Text(ModernTheme.abbreviatedPath(service.directory))
                        if service.canStop {
                            let related = store.services(for: unit).filter { $0.launcher == service.launcher }
                            Button(related.count > 1 ? "停止同组 \(related.count) 个服务…" : "停止此服务…") { store.requestStop(service) }
                                .buttonStyle(ModernButtonStyle(variant: .danger, size: .xs))
                                .disabled(busy || store.stoppingServices.contains(service.launcher))
                        } else {
                            Text("无法确认唯一启动器或共享端口归属，仅显示监听信息。").foregroundStyle(ModernTheme.warning)
                        }
                    }.font(.system(size: 13)).foregroundStyle(ModernTheme.textSecondary).textSelection(.enabled)
                }
                ForEach(store.displayedServices(unit)) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(group.role.label).font(layout.heading)
                            Spacer()
                            if !group.pids.isEmpty {
                                Text("PID " + group.pids.map(String.init).joined(separator: ", "))
                                    .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                            }
                        }.foregroundStyle(ModernTheme.textSecondary)
                        ForEach(group.endpoints) { endpoint in
                            EndpointRow(endpoint: endpoint, state: store.endpointStates[endpoint.id] ?? .stopped)
                        }
                    }.padding(14).background(ModernTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: layout.insetRadius, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { showConfig.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .rotationEffect(.degrees(showConfig ? 90 : 0))
                            Text("启动配置")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(ModernTheme.textSecondary)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(cornerRadius: 8))
                    if showConfig {
                        VStack(alignment: .leading, spacing: 6) {
                            configLine("目录", ModernTheme.abbreviatedPath(project.resolved(unit.directory)))
                            configLine("命令", unit.command)
                            if unit.detached && !unit.stopCommand.isEmpty { configLine("停止", unit.stopCommand) }
                            if !unit.logFile.isEmpty { configLine("日志", unit.logFile) }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ModernTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
        }
    }

    private func configLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(ModernTheme.textTertiary).frame(width: 32, alignment: .leading)
            Text(value).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(ModernTheme.textSecondary).textSelection(.enabled)
        }
    }
}

private struct EndpointRow: View {
    let endpoint: Endpoint
    let state: EndpointState
    @Environment(\.dockLayout) private var layout
    @ViewState private var copied = false
    var body: some View {
        let stack = layout.columns == 1 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        stack {
            VStack(alignment: .leading, spacing: 4) {
                Text(endpoint.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).help(endpoint.name)
                if state.isOwned, let url = URL(string: endpoint.url) {
                    Link(endpoint.url, destination: url).foregroundStyle(ModernTheme.primary)
                } else { Text(endpoint.url).foregroundStyle(ModernTheme.textSecondary).textSelection(.enabled) }
            }.font(.system(size: 13, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                StatusBadge(visual: .forEndpoint(state))
                if layout.columns == 1 { Spacer() }
                IconActionButton(icon: copied ? "checkmark" : "doc.on.doc", size: 36, helpText: "复制地址") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(endpoint.url, forType: .string)
                    copied = true
                    Task { try? await Task.sleep(nanoseconds: 1_000_000_000); copied = false }
                }
            }
        }.frame(minHeight: 44)
    }
}
