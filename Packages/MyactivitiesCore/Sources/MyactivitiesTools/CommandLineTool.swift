import Foundation
import MyactivitiesCore

/// Ce qui a été demandé dans le terminal.
struct Request: Equatable {
    enum Command: String, CaseIterable { case status, top, sessions, journal, disk, watch, mcp, version, help }
    struct Problem: Error, Equatable { var message: String }

    var command = Command.status
    var json = false, demo = false
    var observe = Sampler.usual, interval = 5.0
    var order = Snapshot.Order.cpu
    var limit = 15
    var period = JournalPeriod.today
    var path: String?

    init(_ arguments: [String]) throws(Problem) {
        var rest = arguments[...]
        if let first = rest.first, !first.hasPrefix("-") {
            guard let command = Command(rawValue: first) else { throw Problem(message: "Unknown command: \(first)") }
            self.command = command
            rest = rest.dropFirst()
        }
        func value(_ option: String) throws(Problem) -> String {
            guard let next = rest.popFirst() else { throw Problem(message: "\(option) needs a value") }
            return next
        }
        func number(_ option: String, _ range: ClosedRange<Double>) throws(Problem) -> Double {
            let text = try value(option)
            guard let number = Double(text), range.contains(number) else { throw Problem(message: "\(option) expects a number from \(Int(range.lowerBound)) to \(Int(range.upperBound))") }
            return number
        }
        while let argument = rest.popFirst() {
            switch argument {
            case "--json": json = true
            case "--demo": demo = true
            case "--observe": observe = try number(argument, Sampler.shortest...Sampler.longest)
            case "--interval": interval = try number(argument, 1...3600)
            case "--limit": limit = Int(try number(argument, 1...1000))
            case "--by":
                guard let order = Snapshot.Order(rawValue: try value(argument)) else { throw Problem(message: "--by expects cpu or memory") }
                self.order = order
            case "--period":
                guard let period = JournalPeriod(rawValue: try value(argument)) else { throw Problem(message: "--period expects hour, today or week") }
                self.period = period
            case "-h", "--help": command = .help
            case "-v", "--version": command = .version
            default:
                guard command == .disk, path == nil, !argument.hasPrefix("-") else { throw Problem(message: "Unknown option: \(argument)") }
                path = argument
            }
        }
    }
}

public enum CommandLineTool {
    public static let version = "1.1"

    static let help = """
    myactivities: what is slowing this Mac down, in plain words or JSON.

    Usage: myactivities [command] [options]

    Commands
      status            Overall state and what is responsible (default)
      top               Everything that is running, grouped by app, session, server…
      sessions          Claude Code sessions: working, waiting or inactive
      journal           What used the Mac over time (recorded by the app)
      disk <folder>     What takes up space in a folder
      watch             One measurement after another, until Ctrl-C
      mcp               Serve these tools to an AI assistant (MCP over stdio)

    Options
      --json            Structured output, for scripts and AI tools
      --observe <s>     How long to measure, 2 to 120 seconds (default 5)
                        A sustained load needs 60 to be confirmed
      --by cpu|memory   Sort order for top and journal
      --limit <n>       Number of items (default 15)
      --period hour|today|week   For journal
      --interval <s>    Seconds between measurements, for watch
      --demo            Fictional data, for trying things out
      --version, --help

    Read-only: no command stops, deletes or changes anything.
    """

    public static func run(_ arguments: [String]) async -> Int32 {
        let request: Request
        do { request = try Request(arguments) } catch {
            Output.warn("\(error.message)\nRun `myactivities --help` for usage.")
            return 2
        }
        let text = Text.terminal
        func print(_ value: some Encodable, _ readable: String) { Output.write(request.json ? Output.json(value) : readable) }
        do {
            switch request.command {
            case .help: Output.write(help)
            case .version: Output.write("myactivities \(version)")
            case .mcp: await MCPServer(demo: request.demo).serve()
            case .status:
                var snapshot = try await observe(request)
                let readable = text.status(snapshot)
                // Des centaines de services inactifs ne feraient que noyer la réponse. `top --limit 1000` donne tout.
                let kept = Set((snapshot.sorted(by: .cpu).prefix(request.limit) + snapshot.sorted(by: .memory).prefix(request.limit)).map(\.id))
                snapshot.items.removeAll { !kept.contains($0.id) }
                print(snapshot, readable)
            case .top:
                let items = Array(try await observe(request).sorted(by: request.order).prefix(request.limit))
                print(items, text.table(items).joined(separator: "\n"))
            case .sessions:
                let items = try await observe(request).items.filter { $0.kind == "claude_session" }
                print(items, text.sessions(items))
            case .journal:
                let history = request.demo ? UsageHistory.demo(request.period, order: request.order, limit: request.limit) : UsageHistory.read(request.period, order: request.order, limit: request.limit)
                print(history, text.history(history))
            case .disk:
                guard let path = request.path else { Output.warn("disk needs a folder, for example: myactivities disk ~/Downloads"); return 2 }
                guard let usage = await DiskUsage.measure(path, limit: request.limit) else { Output.warn("Cannot read \(path)"); return 1 }
                print(usage, text.disk(usage))
            case .watch:
                let json = request.json
                if request.demo { let snapshot = Snapshot.demo(observed: 60); Output.write(json ? Output.json(snapshot, pretty: false) : text.status(snapshot)); return 0 }
                try await Sampler.watch(every: request.interval) { Output.write(json ? Output.json($0, pretty: false) : text.status($0) + "\n") }
            }
            return 0
        } catch {
            Output.warn("Measurement interrupted.")
            return 1
        }
    }

    private static func observe(_ request: Request) async throws -> Snapshot {
        request.demo ? .demo(observed: request.observe) : try await Sampler.observe(request.observe)
    }
}
