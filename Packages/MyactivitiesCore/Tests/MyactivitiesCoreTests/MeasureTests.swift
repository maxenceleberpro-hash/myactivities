import Foundation
import Testing
@testable import MyactivitiesCore

@Suite(.french) struct MeasureTests {
    @Test func psDurations() {
        #expect(ProcessReader.seconds("0:01.50") == 1.5)
        #expect(ProcessReader.seconds("123:45.00") == 7425)
        #expect(ProcessReader.seconds("1-02:03:04") == 93784)
        #expect(ProcessReader.seconds("abc") == nil)
    }

    @Test func readsThisProcess() throws {
        let start = Date()
        while Date().timeIntervalSince(start) < 0.05 {}
        let me = try #require(ProcessReader().read().first { $0.pid == getpid() })
        #expect((me.cpu ?? 0) > 20_000_000 && (me.memory ?? 0) > 1_000_000 && me.key.start > 0)
        #expect(ProcessReader.workingDirectory(of: getpid()) != nil)
    }

    @Test func sessionFile() throws {
        let busy = try #require(ClaudeSessionReader.parse(Data(#"{"pid":1,"cwd":"/a/Projet","name":"Titre","status":"busy","statusUpdatedAt":1000}"#.utf8), pid: 1))
        #expect(busy.idleSince == nil && busy.hasStatus && busy.name == "Titre")
        let idle = try #require(ClaudeSessionReader.parse(Data(#"{"pid":1,"cwd":"/a/Projet","status":"idle","statusUpdatedAt":60000}"#.utf8), pid: 1))
        #expect(idle.idleSince == Date(timeIntervalSince1970: 60))
        let unknown = try #require(ClaudeSessionReader.parse(Data(#"{"cwd":"/a"}"#.utf8), pid: 1))
        #expect(!unknown.hasStatus)
        #expect(ClaudeSessionReader.parse(Data("rien".utf8), pid: 1) == nil)
    }

    @Test func silentDockerIsNotEmptyDocker() {
        #expect(DockerClient.containers(socketPath: "/private/tmp/absent-\(UUID().uuidString).sock") == nil)
    }

    @Test func folderSizeMatchesDu() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("taille-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let deep = root.appendingPathComponent("a/b/Projet.xcarchive/dSYMs"), other = root.appendingPathComponent("c")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data(count: 3_000_000).write(to: deep.appendingPathComponent("x"))
        try Data(count: 500_000).write(to: other.appendingPathComponent("y"))
        try FileManager.default.linkItem(at: deep.appendingPathComponent("x"), to: other.appendingPathComponent("lien"))
        let walk = StorageReader.walk(root.path, depth: 2)
        let output = try #require(Shell.run("/usr/bin/du", ["-sk", root.path], timeout: 10)), du = try #require(Double(output.split(separator: "\t")[0])) * 1024
        #expect(abs(Double(walk.bytes) - du) / du < 0.05)
        #expect(walk.archives.map { ($0 as NSString).lastPathComponent } == ["Projet.xcarchive"])
        #expect(walk.folders.count == 3)
    }

    @Test func biggestFolderIsTheRealOne() {
        let folders: [String: UInt64] = ["/t/claude": 100, "/t/x": 1, "/t/claude/s": 99, "/t/claude/s/un": 70, "/t/claude/s/deux": 20, "/t/claude/s/trois": 9]
        #expect(StorageReader.biggest(folders, in: "/t").map(\.path) == ["/t/claude/s/un", "/t/claude/s/deux", "/t/claude/s/trois"])
    }

    @Test func pendingUpdateIgnoresInstalledVersions() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist")
        defer { try? FileManager.default.removeItem(at: file) }
        func write(_ names: [String]) throws { try PropertyListSerialization.data(fromPropertyList: ["RecommendedUpdates": names.map { ["Display Name": $0] }], format: .xml, options: 0).write(to: file) }
        try write(["Safari 99.0", "macOS 10.15"])
        #expect(StorageReader.pendingUpdate(file: file.path) == nil)
        try write(["Safari 99.0", "macOS 99.1"])
        #expect(StorageReader.pendingUpdate(file: file.path) == "macOS 99.1")
        try write(["macOS\u{a0}99.1"])
        #expect(StorageReader.pendingUpdate(file: file.path) == "macOS 99.1")
    }

    @Test func formats() {
        #expect(Format.memory(2 << 30) == "2,0 Go" && Format.memory(280 << 20) == "280 Mo" && Format.disk(51_400_000_000) == "51 Go")
        #expect(Format.percent(0.004) == "< 1 %" && Format.percent(0) == "0 %" && Format.percent(0.834) == "83 %")
        #expect(Format.duration(3 * 3600 + 5) == "3 h" && Format.duration(1500) == "25 min")
    }
}
