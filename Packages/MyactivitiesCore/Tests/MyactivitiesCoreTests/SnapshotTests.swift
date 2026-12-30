import Foundation
import Testing
@testable import MyactivitiesCore

@Suite struct SnapshotTests {
    private func diagnosis(cpu: Double = 0.1, pressure: Int = 1, free: UInt64 = 100_000_000_000, seconds: Double, items: [Item] = []) -> Diagnosis {
        var diagnosis = Diagnosis()
        for time in stride(from: 0, through: seconds, by: 2) { diagnosis.levels.add(SystemSample(cpu: cpu, pressure: pressure, free: free), at: time) }
        diagnosis.items = items
        diagnosis.uptime = seconds
        return diagnosis
    }

    /// Le piège d'une mesure ponctuelle : répondre « normal » sur un Mac saturé.
    @Test func aShortLookNeverClaimsThatAllIsWell() {
        let short = diagnosis(cpu: 0.95, seconds: 4).snapshot(observed: 5)
        #expect(short.verdict.level == .undetermined && short.cpu.level == .undetermined && !short.verdict.complete && short.cpu.usage == 0.95)
        let long = diagnosis(cpu: 0.95, seconds: 60).snapshot(observed: 60)
        #expect(long.verdict.level == .critical && long.verdict.cause == "cpu" && long.verdict.complete)
        #expect(diagnosis(seconds: 60).snapshot(observed: 60).verdict.level == .normal)
    }

    @Test func otherProblemsAreKnownAtOnce() {
        let full = diagnosis(free: 10_000_000_000, seconds: 4).snapshot(observed: 5)
        #expect(full.verdict.level == .critical && full.verdict.cause == "storage" && full.verdict.complete)
        let tight = diagnosis(free: 40_000_000_000, seconds: 4).snapshot(observed: 5)
        #expect(tight.verdict.level == .elevated && !tight.verdict.complete)
    }

    @Test func itemsUseEnglishCodes() throws {
        let key = ProcessKey(pid: 1, start: 1), app = RunningApp(pid: 1, bundleID: "a", name: "Editor", path: "/Applications/Editor.app")
        var session = Item(id: "session:9", kind: .session(ClaudeSession(pid: 9, idleSince: Date(timeIntervalSince1970: 0))), name: "S")
        session.parent = "app:a"
        var value = diagnosis(seconds: 4, items: [Item(id: "app:a", kind: .app(app), name: "Editor", pids: [key], roots: [key]), session, Item(id: "system:Synchronisation de fichiers", kind: .system(.fileSync), name: "Synchronisation de fichiers"), Item(id: "build", kind: .build, name: "Compilation")])
        value.now = Date(timeIntervalSince1970: 3600)
        value.frontmost = "a"
        let items = Dictionary(uniqueKeysWithValues: value.snapshot(observed: 5).items.map { ($0.id, $0) })
        #expect(items["system:file_sync"]?.name == "File sync" && items["system:file_sync"]?.canStop == false && items["build"]?.name == "Build tools")
        #expect(items["session:9"]?.state == "inactive" && items["session:9"]?.idleSeconds == 3600)
        #expect(items["app:a"]?.protectedBecause == "frontmost" && items["app:a"]?.canStop == false && items["app:a"]?.hosts == ["session:9"])
        // Trop court pour parler d'inactivité.
        #expect(items["app:a"]?.idleSeconds == nil)
    }

    /// Une minute d'observation, dont la première mesure n'arrive qu'après une seconde.
    @Test func aMinuteIsEnoughToMentionIdleTime() throws {
        let app = RunningApp(pid: 1, bundleID: "a", name: "Editor", path: "/Applications/Editor.app")
        var value = Diagnosis()
        value.items = [Item(id: "app:a", kind: .app(app), name: "Editor", pids: [ProcessKey(pid: 1, start: 1)])]
        for time in stride(from: 1.0, through: 60, by: 1) { value.uptime = time; value.levels.add(SystemSample(), at: time); value.noteActivity(dockerFresh: false) }
        #expect(value.snapshot(observed: 60).items.first?.idleSeconds == 59)
        #expect(value.snapshot(observed: 5).items.first?.idleSeconds == nil)
    }

    @Test func readingTheJournalLeavesItAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(UsageHistory.read(.week, folder: folder).measuredSeconds == 0 && !FileManager.default.fileExists(atPath: folder.path))
        let now = Date()
        var hour = JournalHour(start: Calendar.current.dateInterval(of: .hour, for: now)!.start)
        hour.measured = 100; hour.busy = 60
        var entry = JournalEntry(kind: .app, name: "Editor"); entry.cpu = 50; entry.memory = 1e11; entry.seen = 100
        hour.entries["app:/Applications/Editor.app"] = entry
        JournalStore(folder: folder).write([hour])
        let old = folder.appending(path: "2001-01-01.json")
        try Data("[]".utf8).write(to: old)
        let history = UsageHistory.read(.today, folder: folder, now: now)
        #expect(history.entries.first?.unused == true && history.entries.first?.averageMemoryBytes == 1_000_000_000 && history.totalCPUSeconds == 60)
        // Seule l'app fait le ménage.
        #expect(FileManager.default.fileExists(atPath: old.path))
    }
}
