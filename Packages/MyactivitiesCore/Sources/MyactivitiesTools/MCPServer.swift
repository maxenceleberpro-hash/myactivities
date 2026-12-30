import Foundation
import MyactivitiesCore

/// Serveur MCP sur l'entrée et la sortie standard. Rien d'autre que le protocole ne sort sur stdout.
/// Deux générations de clients : `initialize` jusqu'à 2025-11-25, puis une version annoncée à chaque demande depuis 2026-07-28.
actor MCPServer {
    static let current = "2026-07-28"
    static let legacy = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let instructions = """
    Myactivities measures this Mac and says what is slowing it down. Every tool is read-only: nothing can be stopped or deleted from here. \
    To stop something, tell the user what it is and what depends on it (`hosts`, `connections`), and let them decide in the Myactivities app or the app concerned. \
    `cpu` is a share of the whole chip, from 0 to 1. A level of `undetermined` means the observation was too short, not that all is well: call mac_status again with observe_seconds 60. \
    `unused` and `inactive` are observations, not proof that something is useless. Names of projects and folders are private: do not send them elsewhere without asking.
    """

    private let demo: Bool
    private let send: @Sendable (String) -> Void
    private var running: [String: Task<Void, Never>] = [:]

    init(demo: Bool = false, send: @escaping @Sendable (String) -> Void = { Output.write($0) }) { self.demo = demo; self.send = send }

    /// Lit jusqu'à la fermeture de l'entrée, puis laisse quelques secondes aux demandes en cours.
    func serve() async {
        // `readLine` coupe seulement aux retours à la ligne. Un découpage Unicode casserait certains textes JSON.
        let lines = AsyncStream<String> { continuation in
            Thread.detachNewThread {
                while let line = readLine() { continuation.yield(line) }
                continuation.finish()
            }
        }
        for await line in lines { receive(line) }
        let deadline = ContinuousClock.now + .seconds(10)
        while !running.isEmpty, .now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    func receive(_ line: String) {
        guard !line.allSatisfy(\.isWhitespace) else { return }
        guard let value = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else { return fail(NSNull(), -32700, "Parse error") }
        guard let message = value as? [String: Any], let method = message["method"] as? String else {
            // Une réponse du client n'attend rien : ce serveur ne lui demande jamais rien.
            if let message = value as? [String: Any], message["result"] != nil || message["error"] != nil { return }
            return fail(NSNull(), -32600, "Invalid request")
        }
        let parameters = message["params"] as? [String: Any] ?? [:]
        guard let id = message["id"], id is String || id is NSNumber else {
            if method == "notifications/cancelled", let target = parameters["requestId"] { running.removeValue(forKey: "\(target)")?.cancel() }
            return
        }
        let asked = (parameters["_meta"] as? [String: Any])?["io.modelcontextprotocol/protocolVersion"] as? String
        if let asked, asked != Self.current { return fail(id, -32022, "Unsupported protocol version", data: ["supported": [Self.current], "requested": asked]) }
        // `server/discover` n'existe que dans la version actuelle.
        let modern = asked != nil || method == "server/discover"
        switch method {
        case "initialize":
            let version = parameters["protocolVersion"] as? String ?? ""
            reply(id, ["protocolVersion": Self.legacy.contains(version) ? version : Self.legacy[0], "capabilities": ["tools": [String: Any]()], "serverInfo": Self.identity, "instructions": Self.instructions], modern: false)
        case "server/discover":
            reply(id, ["supportedVersions": [Self.current], "capabilities": ["tools": [String: Any]()], "instructions": Self.instructions, "ttlMs": 3_600_000, "cacheScope": "public"], modern: true)
        case "ping": reply(id, [:], modern: modern)
        case "tools/list": reply(id, modern ? ["tools": Self.tools, "ttlMs": 3_600_000, "cacheScope": "public"] : ["tools": Self.tools], modern: modern)
        case "tools/call": call(id, parameters, modern: modern)
        default: fail(id, -32601, "Method not found: \(method)")
        }
    }

    // MARK: Outils

    private static var identity: [String: Any] { ["name": "myactivities", "title": "Myactivities", "version": CommandLineTool.version] }

    private static var tools: [[String: Any]] {
        func tool(_ name: String, _ title: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
            ["name": name, "title": title, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false] as [String: Any],
             "annotations": ["title": title, "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false] as [String: Any]]
        }
        let observe: [String: Any] = ["type": "number", "minimum": Sampler.shortest, "maximum": Sampler.longest, "default": Sampler.usual, "description": "How long to measure. Use 60 to confirm that a load is sustained."]
        let order: [String: Any] = ["type": "string", "enum": Snapshot.Order.allCases.map(\.rawValue), "default": "cpu"]
        let limit: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 200, "default": 15]
        return [
            tool("mac_status", "Mac status", "Why is this Mac slow? Returns the overall level (processor, memory, storage), its cause, and the running items responsible, grouped by app, Claude Code session, dev server, simulator, build or macOS service.", ["observe_seconds": observe, "sort_by": order, "limit": limit]),
            tool("claude_sessions", "Claude Code sessions", "Lists the Claude Code sessions running on this Mac with their project, processor and memory use, whether they are working, waiting or inactive, and the servers they started.", ["observe_seconds": observe]),
            tool("usage_journal", "Usage journal", "What used this Mac over the current hour, today or the past week: processor time, average memory, and whether there was any sign of use. Recorded by the Myactivities app while it runs.", ["period": ["type": "string", "enum": JournalPeriod.allCases.map(\.rawValue), "default": "today"] as [String: Any], "sort_by": order, "limit": limit]),
            tool("disk_usage", "Disk usage", "Measures a folder and returns its largest children and the largest files inside. Large folders can take a minute or more. File names are returned, never their contents.", ["path": ["type": "string", "description": "Absolute path, or a path starting with ~"] as [String: Any], "limit": limit], required: ["path"]),
        ]
    }

    private struct Refusal: Error { var message: String }

    /// Identifiant d'une demande, rendu tel quel : un texte reste un texte, un nombre reste un nombre.
    private enum Origin: Sendable {
        case text(String), number(Double), integer(Int64)
        init(_ id: Any) {
            if let text = id as? String { self = .text(text) } else if let number = id as? Int64 { self = .integer(number) } else { self = .number((id as? NSNumber)?.doubleValue ?? 0) }
        }
        var value: Any { switch self { case .text(let text): text; case .number(let number): number; case .integer(let number): number } }
    }

    private func call(_ id: Any, _ parameters: [String: Any], modern: Bool) {
        guard let name = parameters["name"] as? String, Self.tools.contains(where: { $0["name"] as? String == name }) else { return fail(id, -32602, "Unknown tool: \(parameters["name"] as? String ?? "")") }
        let arguments = parameters["arguments"] as? [String: Any] ?? [:]
        // Lu avant de lancer la tâche : un dictionnaire non typé ne passe pas d'une tâche à l'autre.
        let work: @Sendable () async throws -> String
        do { work = try job(name, arguments) } catch { return finish(id, text: (error as? Refusal)?.message ?? "Invalid arguments", isError: true, modern: modern) }
        let key = "\(id)", origin = Origin(id)
        running[key] = Task {
            let outcome: Result<String, any Error>
            do { outcome = .success(try await work()) } catch { outcome = .failure(error) }
            // Annulée : le client n'attend plus de réponse.
            guard running.removeValue(forKey: key) != nil else { return }
            let id = origin.value
            switch outcome {
            case .success(let json): finish(id, text: json, isError: false, modern: modern)
            case .failure(let error): finish(id, text: (error as? Refusal)?.message ?? "The measurement was interrupted.", isError: true, modern: modern)
            }
        }
    }

    private func job(_ name: String, _ arguments: [String: Any]) throws -> @Sendable () async throws -> String {
        func number(_ key: String, _ range: ClosedRange<Double>, _ usual: Double) throws -> Double {
            guard let value = arguments[key] else { return usual }
            guard let number = (value as? NSNumber)?.doubleValue, range.contains(number) else { throw Refusal(message: "\(key) must be a number from \(Int(range.lowerBound)) to \(Int(range.upperBound)).") }
            return number
        }
        func choice<Value: RawRepresentable<String> & CaseIterable>(_ key: String, _ usual: Value) throws -> Value {
            guard let value = arguments[key] else { return usual }
            guard let choice = (value as? String).flatMap(Value.init(rawValue:)) else { throw Refusal(message: "\(key) must be one of: \(Value.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return choice
        }
        let demo = demo, limit = Int(try number("limit", 1...200, 15)), order = try choice("sort_by", Snapshot.Order.cpu)
        let seconds = try number("observe_seconds", Sampler.shortest...Sampler.longest, Sampler.usual)
        @Sendable func observe() async throws -> Snapshot { demo ? .demo(observed: seconds) : try await Sampler.observe(seconds) }
        switch name {
        case "mac_status":
            return {
                var snapshot = try await observe()
                snapshot.items = Array(snapshot.sorted(by: order).prefix(limit))
                return Output.json(snapshot, pretty: false)
            }
        case "claude_sessions":
            return {
                struct Sessions: Encodable { var observedSeconds: Double; var sessions: [Snapshot.Element] }
                let snapshot = try await observe()
                return Output.json(Sessions(observedSeconds: snapshot.observedSeconds, sessions: snapshot.items.filter { $0.kind == "claude_session" }), pretty: false)
            }
        case "usage_journal":
            let period = try choice("period", JournalPeriod.today)
            return { Output.json(demo ? UsageHistory.demo(period, order: order, limit: limit) : UsageHistory.read(period, order: order, limit: limit), pretty: false) }
        default:
            guard let path = arguments["path"] as? String, path.hasPrefix("/") || path.hasPrefix("~") else { throw Refusal(message: "path must be absolute, or start with ~.") }
            return {
                guard let usage = await DiskUsage.measure(path, limit: limit) else { throw Refusal(message: "This folder cannot be read: \(path)") }
                return Output.json(usage, pretty: false)
            }
        }
    }

    // MARK: Réponses

    private func finish(_ id: Any, text: String, isError: Bool, modern: Bool) {
        var result: [String: Any] = ["content": [["type": "text", "text": text]], "isError": isError]
        if !isError, let structured = try? JSONSerialization.jsonObject(with: Data(text.utf8)) { result["structuredContent"] = structured }
        reply(id, result, modern: modern)
    }

    private func reply(_ id: Any, _ result: [String: Any], modern: Bool) {
        var result = result
        // Exigés depuis 2026-07-28. Un client plus ancien peut refuser des champs qu'il ne connaît pas.
        if modern {
            result["resultType"] = "complete"
            result["_meta"] = ["io.modelcontextprotocol/serverInfo": Self.identity]
        }
        write(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func fail(_ id: Any, _ code: Int, _ message: String, data: [String: Any]? = nil) {
        var error: [String: Any] = ["code": code, "message": message]
        if let data { error["data"] = data }
        write(["jsonrpc": "2.0", "id": id, "error": error])
    }

    private func write(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        send(String(decoding: data, as: UTF8.self))
    }
}
