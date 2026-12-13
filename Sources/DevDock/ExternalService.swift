import Darwin
import Foundation

/// Only persist display-safe metadata in the UI. Full argv may contain credentials.
struct ExternalService: Identifiable, Equatable {
    let id: ProcessIdentity
    let directory: String
    let executablePath: String
    var executable: String { URL(fileURLWithPath: executablePath).lastPathComponent.lowercased() }
    let owner: UUID?
    let listeners: [Listener]
    let launcher: ProcessIdentity
    let launcherName: String
    let source: String?
    let suggestedCommand: String?
    let logFiles: [URL]
    var canStop: Bool

    var name: String { URL(fileURLWithPath: directory).lastPathComponent }
    var ports: [Int] { Set(listeners.map(\.port)).sorted() }
    var summary: String {
        let chain = launcher == id ? executable : "\(launcherName) → \(executable)"
        return "\(chain) · PID \(id.pid) · " + ports.map { ":\($0)" }.joined(separator: " ")
    }
    func matches(_ current: Self) -> Bool {
        id == current.id && owner == current.owner && directory == current.directory &&
        executablePath == current.executablePath && launcher == current.launcher && launcherName == current.launcherName && listeners == current.listeners && current.canStop
    }
}

struct RuntimeInventory {
    var launchers: [UUID: [ProcessIdentity]] = [:]
    var services: [ExternalService] = []

    init(_ snapshot: ProcessSnapshot, projects: [Project], managed: Set<Int32>, managedUnits: Set<UUID> = []) {
        var directories: [UUID: String] = [:]
        var units: [UUID: LaunchUnit] = [:]
        var candidates: [ProcessIdentity: [UUID]] = [:]
        var protectedUnits = Set<UUID>()
        for project in projects {
            for unit in project.enabledUnits {
                let directory = System.canonicalPath(project.resolved(unit.directory))
                directories[unit.id] = directory
                units[unit.id] = unit
                if unit.detached || Discovery.autoGameEntry(in: directory, unit: unit) != nil {
                    protectedUnits.insert(unit.id)
                }
                guard !managedUnits.contains(unit.id) else { continue }
                for root in snapshot.externalProcesses(project, unit, excluding: managed) {
                    candidates[root, default: []].append(unit.id)
                }
            }
        }
        var excluded = managed
        for (root, matches) in candidates where matches.count == 1 {
            launchers[matches[0], default: []].append(root)
            excluded.insert(root.pid)
        }
        for key in launchers.keys { launchers[key]?.sort { $0.pid < $1.pid } }

        let byPID = Dictionary(grouping: snapshot.listeners.filter { $0.localURL != nil }, by: \.pid)
        for pid in byPID.keys.sorted() {
            guard let sockets = byPID[pid], !snapshot.belongsToManagedRun(pid, roots: excluded),
                  let identity = ProcessIdentity(pid), let row = snapshot.processes[pid],
                  let working = System.workingDirectory(pid), let executable = System.executable(pid: pid),
                  !snapshot.isToolOrTest(pid) else { continue }
            let binary = URL(fileURLWithPath: executable).lastPathComponent.lowercased()
            guard let directory = Self.serviceDirectory(working: working, binary: binary, command: row.command) else { continue }
            let matches = directories.filter { Self.contains($0.value, directory) }
            let longest = matches.values.map(\.count).max()
            let nearest = matches.filter { $0.value.count == longest }
            // A configured endpoint can disambiguate two units in the same directory.
            // A matching port by itself never establishes project ownership.
            let owners = nearest.count > 1 ? nearest.filter { key, _ in
                units[key]?.endpoints.contains { ep in sockets.contains { $0.matches(ep.url) } } == true
            } : nearest
            let owner = owners.count == 1 ? owners.first?.key : nil
            let scope = owner.flatMap { directories[$0] } ?? directory
            guard Self.suitableDirectory(directory), snapshot.isDevelopmentServer(pid, binary: binary,
                path: executable, directory: scope, registered: owner != nil) else { continue }

            let launcher = snapshot.serviceLauncher(identity, scope: scope, excluded: excluded)
            let shared = sockets.contains { socket in
                snapshot.listeners.contains { $0.pid != pid && $0.port == socket.port &&
                    $0.ipv6 == socket.ipv6 && ($0.host == socket.host || $0.host == "*" || socket.host == "*") &&
                    !snapshot.lineage($0.pid).contains(launcher.pid) }
            }
            let blocked = (owner == nil && !matches.isEmpty) || owner.map { protectedUnits.contains($0) } == true
            guard identity.isAlive, launcher.isAlive else { continue }
            services.append(ExternalService(id: identity, directory: directory, executablePath: executable, owner: owner,
                listeners: sockets, launcher: launcher, launcherName: snapshot.basename(launcher.pid),
                source: snapshot.launchSource(pid),
                suggestedCommand: Self.suggestion(binary, command: row.command, directory: directory, sockets: sockets),
                logFiles: System.redirectedLogs(identity),
                canStop: !blocked && !shared))
        }
        // A workspace-wide watcher can also own other projects, tests or tools. Do
        // not offer to stop it if any listener in that subtree is outside the selection.
        for index in services.indices {
            let item = services[index]
            let related = Set(services.filter { $0.launcher == item.launcher && $0.owner == item.owner }.map(\.id.pid))
            if snapshot.listeners.contains(where: { !related.contains($0.pid) && snapshot.lineage($0.pid).contains(item.launcher.pid) }) {
                services[index].canStop = false
            }
        }
    }

    func listeners(for unit: LaunchUnit) -> [ExternalService] { services.filter { $0.owner == unit.id } }

    static func contains(_ base: String, _ path: String) -> Bool { path == base || path.hasPrefix(base + "/") }

    // Generate a small, reviewable command from known entry points. Never replay
    // ps output: even a legitimate server's argv may contain secrets or shell syntax.
    private static func suggestion(_ binary: String, command: String, directory: String, sockets: [Listener]) -> String? {
        let arguments = command.split(whereSeparator: \.isWhitespace).dropFirst()
        let python = binary.hasPrefix("python")
        if python, arguments.starts(with: ["-m", "http.server"]) || arguments.starts(with: ["-u", "-m", "http.server"]),
           let port = sockets.first?.port {
            return "python3 -m http.server \(port) --bind 127.0.0.1"
        }
        let entries: [String]
        if python { entries = ["main.py", "app.py", "server.py", "serve.py"] }
        else if ["node", "nodejs"].contains(binary) { entries = ["index.js", "app.js", "server.js", "server.mjs"] }
        else { return nil }
        guard let first = arguments.first else { return nil }
        for entry in entries where first == entry || first == "./" + entry || first == directory + "/" + entry {
            if FileManager.default.fileExists(atPath: directory + "/" + entry) {
                return (python ? "python3 " : "node ") + entry
            }
        }
        return nil
    }

    private static func suitableDirectory(_ path: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return !["/", "/private", "/Users", home, "/System", "/Applications", "/usr", "/opt"].contains(path)
            && !["/System/", "/Applications/", "/usr/", home + "/Library/", "/Library/"].contains(where: path.hasPrefix)
    }

    // Handle an agent serving another directory without changing its own cwd.
    private static func serviceDirectory(working: String, binary: String, command: String) -> String? {
        let words = command.split(whereSeparator: \.isWhitespace).map(String.init)
        var candidate: String?
        if binary.hasPrefix("python"), words.contains("http.server") {
            // ps renders argv without quoting. Preserve spaces up to the next option.
            if let match = command.range(of: #"\s(?:--directory[= ]|-d )"#, options: .regularExpression) {
                let rest = String(command[match.upperBound...])
                candidate = String(rest[..<(rest.range(of: " -")?.lowerBound ?? rest.endIndex)])
            }
        } else if ["node", "nodejs", "bun", "deno"].contains(binary) || binary.hasPrefix("python") {
            if let script = words.dropFirst().first, script.hasPrefix("/"), !script.contains("/node_modules/"),
               ["py", "js", "ts", "mjs", "cjs"].contains((script as NSString).pathExtension),
               FileManager.default.fileExists(atPath: script), !contains(working, script) {
                candidate = (script as NSString).deletingLastPathComponent
            }
        }
        guard let candidate else { return working }
        let path = candidate.hasPrefix("/") ? candidate : working + "/" + candidate
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) || !isDirectory.boolValue {
            // http.server also accepts a positional port following --directory.
            if let split = path.lastIndex(of: " "), Int(path[path.index(after: split)...]) != nil {
                let prefix = String(path[..<split])
                if FileManager.default.fileExists(atPath: prefix, isDirectory: &isDirectory), isDirectory.boolValue {
                    return System.canonicalPath(prefix)
                }
            }
            return nil
        }
        return System.canonicalPath(path)
    }
}

extension ProcessSnapshot {
    fileprivate func basename(_ pid: Int32) -> String {
        guard let path = processes[pid]?.command.split(whereSeparator: \.isWhitespace).first else { return "" }
        return String(path.split(separator: "/").last ?? path).lowercased()
    }

    fileprivate func lineage(_ pid: Int32) -> [Int32] {
        var current = pid
        var chain: [Int32] = []
        while current > 1, let row = processes[current], !chain.contains(current), chain.count < 40 {
            chain.append(current)
            current = row.parent
        }
        return chain
    }

    fileprivate func launchSource(_ pid: Int32) -> String? {
        for ancestor in lineage(pid).dropFirst() {
            let name = basename(ancestor)
            let command = processes[ancestor]?.command.lowercased() ?? ""
            if ["node", "bun"].contains(name) {
                if command.contains("/@openai/codex/") { return "Codex" }
                if command.contains("/@anthropic-ai/claude-code/") { return "Claude" }
                if command.contains("/@google/gemini-cli/") { return "Gemini" }
            }
            switch name {
            case "codex", "codex-app-server", "codex-arm64-apple-darwin": return "Codex"
            case "claude", "claude-code": return "Claude"
            case "cursor", "cursor-agent": return "Cursor"
            case "antigravity": return "Antigravity"
            case "gemini": return "Gemini"
            case "opencode", "opencode-cli": return "OpenCode"
            case "devdock": return "DevDock"
            case "terminal", "iterm2", "wezterm", "ghostty": return "终端"
            default: break
            }
        }
        return nil
    }

    fileprivate func isToolOrTest(_ pid: Int32) -> Bool {
        for current in lineage(pid) {
            let command = processes[current]?.command ?? ""
            let name = basename(current)
            if name.hasSuffix(".test") || Self.isTestCommand(command) { return true }
            if ["codex", "cursor", "claude", "opencode", "opencode-cli", "devdock", "zsh", "bash", "login"].contains(name) { return current == pid }
            if current == pid && ["language-server", "language_server", "tsserver", "extensionhost", "debugpy",
                 "inspector.js", "mcp-server", "playwright", "node --inspect-brk", "/@openai/codex/", "/@anthropic-ai/claude-code/", "/@google/gemini-cli/"].contains(where: command.lowercased().contains) { return true }
        }
        return false
    }

    fileprivate func isDevelopmentServer(_ pid: Int32, binary: String, path: String, directory: String, registered: Bool) -> Bool {
        let original = processes[pid]?.command ?? ""
        let command = original.lowercased()
        if path.contains(".app/Contents/") && !binary.hasPrefix("python") && !["java", "node", "bun", "deno"].contains(binary) { return false }
        let runtime = ["node", "nodejs", "bun", "deno", "ruby", "php", "java", "dotnet", "elixir", "beam.smp", "dart"].contains(binary)
            || binary.hasPrefix("python")
        let localExecutable = RuntimeInventory.contains(directory, path) && !path.contains(".app/Contents/")
        let goRun = lineage(pid).contains { basename($0) == "go" && processes[$0]?.command.split(separator: " ").dropFirst().first == "run" }
        if goRun || path.contains("/go-build") && path.contains("/exe/") { return true }
        if !registered {
            let knownEntry = ["http.server", "uvicorn", "gunicorn", "flask", "manage.py runserver", "vite", "next-server",
                              "next dev", "webpack-dev-server", "astro", "serve.js", "server.js", "server.py", "serve.py",
                              "server.mjs", "server.ts", "php -s", "rails server", "streamlit", "react-scripts"]
                .contains(where: command.contains)
            let marker = ["package.json", "go.mod", "Cargo.toml", "pyproject.toml", "requirements.txt", "pom.xml",
                          "build.gradle", "Gemfile", "composer.json", ".git", "dev", "dev.sh", "Package.swift"]
                .contains { FileManager.default.fileExists(atPath: directory + "/" + $0) }
            let localEntry = original.split(separator: " ").dropFirst().prefix(3).contains { token in
                let name = String(token)
                guard ["py", "js", "mjs", "cjs", "ts", "rb", "jar", "php"].contains((name as NSString).pathExtension) else { return false }
                let script = System.canonicalPath(name.hasPrefix("/") ? name : directory + "/" + name)
                return RuntimeInventory.contains(directory, script) && FileManager.default.fileExists(atPath: script)
            }
            guard marker || knownEntry || localEntry || path.contains("/target/debug/") || path.contains("/target/release/") else { return false }
        }
        return runtime || localExecutable
    }

    // Only ascend through launchers whose job is to supervise this server. A terminal,
    // editor, agent, generic shell or another project must never become the stop target.
    fileprivate func serviceLauncher(_ listener: ProcessIdentity, scope: String, excluded: Set<Int32>) -> ProcessIdentity {
        var result = listener
        var previous = listener
        for parent in lineage(listener.pid).dropFirst() {
            guard !excluded.contains(parent), let row = processes[parent], let cwd = System.workingDirectory(parent),
                  RuntimeInventory.contains(scope, cwd), let identity = ProcessIdentity(parent),
                  ProcessIdentity(previous.pid, parent: parent) == previous, let actual = System.executable(pid: parent) else { break }
            let name = basename(parent)
            let binary = URL(fileURLWithPath: actual).lastPathComponent.lowercased()
            let words = row.command.lowercased().split(whereSeparator: \.isWhitespace)
            let launch = words.contains { ["dev", "start", "serve", "preview", "watch", "runserver", "develop"].contains($0) || $0.hasPrefix("dev:") }
            // npm may insert "sh -c <server>" without exec. Only traverse a
            // noninteractive, single-child shell when its parent is a package runner.
            if ["sh", "bash", "zsh", "dash"].contains(binary), words.dropFirst().first == "-c",
               ["npm", "pnpm", "yarn", "bun", "npx"].contains(basename(row.parent)),
               processes.values.filter({ $0.parent == parent }).count == 1 {
                previous = identity
                continue
            }
            let js = ["node", "nodejs", "bun", "deno", "pnpm"].contains(binary)
            let package = ["npm", "pnpm", "yarn", "bun", "npx"].contains(name) ||
                words.prefix(3).contains { ["npm-cli.js", "pnpm.cjs", "yarn.js", "pnpm", "yarn", "npm"].contains($0.split(separator: "/").last ?? "") }
            // npm shims resolve to package-specific entry paths. A bare "cli.mjs"
            // (or a tool name appearing only in the server's arguments) is not enough.
            let entry = words.dropFirst().first ?? ""
            let supervisor = ["nodemon", "nodemon.js", "tsx", "vite", "vite.js", "next", "next-server",
                              "concurrently", "concurrently.js", "ts-node-dev"].contains(entry.split(separator: "/").last ?? "")
                || ["/tsx/dist/cli.mjs", "/tsx/dist/cli.js", "/concurrently/dist/bin/index.js",
                    "/concurrently/dist/bin/concurrently.js", "/npm-run-all/bin/npm-run-all/index.js",
                    "/next/dist/bin/next"].contains { entry.hasSuffix($0) }
            let python = binary.hasPrefix("python") && words.prefix(5).contains { ["uvicorn", "gunicorn", "flask", "runserver", "hypercorn"].contains($0.split(separator: "/").last ?? "") }
            guard (js && ((package && launch) || supervisor)) || python ||
                (["go", "cargo", "uv", "dotnet", "swift"].contains(binary) && words.dropFirst().first == "run") ||
                ["air", "watchexec", "reflex"].contains(binary) else { break }
            result = identity
            previous = identity
        }
        return result
    }
}

extension System {
    static func redirectedLogs(_ identity: ProcessIdentity) -> [URL] {
        var files: [URL] = []
        for fd: Int32 in [STDOUT_FILENO, STDERR_FILENO] {
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidfdinfo(identity.pid, fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let url = URL(fileURLWithPath: path)
            guard ["log", "out", "err"].contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  identity.isAlive, !files.contains(url) else { continue }
            files.append(url)
        }
        return files
    }
}

struct ExternalSelection {
    var roots: [UUID: [ProcessIdentity]]
    var services: [ExternalService]

    func forUnit(_ id: UUID) -> Self {
        Self(roots: roots.filter { $0.key == id }, services: services.filter { $0.owner == id })
    }
    var isEmpty: Bool { roots.isEmpty && services.isEmpty }
    var details: String {
        let commands = roots.values.flatMap { $0 }.map { "启动进程 · PID \($0.pid)" }
        return (commands + services.map(\.summary)).joined(separator: "\n")
    }
    func matches(_ current: Self) -> Bool {
        roots == current.roots && services.count == current.services.count &&
            services.allSatisfy { item in current.services.contains(where: item.matches) }
    }
}

struct StopConfirmation: Identifiable {
    let id = UUID()
    let title: String
    let details: String
    let action: () -> Void
}

struct ActivityEvent: Identifiable, Equatable {
    let id = UUID()
    let time = Date()
    let message: String
    let failed: Bool
}
