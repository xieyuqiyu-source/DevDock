import AppKit
import Combine
import SwiftUI

@MainActor
final class ProjectStore: ObservableObject {
    @Published var projects: [Project] = []
    @Published var endpointStates: [String: EndpointState] = [:]
    @Published var endpointActivity: [String: EndpointActivity] = [:]
    @Published var discoveredEndpoints: [UUID: [Endpoint]] = [:]
    @Published var phases: [UUID: String] = [:]
    @Published var notices: [UUID: String] = [:]
    @Published var busy: Set<UUID> = []
    @Published var error: String?
    @Published var revision = 0
    @Published var scanning = false
    @Published private var external: [UUID: [ProcessIdentity]] = [:]
    @Published private(set) var services: [ExternalService] = []
    @Published private(set) var events: [UUID: [ActivityEvent]] = [:]
    @Published private(set) var samples: [RuntimeSample] = []
    @Published private(set) var stoppingServices: Set<ProcessIdentity> = []
    @Published var confirmation: StopConfirmation?
    @Published private(set) var scanFailed = false

    struct RuntimeSample: Equatable {
        let projects: Int
        let ports: Int
        var byProject: [UUID: Counts] = [:]
        struct Counts: Equatable { let units: Int; let ports: Int }
    }

    func portCount(_ project: Project) -> Int {
        Set(browserEndpoints(project).compactMap { endpoint in
            URL(string: endpoint.url).map { $0.port ?? ($0.scheme == "https" ? 443 : 80) }
        }).count
    }

    /// Keep UI fixtures independent of other development servers running on this Mac.
    func preparePreview(servers: [ExternalService] = []) {
        services = servers
        let firstID = projects.first?.id
        let portSeries = [0, 0, 1, 2, 2, 4, 2, 3, 3, 4, 4, 6, 5, 3, 2, 2]
        let unitSeries = [0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]
        let projectPorts = [0, 0, 1, 1, 2, 2, 1, 2, 2, 2, 2, 3, 2, 2, 2, 2]
        samples = [0, 0, 1, 1, 2, 2, 1, 1, 1, 2, 2, 3, 2, 2, 1, 1].enumerated().map { index, count in
            let byProject = firstID.map { [$0: RuntimeSample.Counts(units: unitSeries[index], ports: projectPorts[index])] } ?? [:]
            return RuntimeSample(projects: count, ports: portSeries[index], byProject: byProject)
        }
    }

    var unregistered: [ExternalService] { services.filter { $0.owner == nil } }
    var portCount: Int {
        var ports = Set(unregistered.flatMap(\.ports))
        for project in projects {
            for endpoint in browserEndpoints(project) {
                if let url = URL(string: endpoint.url) { ports.insert(url.port ?? (url.scheme == "https" ? 443 : 80)) }
            }
        }
        return ports.count
    }

    func services(for unit: LaunchUnit) -> [ExternalService] { services.filter { $0.owner == unit.id } }
    func isExternal(_ unit: LaunchUnit) -> Bool { external[unit.id] != nil || !services(for: unit).isEmpty }
    func isExternal(_ project: Project) -> Bool { project.enabledUnits.contains(where: isExternal) }

    private func record(_ project: Project, _ message: String, failed: Bool = false) {
        var recent = events[project.id] ?? []
        recent.append(ActivityEvent(message: message, failed: failed))
        events[project.id] = Array(recent.suffix(300))
    }

    let support: URL
    var configURL: URL { support.appendingPathComponent("projects.json") }
    var logsURL: URL { support.appendingPathComponent("Logs", isDirectory: true) }
    private var commands: [UUID: RunningCommand] = [:]
    private var ownedDetached: [UUID: Int32] = [:]
    private var operations: [UUID: Task<Void, Never>] = [:]
    private var operationTokens: [UUID: UUID] = [:]
    private var monitor: Task<Void, Never>?
    private var environment: [String: String]?
    private var persistenceBlocked = false
    private var shuttingDown = false
    private var ownershipVersion = 0
    private var refreshTicket = 0
    let helperURL: URL

    init(support: URL? = nil, helperURL: URL? = nil, seed: Bool = true, monitor: Bool = true) {
        self.support = support ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DevDock", isDirectory: true)
        self.helperURL = helperURL ?? Bundle.main.executableURL!
        do {
            try FileManager.default.createDirectory(at: self.support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if FileManager.default.fileExists(atPath: configURL.path) {
                projects = try JSONDecoder().decode([Project].self, from: Data(contentsOf: configURL))
                try validateIDs(projects)
            } else if seed {
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                projects = ["/Documents/Game/wlsg-v2/君陌助手", "/Documents/Work/football", "/Documents/Work/hospital-assistant-go"]
                    .compactMap { Discovery.project(at: URL(fileURLWithPath: home + $0)) }
                try save()
            }
        } catch {
            self.error = "无法读取项目配置，原文件已保留：\(error.localizedDescription)"
            persistenceBlocked = true
        }
        if monitor {
            startMonitor()
        }
    }

    deinit { monitor?.cancel() }

    private func startMonitor() {
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: UInt64(AppConfiguration.processRefreshInterval * 1_000_000_000))
            }
        }
    }

    func resumeAfterCancelledQuit() {
        shuttingDown = false
        startMonitor()
    }

    private func validateIDs(_ projects: [Project]) throws {
        let ids = projects.map(\.id)
        let units = projects.flatMap(\.units).map(\.id)
        let endpoints = projects.flatMap(\.units).flatMap(\.endpoints).map(\.id)
        guard Set(ids).count == ids.count, Set(units).count == units.count, Set(endpoints).count == endpoints.count else {
            throw AppError.message("配置中有重复的项目或启动项 ID。")
        }
    }

    func save() throws {
        guard !persistenceBlocked else { throw AppError.message("配置文件读取失败，请先修复或移走 projects.json 后重新打开应用。") }
        try validateIDs(projects)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(projects).write(to: configURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
    }

    func update(_ project: Project) throws {
        try project.validate()
        guard !isActive(project), !busy.contains(project.id) else { throw AppError.message("请先停止项目，再修改启动配置。") }
        let previous = projects
        if let index = projects.firstIndex(where: { $0.id == project.id }) { projects[index] = project }
        else { projects.append(project) }
        do { try save() } catch { projects = previous; throw error }
    }

    func remove(_ project: Project) {
        guard !isActive(project), !busy.contains(project.id) else { error = "请先停止项目，再移除。"; return }
        let previous = projects
        projects.removeAll { $0.id == project.id }
        do { try save() } catch { projects = previous; self.error = error.localizedDescription }
    }

    func moveProjects(from offsets: IndexSet, to destination: Int) {
        guard offsets.allSatisfy({ projects.indices.contains($0) }),
              (0...projects.count).contains(destination) else { return }
        let previous = projects
        projects.move(fromOffsets: offsets, toOffset: destination)
        do { try save() } catch { projects = previous; self.error = error.localizedDescription }
    }

    func browserEndpoints(_ project: Project) -> [Endpoint] {
        var seen = Set<String>()
        return project.enabledUnits.flatMap { displayedEndpoints($0) }.filter { endpoint in
            guard endpointStates[endpoint.id]?.isOwned == true,
                  let url = URL(string: endpoint.url),
                  ["http", "https"].contains(url.scheme ?? ""),
                  ["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host ?? "") else { return false }
            return seen.insert(endpoint.url).inserted
        }
    }

    func importFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择项目或项目总目录"
        panel.prompt = "扫描项目"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        scanning = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { urls.flatMap { Discovery.scan($0) } }.value
            let previous = projects
            for project in found where !projects.contains(where: { $0.path == project.path }) { projects.append(project) }
            do { try save() } catch { projects = previous; self.error = error.localizedDescription }
            scanning = false
            if found.isEmpty { error = "没有发现可用的开发入口。可用“手动添加”配置启动命令。" }
        }
    }

    func isActive(_ project: Project) -> Bool { project.units.contains { isActive($0) } }
    func isActive(_ unit: LaunchUnit) -> Bool { isManaged(unit) || isExternal(unit) }
    func canStop(_ unit: LaunchUnit) -> Bool { isActive(unit) && services(for: unit).allSatisfy(\.canStop) }
    func canStop(_ project: Project) -> Bool { isActive(project) && project.units.filter(isActive).allSatisfy(canStop) }
    func canRestart(_ project: Project) -> Bool { canStop(project) }
    private func isManaged(_ unit: LaunchUnit) -> Bool {
        if ownedDetached[unit.id] != nil { return true }
        if let command = commands[unit.id] { return !command.exited || command.groupAlive }
        return false
    }

    func status(_ project: Project) -> String {
        if busy.contains(project.id) { return phases[project.id] ?? "处理中" }
        if isActive(project) {
            if notices[project.id] != nil { return "需要关注" }
            if project.enabledUnits.contains(where: { !services(for: $0).isEmpty }) { return "外部监听" }
            if project.enabledUnits.contains(where: { external[$0.id]?.isEmpty == false }) { return "外部运行" }
            let endpoints = project.endpoints
            if endpoints.isEmpty { return "运行中" }
            return endpoints.allSatisfy { endpointStates[$0.id] == .ready } ? "已就绪" : "部分服务未就绪"
        }
        if project.endpoints.contains(where: { if case .occupied = endpointStates[$0.id] { return true }; return false }) { return "端口被占用" }
        if notices[project.id] != nil { return "启动失败" }
        return "已停止"
    }

    var activeCount: Int { projects.filter { isActive($0) }.count }
    // 外部监听不归 DevDock 托管，更新不会停止它们。
    var canRestartForUpdate: Bool {
        !shuttingDown && !hasManagedServices && busy.isEmpty && stoppingServices.isEmpty
    }

    var hasManagedServices: Bool { projects.contains { $0.units.contains(where: isManaged) } }
    private var managedRoots: Set<Int32> {
        Set(commands.values.filter { !$0.exited || $0.groupAlive }.map(\.pid)).union(ownedDetached.values)
    }

    private func inventory(_ snapshot: ProcessSnapshot) async -> RuntimeInventory {
        let configured = projects
        let roots = managedRoots
        let active = Set(configured.flatMap(\.units).filter(isManaged).map(\.id))
        return await Task.detached(priority: .utility) {
            RuntimeInventory(snapshot, projects: configured, managed: roots, managedUnits: active)
        }.value
    }

    func launch(_ project: Project, only: UUID? = nil) {
        guard !shuttingDown, !busy.contains(project.id) else { return }
        busy.insert(project.id)
        notices[project.id] = nil
        phases[project.id] = "正在启动"
        record(project, "请求启动")
        let token = UUID()
        operationTokens[project.id] = token
        operations[project.id] = Task {
            do { try await start(project, only: only) }
            catch is CancellationError { }
            catch { notices[project.id] = error.localizedDescription; record(project, error.localizedDescription, failed: true) }
            if operationTokens[project.id] == token {
                busy.remove(project.id)
                phases[project.id] = nil
                operations[project.id] = nil
            }
            revision += 1
        }
    }

    private func start(_ project: Project, only: UUID?) async throws {
        try project.validate()
        if environment == nil { environment = await System.shellEnvironment() }
        for unit in project.enabledUnits where only == nil || unit.id == only {
            try Task.checkCancellation()
            guard !isManaged(unit) else { continue }
            phases[project.id] = "正在启动 · \(unit.name)"
            guard let snapshot = await System.processSnapshot() else {
                throw AppError.message("无法检查现有进程，请稍后重试。")
            }
            try Task.checkCancellation()
            let scan = await inventory(snapshot)
            try Task.checkCancellation()
            if scan.launchers[unit.id] != nil || !scan.listeners(for: unit).isEmpty {
                record(project, "\(unit.name) 已在外部运行，跳过重复启动")
                continue
            }
            external[unit.id] = nil
            services.removeAll { $0.owner == unit.id }
            if unit.detached, System.ownedPID(project: project, unit: unit) != nil {
                throw AppError.message("\(unit.name) 的 PID 文件指向正在运行的进程，但无法确认归属。")
            }
            for endpoint in unit.endpoints {
                if case .occupied(let pid) = snapshot.state(for: endpoint, owned: []) {
                    endpointStates[endpoint.id] = .occupied(pid)
                    throw AppError.message("\(endpoint.name) 的地址已被 PID \(pid) 占用：\(endpoint.url)。")
                }
            }
            try Task.checkCancellation()
            let command = try RunningCommand(command: unit.command, directory: project.resolved(unit.directory),
                                             environment: environment ?? [:], logURL: newLogURL(project, unit), helperURL: helperURL)
            commands[unit.id] = command
            record(project, "\(unit.name) 已启动 · PID \(command.pid)")
            ownershipVersion += 1
            discoveredEndpoints[unit.id] = nil
            for endpoint in unit.endpoints { endpointStates[endpoint.id] = .stopped }
            revision += 1
            if unit.detached {
                for _ in 0..<AppConfiguration.serviceCheckRetries {
                    // Register a daemon even if the user clicked Stop while its build was running.
                    if let pid = System.ownedPID(project: project, unit: unit) { registerDaemon(pid, for: unit.id) }
                    try Task.checkCancellation()
                    if command.exited { break }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                if !command.exited { throw AppError.message("\(unit.name) 的后台启动命令超过 120 秒，可停止后查看日志。") }
                guard command.exitCode == 0 else { throw AppError.message("\(unit.name) 启动命令退出（\(command.exitCode ?? -1)），请查看启动日志。") }
                // The launcher can exit before nohup has exec'd the configured daemon.
                // Keep checking executable ownership; never accept the PID file alone.
                for _ in 0..<AppConfiguration.daemonLaunchCheckRetries {
                    if let pid = System.ownedPID(project: project, unit: unit) {
                        registerDaemon(pid, for: unit.id)
                        break
                    }
                    try Task.checkCancellation()
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                guard let pid = System.ownedPID(project: project, unit: unit) else {
                    throw AppError.message("\(unit.name) 未找到匹配的后台进程，请检查 PID 文件和可执行文件配置。")
                }
                registerDaemon(pid, for: unit.id)
            }
            if !unit.endpoints.isEmpty {
                phases[project.id] = "等待服务就绪 · \(unit.name)"
                var ready = false
                let deadline = Date().addingTimeInterval(AppConfiguration.serviceReadyTimeout)
                while Date() < deadline {
                    try Task.checkCancellation()
                    await refresh()
                    if unit.endpoints.allSatisfy({ endpointStates[$0.id] == .ready }) { ready = true; break }
                    if !unit.detached, command.exited, !command.groupAlive {
                        throw AppError.message("\(unit.name) 的启动脚本已退出（\(command.exitCode ?? -1)），请查看日志。")
                    }
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
                if !ready { throw AppError.message("\(unit.name) 尚未通过服务检查，已启动的进程保留供排查。检查日志或点击停止。") }
            } else if !unit.detached {
                try await Task.sleep(nanoseconds: 300_000_000)
                if command.exited, !command.groupAlive { throw AppError.message("启动脚本已退出（\(command.exitCode ?? -1)）。若脚本会自行后台运行，请在配置中启用后台模式并填写 PID、停止命令。") }
            }
        }
        await refresh()
    }

    private func selection(_ project: Project, only: UUID?) -> ExternalSelection {
        let ids = Set(project.enabledUnits.filter { only == nil || $0.id == only }.map(\.id))
        return ExternalSelection(roots: external.filter { ids.contains($0.key) },
                                 services: services.filter { $0.owner.map(ids.contains) == true })
    }

    func requestStop(_ project: Project, only: UUID? = nil, restart: Bool = false) {
        let selected = selection(project, only: only)
        if selected.isEmpty {
            stop(project, only: only, restart: restart, approved: selected)
        } else {
            let action = restart ? "停止并按项目配置重启" : "停止"
            confirmation = StopConfirmation(title: "\(action)「\(project.name)」？",
                details: "包含外部进程及其子进程。停止前会重新核对身份。\n\(selected.details)") { [weak self] in
                self?.stop(project, only: only, restart: restart, approved: selected)
            }
        }
    }

    func requestStopAll() {
        let targets = projects.filter { canStop($0) && !busy.contains($0.id) }.map { ($0, selection($0, only: nil)) }
        let details = targets.map { project, picked in
            picked.isEmpty ? project.name : "\(project.name) · 外部\n\(picked.details)"
        }.joined(separator: "\n")
        confirmation = StopConfirmation(title: "停止这 \(targets.count) 个项目？", details: details) { [weak self] in
            for (project, selected) in targets { self?.stop(project, approved: selected) }
        }
    }

    func requestStop(_ service: ExternalService) {
        guard service.canStop else { return }
        let related = services.filter { $0.launcher == service.launcher && $0.owner == service.owner }
        confirmation = StopConfirmation(title: "停止「\(service.name)」的外部服务？",
            details: "\(service.directory)\n" + related.map(\.summary).joined(separator: "\n") +
                "\n将停止启动进程 \(service.launcher.pid) 及其服务子进程。") { [weak self] in
            Task { await self?.stopServices(related) }
        }
    }

    func stopServices(_ selected: [ExternalService]) async {
        guard let first = selected.first, selected.allSatisfy({ $0.owner == first.owner && $0.canStop && $0.launcher == first.launcher }),
              !stoppingServices.contains(first.launcher), !shuttingDown else { return }
        stoppingServices.insert(first.launcher)
        defer { stoppingServices.remove(first.launcher) }
        guard let snapshot = await System.processSnapshot() else { error = "无法获取进程列表，请重试。"; return }
        let scan = await inventory(snapshot)
        let current = scan.services.filter { $0.launcher == first.launcher }
        guard selected.count == current.count, selected.allSatisfy({ item in current.contains(where: item.matches) }),
              first.launcher.isAlive else {
            error = "服务身份或监听端口已变化。请刷新后再确认。"
            await refresh()
            return
        }
        if let project = projects.first(where: { $0.units.contains { $0.id == first.owner } }) {
            guard !busy.contains(project.id) else { error = "项目正在执行其他操作。"; return }
            record(project, "请求停止外部服务 · \(first.summary)")
        }
        if !(await System.stopExternal([first.launcher], in: snapshot)) {
            error = "服务未能完全退出，请检查启动器或进程权限。"
        }
        await refresh()
        if scanFailed {
            error = "无法复核服务状态，请刷新。"
        } else if services.contains(where: { current in selected.contains { $0.directory == current.directory && !$0.ports.filter(current.ports.contains).isEmpty } }) {
            error = "该目录仍有服务监听原端口，可能已由其他工具重新启动。"
        }
    }

    func stop(_ project: Project, only: UUID? = nil, restart: Bool = false, approved: ExternalSelection? = nil) {
        guard projects.contains(project), !shuttingDown, phases[project.id] != "正在停止" else { return }
        let approved = approved ?? selection(project, only: only)
        record(project, restart ? "请求重启" : "请求停止")
        let previous = operations[project.id]
        previous?.cancel()
        busy.insert(project.id)
        phases[project.id] = "正在停止"
        let token = UUID()
        operationTokens[project.id] = token
        let operation = Task {
            await previous?.value
            busy.insert(project.id)
            phases[project.id] = "正在停止"
            await stopUnits(project, only: only, approved: approved)
            if let message = notices[project.id] { record(project, message, failed: true) }
            else { record(project, only == nil ? "项目已停止" : "启动项已停止") }
            if operationTokens[project.id] == token {
                busy.remove(project.id)
                phases[project.id] = nil
                operations[project.id] = nil
            }
            revision += 1
            if restart && notices[project.id] == nil { launch(project, only: only) }
        }
        operations[project.id] = operation
    }

    private func stopUnits(_ project: Project, only: UUID?, approved: ExternalSelection? = nil) async {
        ownershipVersion += 1
        notices[project.id] = nil
        for unit in project.units.reversed() where only == nil || unit.id == only {
            let selected = approved?.forUnit(unit.id)
            var outside: ProcessIdentity?
            let supervised = Discovery.autoGameEntry(in: project.resolved(unit.directory), unit: unit) != nil
            if selected?.isEmpty == false || (supervised && isManaged(unit)) {
                guard let snapshot = await System.processSnapshot() else {
                    notices[project.id] = "无法核对 \(unit.name) 的进程，请稍后重试。"
                    continue
                }
                var launchers: [ProcessIdentity] = []
                if let selected, !selected.isEmpty {
                    let scan = await inventory(snapshot)
                    var current = ExternalSelection(roots: [:], services: scan.listeners(for: unit))
                    current.roots[unit.id] = scan.launchers[unit.id]
                    guard selected.matches(current), selected.services.allSatisfy({ service in
                        scan.services.allSatisfy { $0.launcher != service.launcher || $0.owner == unit.id }
                    }) else {
                        notices[project.id] = "\(unit.name) 的外部进程、端口或归属已变化，请刷新后再确认。"
                        continue
                    }
                    launchers = selected.roots[unit.id] ?? []
                    launchers += Set(selected.services.map(\.launcher))
                }
                if supervised {
                    if let command = commands[unit.id], !command.exited, let root = ProcessIdentity(command.pid) {
                        launchers.append(root)
                    }
                    guard !launchers.isEmpty, await System.stopExternal(launchers, in: snapshot, supervised: true) else {
                        notices[project.id] = "\(unit.name) 仍在安全收尾，或无法确认唯一的启动器。未强制结束。"
                        continue
                    }
                } else if unit.detached {
                    outside = launchers.first
                } else if !launchers.isEmpty, !(await System.stopExternal(launchers, in: snapshot)) {
                    notices[project.id] = "\(unit.name) 的外部进程尚未停止。"
                    continue
                }
            }
            if unit.detached {
                // Respect the configured stop protocol before cleaning up a completed
                // launcher's group. A still-running launcher must not spawn a new daemon.
                if let command = commands[unit.id], !command.exited { await command.stop() }
                if let pid = outside?.pid ?? ownedDetached[unit.id] ?? (commands[unit.id] != nil ? System.ownedPID(project: project, unit: unit) : nil) {
                    if System.ownedPID(project: project, unit: unit) == pid, outside?.isAlive != false {
                        do {
                            let command = try RunningCommand(command: unit.stopCommand, directory: project.resolved(unit.directory), environment: environment ?? ProcessInfo.processInfo.environment,
                                logURL: newLogURL(project, unit, suffix: "stop"), helperURL: helperURL)
                            for _ in 0..<150 {
                                if command.exited { break }
                                try? await Task.sleep(nanoseconds: 100_000_000)
                            }
                            if !command.exited { await command.stop() }
                            if let outside {
                                for _ in 0..<20 where outside.isAlive { try? await Task.sleep(nanoseconds: 100_000_000) }
                            }
                            if outside?.isAlive ?? (System.ownedPID(project: project, unit: unit) == pid) {
                                notices[project.id] = "\(unit.name) 未能停止，请查看日志或使用项目停止命令。"
                                continue
                            }
                        } catch { notices[project.id] = error.localizedDescription; continue }
                    } else if outside?.isAlive == true {
                        notices[project.id] = "\(unit.name) 的 PID 文件已变化，无法安全停止。"
                        continue
                    }
                    ownedDetached[unit.id] = nil
                }
                if let command = commands[unit.id], command.groupAlive { await command.stop() }
            } else if !supervised, let command = commands[unit.id] { await command.stop() }
            commands[unit.id] = nil
            external[unit.id] = nil
            services.removeAll { $0.owner == unit.id }
            discoveredEndpoints[unit.id] = nil
            ownershipVersion += 1
        }
        await refresh()
        if approved != nil, notices[project.id] == nil,
           scanFailed || project.units.contains(where: { (only == nil || $0.id == only) && isActive($0) }) {
            notices[project.id] = scanFailed ? "无法复核停止结果，请刷新。" : "仍有进程在运行，可能由外部工具重新启动。请核对后再操作。"
        }
    }

    func shutdown() async {
        shuttingDown = true
        monitor?.cancel()
        let pending = Array(operations.values)
        for operation in pending { operation.cancel() }
        for operation in pending { await operation.value }
        for project in projects where project.units.contains(where: isManaged) {
            await stopUnits(project, only: nil)
        }
    }

    func displayedEndpoints(_ unit: LaunchUnit) -> [Endpoint] {
        unit.endpoints + (discoveredEndpoints[unit.id] ?? [])
    }

    func displayedServices(_ unit: LaunchUnit) -> [ServiceGroup] {
        ServiceGroup.group(configured: unit.endpoints, discovered: discoveredEndpoints[unit.id] ?? [],
                           activity: endpointActivity.filter { endpointStates[$0.key]?.isOwned == true })
    }

    private func registerDaemon(_ pid: Int32, for unit: UUID) {
        if ownedDetached[unit] != pid { ownedDetached[unit] = pid; ownershipVersion += 1 }
    }

    private func ownedPIDs(_ project: Project, _ unit: LaunchUnit, in snapshot: ProcessSnapshot, external: [ProcessIdentity], observed: [ProcessIdentity]) -> Set<Int32> {
        let group = commands[unit.id].flatMap { $0.groupAlive ? $0.pid : nil }
        let daemon = ownedDetached[unit.id].flatMap { System.ownedPID(project: project, unit: unit) == $0 ? $0 : nil }
        var pids = snapshot.ownedPIDs(group: group, daemon: daemon)
        for run in external { pids.formUnion(snapshot.ownedPIDs(group: nil, daemon: run.pid)) }
        return pids.union(observed.map(\.pid))
    }

    func refresh() async {
        refreshTicket += 1
        let ticket = refreshTicket
        let version = ownershipVersion
        let scannedProjects = projects
        guard let before = await System.processSnapshot() else {
            if ticket == refreshTicket { invalidateScan() }
            return
        }
        let initial = await inventory(before)
        var probes: [Endpoint] = []
        for project in scannedProjects {
            for unit in project.enabledUnits where !unit.endpoints.isEmpty {
                let owned = ownedPIDs(project, unit, in: before, external: initial.launchers[unit.id] ?? [],
                                      observed: initial.listeners(for: unit).map(\.id))
                probes += unit.endpoints.filter { before.state(for: $0, owned: owned) == .listening }
            }
        }
        var probeOwners: [String: Set<ProcessIdentity>] = [:]
        for endpoint in probes { probeOwners[endpoint.id] = before.identities(for: endpoint) }
        let responses = await withTaskGroup(of: (String, Bool).self) { group in
            for endpoint in probes { group.addTask { (endpoint.id, await System.healthy(endpoint)) } }
            var values: [String: Bool] = [:]
            for await (id, value) in group { values[id] = value }
            return values
        }
        // Recheck ownership after HTTP: another process may have taken over the port meanwhile.
        let finalSnapshot = probes.isEmpty ? before : await System.processSnapshot()
        guard ticket == refreshTicket, version == ownershipVersion, scannedProjects == projects else { return }
        guard let after = finalSnapshot else { invalidateScan(); return }
        let scan = probes.isEmpty ? initial : await inventory(after)
        guard ticket == refreshTicket, version == ownershipVersion, scannedProjects == projects else { return }
        scanFailed = false
        let outside = scan.launchers
        var states: [String: EndpointState] = [:]
        var activity: [String: EndpointActivity] = [:]
        var discovered: [UUID: [Endpoint]] = [:]
        func recordEndpoint(_ endpoint: Endpoint, owned: Set<Int32>, checkHTTP: Bool) {
            let state = after.state(for: endpoint, owned: owned)
            if checkHTTP, state == .listening, let expected = probeOwners[endpoint.id], expected == after.identities(for: endpoint) {
                states[endpoint.id] = responses[endpoint.id] == true ? .ready : .unready
            } else {
                states[endpoint.id] = state
            }
            if state.isOwned { activity[endpoint.id] = after.activity(for: endpoint, owned: owned) }
        }
        for project in scannedProjects {
            for unit in project.enabledUnits {
                let owned = ownedPIDs(project, unit, in: after, external: outside[unit.id] ?? [],
                                      observed: scan.listeners(for: unit).map(\.id))
                for endpoint in unit.endpoints {
                    recordEndpoint(endpoint, owned: owned, checkHTTP: true)
                }
                var addresses = Set<String>()
                for listener in after.listeners where owned.contains(listener.pid) {
                    guard let url = listener.localURL, !addresses.contains(url),
                          !unit.endpoints.contains(where: { listener.matches($0.url) }) else { continue }
                    addresses.insert(url)
                    let endpoint = Endpoint(id: "runtime-\(unit.id)-\(url)", name: listener.name + " · 自动发现", url: url, healthURL: url)
                    discovered[unit.id, default: []].append(endpoint)
                    // Discovery proves a TCP listener, not that an unknown service is HTTP-ready.
                    recordEndpoint(endpoint, owned: owned, checkHTTP: false)
                }
            }
        }
        for project in projects {
            for unit in project.enabledUnits {
                let old = services(for: unit)
                let fresh = scan.listeners(for: unit)
                for service in fresh where !old.contains(service) {
                    record(project, "发现外部服务 · \(service.summary)")
                }
                for service in old where !fresh.contains(where: { $0.id == service.id }) {
                    record(project, "外部监听结束 · PID \(service.id.pid)")
                }
                if let roots = outside[unit.id], roots != external[unit.id] {
                    record(project, "\(unit.name) 外部启动 · PID " + roots.map { String($0.pid) }.joined(separator: ", "))
                }
                for endpoint in unit.endpoints + (discovered[unit.id] ?? []) {
                    if let state = states[endpoint.id], endpointStates[endpoint.id] != state,
                       endpointStates[endpoint.id] != nil || state != .stopped {
                        let port = URL(string: endpoint.url)?.port.map { " :\($0)" } ?? ""
                        record(project, "\(endpoint.name)\(port) · \(state.label)", failed: state == .unready)
                    }
                }
            }
        }
        if states != endpointStates { endpointStates = states }
        if activity != endpointActivity { endpointActivity = activity }
        if discovered != discoveredEndpoints { discoveredEndpoints = discovered }
        if outside != external { external = outside }
        if scan.services != services { services = scan.services }
        for project in projects where !busy.contains(project.id) {
            let previousNotice = notices[project.id]
            for unit in project.units {
                if let pid = ownedDetached[unit.id], System.ownedPID(project: project, unit: unit) != pid {
                    ownedDetached[unit.id] = nil
                    ownershipVersion += 1
                    notices[project.id] = "\(unit.name) 的后台进程已退出，请查看日志。"
                }
                if let command = commands[unit.id], !unit.detached, command.exited, !command.groupAlive {
                    if isExternal(unit) {
                        commands[unit.id] = nil
                        ownershipVersion += 1
                        if project.enabledUnits.count == 1 { notices[project.id] = nil }
                    } else if notices[project.id] == nil {
                        notices[project.id] = "\(unit.name) 的脚本已退出（\(command.exitCode ?? -1)），请查看日志。"
                    }
                }
                if let message = commands[unit.id]?.sink.failure { notices[project.id] = "日志写入失败：\(message)" }
            }
            if let notice = notices[project.id], notice != previousNotice { record(project, notice, failed: true) }
        }
        var sample = RuntimeSample(projects: activeCount, ports: portCount)
        for project in projects {
            sample.byProject[project.id] = .init(units: project.enabledUnits.filter(isActive).count, ports: portCount(project))
        }
        samples = Array((samples + [sample]).suffix(40))
        revision += 1
    }

    private func invalidateScan() {
        endpointStates = [:]
        endpointActivity = [:]
        discoveredEndpoints = [:]
        services = []
        external = [:]
        scanFailed = true
    }

    private func newLogURL(_ project: Project, _ unit: LaunchUnit, suffix: String = "start") -> URL {
        let folder = logsURL.appendingPathComponent(project.id.uuidString).appendingPathComponent(unit.id.uuidString)
        if let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            let batches = files.filter { $0.pathExtension == "log" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            for old in batches.dropFirst(AppConfiguration.logRetentionCount - 1) {
                try? FileManager.default.removeItem(at: old)
                try? FileManager.default.removeItem(at: old.appendingPathExtension("previous"))
            }
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        return folder.appendingPathComponent("\(stamp)-\(suffix)-\(UUID().uuidString.prefix(4)).log")
    }

    func logSources(_ project: Project) -> [LogSource] {
        var live: [LogSource] = []
        var archive: [(Date, LogSource)] = []
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        for unit in project.units {
            if !unit.logFile.isEmpty {
                let url = URL(fileURLWithPath: project.resolved(unit.logFile))
                let source = LogSource(name: unit.name + " · 服务日志", url: url)
                if isActive(unit), FileManager.default.fileExists(atPath: url.path) { live.append(source) }
                else { archive.append((.distantFuture, source)) }
            }
            let redirects = services(for: unit).flatMap(\.logFiles) + (external[unit.id] ?? []).flatMap(System.redirectedLogs)
            for file in redirects {
                live.append(LogSource(name: unit.name + " · 外部输出 · " + file.lastPathComponent, url: file))
            }
            if isManaged(unit), let command = commands[unit.id], !command.exited || command.groupAlive {
                live.append(LogSource(name: unit.name + " · 实时输出", url: command.sink.url))
            }
            let folder = logsURL.appendingPathComponent(project.id.uuidString).appendingPathComponent(unit.id.uuidString)
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
            for file in files where ["log", "previous"].contains(file.pathExtension) {
                let date = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let type = file.lastPathComponent.contains("-stop-") ? "停止" : "启动"
                let title = "\(unit.name) · \(type) · \(formatter.string(from: date))" + (file.pathExtension == "previous" ? " · 上一卷" : "")
                archive.append((date, LogSource(name: title, url: file)))
            }
        }
        var seen = Set<String>()
        return (live + [.events] + archive.sorted { $0.0 > $1.0 }.map(\.1)).filter { seen.insert($0.id).inserted }
    }

    func startedAt(_ project: Project) -> Date? {
        project.units.filter(isActive).compactMap { unit in
            commands[unit.id]?.started ?? external[unit.id]?.first?.started ?? services(for: unit).first?.id.started
        }.min()
    }
    func processID(_ unit: LaunchUnit) -> Int32? {
        ownedDetached[unit.id] ?? commands[unit.id].flatMap { $0.exited ? nil : $0.pid }
            ?? external[unit.id]?.first?.pid ?? services(for: unit).first?.id.pid
    }
}
