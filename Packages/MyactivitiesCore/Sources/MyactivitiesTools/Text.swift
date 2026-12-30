import Foundation
import MyactivitiesCore

/// Affichage pour un terminal. Les assistants lisent le JSON, pas ce texte.
struct Text {
    /// Couleurs seulement dans un vrai terminal, et jamais si NO_COLOR est défini.
    var colors = false

    static var terminal: Text { Text(colors: isatty(STDOUT_FILENO) == 1 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil) }

    private func paint(_ text: String, _ code: String) -> String { colors ? "\u{1b}[\(code)m\(text)\u{1b}[0m" : text }
    private func bold(_ text: String) -> String { paint(text, "1") }
    private func dim(_ text: String) -> String { paint(text, "2") }
    private func tone(_ text: String, _ grade: Snapshot.Grade) -> String {
        switch grade { case .critical: paint(text, "31"); case .elevated: paint(text, "33"); case .normal: paint(text, "32"); case .undetermined: dim(text) }
    }

    static func size(_ bytes: UInt64, base: Double) -> String {
        let giga = Double(bytes) / (base * base * base)
        if giga >= 0.95 { return String(format: giga >= 10 ? "%.0f GB" : "%.1f GB", giga) }
        return String(format: "%.0f MB", Double(bytes) / (base * base))
    }
    static func memory(_ bytes: UInt64) -> String { size(bytes, base: 1024) }
    static func disk(_ bytes: UInt64) -> String { size(bytes, base: 1000) }
    static func percent(_ share: Double) -> String { share > 0 && share < 0.01 ? "<1%" : "\(Int((share * 100).rounded()))%" }
    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "\(Int(seconds)) s" }
        return minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    private func pad(_ text: String, _ width: Int) -> String {
        text.count > width ? String(text.prefix(width - 1)) + "…" : text + String(repeating: " ", count: width - text.count)
    }
    private func right(_ text: String, _ width: Int) -> String { String(repeating: " ", count: max(width - text.count, 0)) + text }

    private func bar(_ share: Double, _ grade: Snapshot.Grade) -> String {
        let full = Int((min(max(share, 0), 1) * 20).rounded())
        return tone(String(repeating: "█", count: full), grade) + dim(String(repeating: "░", count: 20 - full))
    }

    func status(_ snapshot: Snapshot) -> String {
        let headline = switch (snapshot.verdict.level, snapshot.verdict.cause) {
        case (.undetermined, _): snapshot.cpu.usage >= Thresholds.cpu.sustained ? "Processor busy right now" : "No problem seen so far"
        case (.normal, _): "Running normally"
        case (.critical, "cpu"): snapshot.cpu.thermallyThrottled ? "Slowed down by heat" : "Processor under heavy load"
        case (_, "cpu"): "Processor busy"
        case (.critical, "memory"): "Memory under pressure"
        case (_, "memory"): "Memory busy"
        case (.critical, _): "Storage almost full"
        default: "Storage running low"
        }
        let used = snapshot.storage.totalBytes > 0 ? 1 - Double(snapshot.storage.freeBytes) / Double(snapshot.storage.totalBytes) : 0
        let pressure: Double = switch snapshot.memory.level { case .critical: 1; case .elevated: 0.66; default: 0.33 }
        var lines = [tone("●", snapshot.verdict.level) + " " + bold(headline), ""]
        lines.append("  CPU      \(bar(snapshot.cpu.usage, snapshot.cpu.level))  \(Self.percent(snapshot.cpu.usage))")
        lines.append("  Memory   \(bar(pressure, snapshot.memory.level))  \(snapshot.memory.level.rawValue) pressure")
        lines.append("  Storage  \(bar(used, snapshot.storage.level))  \(Self.disk(snapshot.storage.freeBytes)) free")
        lines += ["", bold("Using the processor")] + table(Array(snapshot.sorted(by: .cpu).filter { $0.cpu >= 0.01 }.prefix(5)))
        lines += ["", bold("Using memory")] + table(Array(snapshot.sorted(by: .memory).filter { $0.kind != "macos" }.prefix(5)))
        let idle = snapshot.items.filter { $0.state == "inactive" }
        if !idle.isEmpty { lines += ["", bold("Inactive Claude Code sessions")] + table(idle) }
        if let bytes = snapshot.storage.temporaryBytes, bytes >= Thresholds.restartGain { lines += ["", "Restarting may free up to \(Self.disk(bytes)) of temporary files."] }
        if !snapshot.verdict.complete { lines += ["", dim("Observed for \(Self.duration(snapshot.observedSeconds)). A sustained load takes a minute to confirm: --observe 60")] }
        return lines.joined(separator: "\n")
    }

    func table(_ items: [Snapshot.Element]) -> [String] {
        if items.isEmpty { return [dim("  Nothing notable")] }
        return items.map { "  \(pad($0.name, 24))\(right(Self.percent($0.cpu), 5))\(right(Self.memory($0.memoryBytes), 9))  \(dim(detail($0)))" }
    }

    private func detail(_ item: Snapshot.Element) -> String {
        var parts = [["app": "App", "dev_server": "Dev server", "simulator": "Simulator", "claude_session": "Claude Code", "macos": "macOS", "build": "Build", "orphan": "Orphan"][item.kind] ?? "Process"]
        if item.kind == "claude_session", let project = item.project, project != item.name { parts.append(project) }
        if let port = item.port { parts.append("port \(port)") }
        if let connections = item.connections { parts.append("\(connections) connection\(connections == 1 ? "" : "s")") }
        if item.kind == "claude_session" { parts.append(item.idleSeconds.map { "waiting for " + Self.duration($0) } ?? "working") }
        if item.state == "frontmost" { parts.append("in use") }
        return parts.joined(separator: " · ")
    }

    func sessions(_ items: [Snapshot.Element]) -> String {
        items.isEmpty ? "No Claude Code session is running." : ([bold("Claude Code sessions")] + table(items)).joined(separator: "\n")
    }

    func history(_ history: UsageHistory) -> String {
        guard history.measuredSeconds > 0 else { return "No journal for this period. Myactivities records it while the app is running." }
        let rows = history.entries.map { entry in
            let use = entry.frontmostSeconds > 0 ? "in front for " + Self.duration(entry.frontmostSeconds) : entry.workingSeconds > 0 ? "at work for " + Self.duration(entry.workingSeconds) : entry.unused == true ? "no sign of use" : ""
            return "  \(pad(entry.name, 28))\(right(Self.duration(entry.cpuSeconds), 12))\(right(Self.memory(entry.averageMemoryBytes), 9))  \(entry.unused == true ? paint(use, "33") : dim(use))"
        }
        return ([bold("Over \(Self.duration(history.measuredSeconds)) measured") + dim("  (processor time, average memory)")] + rows).joined(separator: "\n")
    }

    func disk(_ usage: DiskUsage) -> String {
        func row(_ entry: DiskUsage.Entry) -> String {
            let name = entry.path.hasPrefix(usage.path + "/") ? String(entry.path.dropFirst(usage.path.count + 1)) : entry.path
            return "  \(right(Self.disk(entry.bytes), 9))  \(name)\(entry.isFolder == true ? "/" : "")"
        }
        var lines = [bold("\(Self.disk(usage.totalBytes)) in \(usage.path)")] + usage.children.map(row)
        if !usage.largeFiles.isEmpty { lines += ["", bold("Large files")] + usage.largeFiles.map(row) }
        if usage.unreadFolderCount > 0 { lines += ["", dim("\(usage.unreadFolderCount) folder(s) not measured: the total is a minimum.")] }
        return lines.joined(separator: "\n")
    }
}
