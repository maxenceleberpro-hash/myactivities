import Foundation
import MyactivitiesCore
import Synchronization
import Testing
@testable import MyactivitiesTools

@Suite struct RequestTests {
    @Test func defaultsToStatus() throws {
        let request = try Request([])
        #expect(request.command == .status && !request.json && request.observe == 5)
    }

    @Test func readsOptions() throws {
        let request = try Request(["top", "--by", "memory", "--limit", "3", "--observe", "60", "--json"])
        #expect(request.command == .top && request.order == .memory && request.limit == 3 && request.observe == 60 && request.json)
        #expect(try Request(["disk", "/tmp", "--limit", "2"]).path == "/tmp")
        #expect(try Request(["--help"]).command == .help)
    }

    @Test(arguments: [["frobnicate"], ["--observe"], ["--observe", "1"], ["--observe", "abc"], ["--by", "colour"], ["status", "/tmp"], ["top", "--nope"], ["--limit", "nan"]])
    func refusesWhatItDoesNotKnow(_ arguments: [String]) { #expect(throws: Request.Problem.self) { try Request(arguments) } }
}

/// Garde les réponses du serveur au lieu de les écrire.
private final class Mailbox: Sendable {
    private let lines = Mutex<[String]>([])
    func add(_ line: String) { lines.withLock { $0.append(line) } }
    var messages: [[String: Any]] { lines.withLock { $0 }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } }
    var raw: [String] { lines.withLock { $0 } }
    func wait(for count: Int) async -> [[String: Any]] {
        for _ in 0..<200 where raw.count < count { try? await Task.sleep(for: .milliseconds(10)) }
        return messages
    }
}

@Suite struct MCPServerTests {
    private func exchange(_ lines: [String], answers: Int) async -> [[String: Any]] {
        let box = Mailbox(), server = MCPServer(demo: true) { box.add($0) }
        for line in lines { await server.receive(line) }
        let messages = await box.wait(for: answers)
        #expect(box.raw.allSatisfy { !$0.contains("\n") })
        return messages
    }

    @Test func greetsOlderClients() async throws {
        let answers = await exchange([#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#], answers: 1)
        let result = try #require(answers.first?["result"] as? [String: Any])
        #expect(answers.count == 1 && result["protocolVersion"] as? String == "2025-06-18")
    }

    @Test func offersItsOwnVersionToUnknownClients() async throws {
        let answers = await exchange([#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#], answers: 1)
        #expect((answers.first?["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-11-25")
    }

    @Test func discoversAndListsForCurrentClients() async throws {
        let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}"#
        let answers = await exchange([#"{"jsonrpc":"2.0","id":"a","method":"server/discover","params":{\#(meta)}}"#, #"{"jsonrpc":"2.0","id":"b","method":"tools/list","params":{\#(meta)}}"#], answers: 2)
        let discovery = try #require(answers[0]["result"] as? [String: Any]), list = try #require(answers[1]["result"] as? [String: Any])
        #expect(discovery["supportedVersions"] as? [String] == ["2026-07-28"] && discovery["resultType"] as? String == "complete")
        let tools = try #require(list["tools"] as? [[String: Any]])
        #expect(tools.count == 4 && tools.allSatisfy { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true })
    }

    @Test func addsNothingUnknownForOlderClients() async throws {
        let answers = await exchange([#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#], answers: 2)
        #expect((answers[0]["result"] as? [String: Any])?.isEmpty == true)
        #expect((answers[1]["result"] as? [String: Any]).map { Array($0.keys) } == ["tools"])
    }

    @Test func refusesAnotherVersion() async throws {
        let answers = await exchange([#"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2030-01-01"}}}"#], answers: 1)
        #expect((answers.first?["error"] as? [String: Any])?["code"] as? Int == -32022)
    }

    @Test func answersACall() async throws {
        let answers = await exchange([#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"mac_status","arguments":{"observe_seconds":60,"sort_by":"memory","limit":2}}}"#], answers: 1)
        let result = try #require(answers.first?["result"] as? [String: Any]), content = try #require(result["structuredContent"] as? [String: Any])
        let items = try #require(content["items"] as? [[String: Any]])
        #expect(answers.first?["id"] as? Int == 7 && result["isError"] as? Bool == false && items.map { $0["name"] as? String } == ["Docker", "iPhone 18 Pro"])
    }

    @Test func explainsABadArgumentToTheAssistant() async throws {
        let answers = await exchange([#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"mac_status","arguments":{"observe_seconds":900}}}"#, #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"disk_usage","arguments":{"path":"relative"}}}"#], answers: 2)
        #expect(answers.count == 2 && answers.allSatisfy { ($0["result"] as? [String: Any])?["isError"] as? Bool == true })
    }

    @Test func reportsProtocolErrors() async throws {
        let answers = await exchange(["not json", #"{"jsonrpc":"2.0","id":1,"method":"nope"}"#, #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"stop_everything"}}"#], answers: 3)
        #expect(answers.compactMap { ($0["error"] as? [String: Any])?["code"] as? Int } == [-32700, -32601, -32602])
    }
}
