import Foundation

public struct ClaudeSession: Sendable, Equatable {
    public var pid: pid_t
    public var name: String?
    public var directory: String?
    /// Date de mise en attente. nil si la session travaille.
    public var idleSince: Date?
    /// false si Claude Code n'a pas écrit d'état lisible.
    public var hasStatus: Bool
    public init(pid: pid_t, name: String? = nil, directory: String? = nil, idleSince: Date? = nil, hasStatus: Bool = true) {
        self.pid = pid; self.name = name; self.directory = directory; self.idleSince = idleSince; self.hasStatus = hasStatus
    }
}

public enum ClaudeSessionReader {
    public static let folder = NSHomeDirectory() + "/.claude/sessions"

    /// Claude Code tient un fichier `<pid>.json` par session. Les fichiers `.key` voisins ne sont jamais lus.
    public static func read(folder: String = folder) -> [pid_t: ClaudeSession] {
        var result: [pid_t: ClaudeSession] = [:]
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".json") {
            guard let pid = pid_t(file.dropLast(5)), let data = FileManager.default.contents(atPath: folder + "/" + file), let session = parse(data, pid: pid) else { continue }
            result[pid] = session
        }
        return result
    }

    static func parse(_ data: Data, pid: pid_t) -> ClaudeSession? {
        guard let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let status = entry["status"] as? String
        let since = (entry["statusUpdatedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        let name = (entry["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return ClaudeSession(pid: pid, name: name, directory: entry["cwd"] as? String, idleSince: status == "idle" ? since : nil, hasStatus: status != nil && since != nil)
    }
}
