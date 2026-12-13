import Foundation
import Darwin

struct LogSource: Identifiable, Equatable {
    let name: String
    let url: URL?
    var id: String { url?.path ?? "events" }
    static let events = Self(name: "运行记录", url: nil)
}

enum LogLevel: String, CaseIterable {
    case all = "全部"
    case error = "错误"
    case warning = "警告"
    case info = "信息"
    case debug = "调试"

    private static let pattern = try! NSRegularExpression(
        pattern: #"(?i)(?:^|[\s\[<(])(?:level[=: ]+)?(error|err|fatal|panic|critical|warn(?:ing)?|debug|trace|info|exception|failed|[A-Za-z]+Error|错误|失败|警告|调试)(?:$|[\s\]:>),])"#)

    static func parse(_ line: String) -> LogLevel {
        var token = ""
        let prefix = String(line.prefix(512))
        if prefix.first == "{", let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] {
            let level = object["level"] ?? object["severity"] ?? object["levelname"]
            if let number = level as? Int {
                return number >= 50 ? .error : number >= 40 ? .warning : number < 30 ? .debug : .info
            }
            token = (level as? String)?.lowercased() ?? ""
        }
        if token.isEmpty, let match = pattern.firstMatch(in: prefix, range: NSRange(prefix.startIndex..., in: prefix)),
           let range = Range(match.range(at: 1), in: prefix) {
            token = prefix[range].lowercased()
        }
        switch token {
        case "error", "err", "fatal", "panic", "critical", "exception", "failed", "错误", "失败": return .error
        case "warning", "warn", "警告": return .warning
        case "debug", "trace", "调试": return .debug
        case "info": return .info
        default:
            if token.hasSuffix("error") || prefix.contains("失败") || prefix.contains("错误") { return .error }
            return prefix.contains("警告") ? .warning : .info
        }
    }
}

struct LogEntry: Identifiable, Equatable {
    let id: String
    let number: Int
    let text: String
    let level: LogLevel
}

struct LogPage: Equatable {
    var lines: [LogEntry] = []
    var truncated = false
    var issue: String?
    var signature: String?
    var endsInNewline = false

    static func events(_ events: [ActivityEvent]) -> Self {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return Self(lines: events.enumerated().map { index, event in
            LogEntry(id: event.id.uuidString, number: index + 1,
                     text: "\(formatter.string(from: event.time))  \(event.message)",
                     level: event.failed ? .error : .info)
        })
    }

    static func read(_ url: URL, previous: String? = nil, limit: UInt64 = AppConfiguration.logTailBytes) -> Self? {
        // Never attach to a terminal, device or FIFO. Only tail regular files.
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return Self(issue: errno == ENOENT ? "日志文件尚未生成" : "无法打开日志文件") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return Self(issue: "只支持读取普通日志文件") }
        let key = "\(info.st_dev)-\(info.st_ino)"
        let stamp = "\(key)-\(info.st_size)-\(info.st_mtimespec.tv_sec)-\(info.st_mtimespec.tv_nsec)"
        if previous == stamp { return nil }
        do {
            let end = UInt64(max(0, info.st_size))
            var offset = end > limit ? end - limit : 0
            guard limit > 0, end > 0 else { return Self(signature: stamp) }
            var partial = false
            if offset > 0 {
                try handle.seek(toOffset: offset - 1)
                partial = try handle.read(upToCount: 1)?.first != 10
            }
            let data = try handle.read(upToCount: Int(min(limit, end))) ?? Data()
            guard !data.isEmpty else { return Self(signature: stamp) }
            var start = data.startIndex
            if partial, let newline = data.firstIndex(of: 10) { start = newline + 1 }
            // A half-megabyte stream of newlines can otherwise allocate half a
            // million SwiftUI rows. Bound row count as well as the byte window.
            var remaining = AppConfiguration.logTailLines
            let last = data.last == 10 ? data.endIndex - 1 : data.endIndex
            if last < start { return Self(truncated: true, signature: stamp) }
            for position in (start..<last).reversed() where data[position] == 10 {
                remaining -= 1
                if remaining == 0 { start = position + 1; break }
            }
            offset += UInt64(start - data.startIndex)
            let rows = data[start..<last].split(separator: 10, omittingEmptySubsequences: false)
            var entries: [LogEntry] = []
            for (index, bytes) in rows.enumerated() {
                let raw = String(decoding: bytes, as: UTF8.self)
                let line = clean(raw)
                // Match bookmarks against the byte offset and file identity, even as the tail advances.
                entries.append(LogEntry(id: "\(key):\(offset)", number: index + 1, text: line, level: .parse(line)))
                offset += UInt64(bytes.count + 1)
            }
            return Self(lines: entries, truncated: end > limit || remaining == 0, signature: stamp, endsInNewline: data.last == 10)
        } catch { return Self(issue: "读取失败 · \(error.localizedDescription)") }
    }

    static func clean(_ line: String) -> String {
        var value = line
        if value.contains("\u{1B}") {
            value = value.replacingOccurrences(of: "\\x1B(?:\\][^\\x07\\x1B]*(?:\\x07|\\x1B\\\\)|\\[[0-?]*[ -/]*[@-~])",
                                               with: "", options: .regularExpression)
        }
        if value.contains("\r") {
            value = value.split(separator: "\r").last.map(String.init) ?? ""
        }
        return value
    }
}
