import Foundation
import Testing
@testable import MyactivitiesCore

@Suite(.french) struct JournalTests {
    private let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_800_000_000))!
    private let app = RunningApp(pid: 10, bundleID: "a", name: "Outil", path: "/Applications/Outil.app", regular: false)

    private func process(_ pid: pid_t, start: UInt64 = 1, cpu seconds: Double?, memory: UInt64 = 100 << 20, path: String = "/Applications/Outil.app/Contents/MacOS/Outil") -> ProcessSample {
        ProcessSample(pid: pid, start: start, path: path, cpu: seconds.map { UInt64($0 * 1e9) }, memory: memory)
    }

    private func item(_ processes: [ProcessSample]) -> Item { Item(id: "app:a", kind: .app(app), name: "Outil", pids: processes.map(\.key), roots: [processes[0].key]) }

    private func record(_ journal: inout Journal, _ processes: [ProcessSample], at time: Double, fresh: Bool = true, evidence: Evidence = Evidence(open: true)) {
        journal.record([item(processes)], processes: processes, systemFresh: fresh, busy: 0.5, at: time, now: noon.addingTimeInterval(time), describe: { _ in evidence })
    }

    private func entry(_ journal: Journal) -> JournalEntry? { JournalDigest(journal.hours).entries["app:/Applications/Outil.app"] }

    @Test func countsOnlyWhatIsSpentWhileWatching() throws {
        var journal = Journal()
        // 5 000 s déjà calculées avant le lancement : elles ne comptent pas.
        record(&journal, [process(10, cpu: 5000)], at: 0)
        #expect(entry(journal) == nil)
        record(&journal, [process(10, cpu: 5002)], at: 5)
        // Un processus né entre deux mesures compte depuis zéro.
        record(&journal, [process(10, cpu: 5003), process(11, start: 2, cpu: 1.5)], at: 10)
        let result = try #require(entry(journal))
        #expect(abs(result.cpu - 4.5) < 0.001 && result.seen == 10 && result.open == 10 && result.front == 0)
        #expect(result.isBackground)
        #expect(abs(JournalDigest(journal.hours).busy - 0.5 * 10 * SystemReader.cores) < 0.001)
    }

    @Test func reusedNumberIsNotCountedTwice() throws {
        var journal = Journal()
        record(&journal, [process(10, start: 0, cpu: 100)], at: 0)
        record(&journal, [process(10, start: 0, cpu: 3)], at: 5)
        #expect(try #require(entry(journal)).cpu == 0)
        record(&journal, [process(10, start: 0, cpu: 4)], at: 10)
        #expect(abs(try #require(entry(journal)).cpu - 1) < 0.001)
    }

    /// `ps` n'est lu qu'une fois par minute quand le menu est fermé.
    @Test func systemProcessesAreCountedAtEachRefresh() throws {
        var journal = Journal()
        record(&journal, [process(10, start: 0, cpu: 100)], at: 0)
        for time in stride(from: 5.0, to: 60, by: 5) { record(&journal, [process(10, start: 0, cpu: nil)], at: time, fresh: false) }
        #expect(try #require(entry(journal)).cpu == 0)
        record(&journal, [process(10, start: 0, cpu: 130)], at: 60)
        #expect(abs(try #require(entry(journal)).cpu - 30) < 0.001)
    }

    @Test func impossibleJumpsAndGapsAreIgnored() throws {
        var journal = Journal()
        record(&journal, [process(10, cpu: 1)], at: 0)
        // Un ancien processus dont la première lecture avait échoué.
        record(&journal, [process(10, cpu: 1), process(12, cpu: 90_000)], at: 5)
        #expect(try #require(entry(journal)).cpu == 0)
        record(&journal, [process(10, cpu: 50)], at: 5000)
        #expect(try #require(entry(journal)).seen == 5)
    }

    @Test func hoursAreSeparateThenAddedUp() throws {
        var journal = Journal()
        for step in 0...1440 { record(&journal, [process(10, cpu: Double(step))], at: Double(step) * 5, evidence: Evidence(front: step > 720, open: true)) }
        #expect(journal.hours.count == 3)
        let result = try #require(entry(journal))
        #expect(abs(result.cpu - 1440) < 0.01 && abs(result.seen - 7200) < 0.01 && abs(result.front - 3600) < 0.01 && !result.isBackground)
        #expect(abs(result.memory / 7200 - Double(100 << 20)) < 1)
        #expect(Diagnosis.finding(result) == "Au premier plan 1 h")
    }

    @Test func smallEntriesLeaveOnlyTheirTotal() {
        var hour = JournalHour(start: noon)
        hour.measured = 3600; hour.busy = 100
        var small = JournalEntry(kind: .app, name: "Petite"), big = small, detached = JournalEntry(kind: .detached, name: "Oubliée")
        small.cpu = 0.2; big.cpu = 50; detached.cpu = 0
        for index in 0..<20 { big.parts["p\(index)"] = .init(cpu: Double(index), memory: Double(20 - index)) }
        hour.entries = ["petite": small, "grande": big, "oubliée": detached]
        let kept = Journal.pruned(hour)
        #expect(Set(kept.entries.keys) == ["grande", "oubliée"] && kept.busy == 100)
        #expect(kept.entries["grande"]?.parts.count == 8 && kept.entries["grande"]?.parts["p19"] != nil)
    }

    @Test func filesAreReadBackAndOldOnesRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "journal-" + UUID().uuidString), store = JournalStore(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        func day(_ back: Int) -> Date { Calendar.current.date(byAdding: .day, value: -back, to: noon)! }
        for back in [0, 1, 6, 7, 30] {
            var hour = JournalHour(start: day(back)), entry = JournalEntry(kind: .app, name: "Outil")
            entry.cpu = 10
            hour.measured = 60; hour.entries = ["app": entry]
            store.write([hour])
        }
        try Data().write(to: folder.appending(path: "notes.json"))
        store.removeOld(now: noon)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 4)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "notes.json").path))
        #expect(store.read(noon).first?.entries["app"]?.cpu == 10)
        #expect(JournalDigest(store.past(now: noon)).entries["app"]?.cpu == 20)
    }

    @Test func reportSeparatesWhatServesFromWhatDoesNot() throws {
        var digest = JournalDigest()
        digest.measured = 3600; digest.busy = 1000
        func add(_ key: String, _ kind: JournalEntry.Kind, cpu: Double, _ change: (inout JournalEntry) -> Void = { _ in }) {
            var entry = JournalEntry(kind: kind, name: key); entry.cpu = cpu; change(&entry); digest.entries[key] = entry
        }
        add("utile", .app, cpu: 300) { $0.front = 60; $0.open = 3600 }
        add("agent", .app, cpu: 20)
        add("service", .service, cpu: 30)
        add("tccd", .system, cpu: 100) { $0.detail = "tccd" }
        add("minuscule", .app, cpu: 0.1)
        let report = Diagnosis().journal(digest, byMemory: false)
        #expect(report.sections.map { $0.rows.map(\.id) } == [["service", "agent"], ["utile"], ["tccd", "others"]])
        #expect(report.sections[0].rows[1].row.subtitle == "App fermée, services actifs · arrêté")
        #expect(report.sections[2].rows[0].row.subtitle.hasPrefix("macOS · autorisations des apps"))
        #expect(report.sections[2].rows[1].row.value == "9 min")
        #expect(report.sections.flatMap(\.rows).allSatisfy { $0.row.action == nil })
    }

    @Test func exportIsReadableByASpreadsheet() {
        var digest = JournalDigest()
        digest.measured = 100; digest.busy = 50
        var used = JournalEntry(kind: .app, name: "Nom; \"spécial\""), small = JournalEntry(kind: .app, name: "Petite")
        used.cpu = 12.34; used.memory = 200 * 1_048_576 * 100; used.front = 90
        small.cpu = 0.5
        digest.entries = ["a": used, "b": small]
        let lines = Diagnosis().journalCSV(digest).components(separatedBy: "\r\n")
        #expect(lines.count == 4 && lines[0].hasPrefix("\u{feff}Élément;Catégorie;Constat;") && lines[3].isEmpty)
        #expect(lines[1] == "\"Nom; \"\"spécial\"\"\";Utilisé;Au premier plan 1 min · arrêté;12,3;200;1,5")
        // Ce qui n'a pas de ligne reste compté : le total du Mac est conservé.
        #expect(lines[2] == "Non attribué;macOS;Noyau, petits processus et tâches brèves;37,7;;")
        #expect(Diagnosis.cell("=1+1", separator: ";") == "'=1+1")
    }

    @Test func thirdPartyServicesAreNotMacOS() {
        #expect(Classifier.isThirdPartyService("/Library/PrivilegedHelperTools/com.docker.vmnetd"))
        for path in ["/usr/libexec/tccd", "/System/Library/x", "/Library/Apple/System/x", "/Library/Developer/PrivateFrameworks/x", "autofsd"] { #expect(!Classifier.isThirdPartyService(path)) }
    }

    @Test func times() {
        #expect(Format.time(45.9) == "45 s" && Format.time(0.4) == "< 1 s" && Format.time(720) == "12 min" && Format.time(3600) == "1 h" && Format.time(5100) == "1 h 25")
    }
}

@Suite(.french) struct DetachedTests {
    private let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", claude = "/Users/x/Library/Application Support/Claude/claude-code/claude.app/Contents/MacOS/claude"

    private func classify(_ processes: [ProcessSample], headless: Set<pid_t> = [], driven: Set<pid_t> = [], now: Date = Date()) -> [Item] {
        var classifier = Classifier(processes: processes)
        classifier.apps = [RunningApp(pid: 20, bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")]
        classifier.headless = headless
        classifier.driven = driven
        classifier.now = now
        return classifier.items()
    }

    private func sample(_ pid: pid_t, _ path: String, parent: pid_t = 1, responsible: pid_t? = nil) -> ProcessSample { ProcessSample(pid: pid, start: UInt64(pid), parent: parent, responsible: responsible, uid: getuid(), path: path) }

    /// Cas réel du 29 décembre 2026 : quatre Chrome sans fenêtre, comptés dans la session qui avait lancé leur script.
    @Test func forgottenBrowsersAreSeparate() throws {
        let processes = [sample(5, claude), sample(20, chrome), sample(21, chrome + " Helper", parent: 20, responsible: 20), sample(30, chrome, responsible: 5), sample(31, chrome, responsible: 5), sample(32, chrome + " Helper", parent: 30, responsible: 5)]
        let items = classify(processes, headless: [30, 31])
        let forgotten = try #require(items.first { $0.kind == .detached })
        #expect(Set(forgotten.pids.map(\.pid)) == [30, 31, 32] && Set(forgotten.roots.map(\.pid)) == [30, 31] && forgotten.parent == nil)
        #expect(items.first { $0.id == "app:com.google.Chrome" }?.pids.count == 2)
        #expect(items.first { $0.id == "session:5" }?.pids.count == 1)
        var diagnosis = Diagnosis(); diagnosis.items = items
        #expect(diagnosis.button(forgotten)?.action == .stopProcesses(name: "Google Chrome (invisible)", forgotten.roots))
        #expect(diagnosis.button(forgotten)?.confirmation != nil)
    }

    /// Un navigateur encore piloté par la session, ou un service de macOS, reste avec elle.
    @Test func runningWorkStaysWithItsSession() {
        let items = classify([sample(5, claude), sample(6, "/bin/zsh", parent: 5, responsible: 5), sample(30, chrome, parent: 6, responsible: 5), sample(40, "/System/Library/WebKit.xpc/Contents/MacOS/WebKit", responsible: 5)])
        #expect(!items.contains { $0.kind == .detached })
        #expect(items.first { $0.id == "session:5" }?.pids.count == 4)
    }

    /// Une fois la session fermée, seul l'argument du navigateur permet de le reconnaître.
    @Test func browserOutlivesItsSession() {
        let items = classify([sample(20, chrome), sample(30, chrome)], headless: [30])
        #expect(items.first { $0.kind == .detached }?.pids.map(\.pid) == [30])
    }

    /// Vu en vrai : cinq Chrome détachés par un script, mais encore utilisés par une session.
    @Test func browserInUseIsNotForgotten() {
        let processes = [sample(5, claude), sample(30, chrome, responsible: 5)]
        #expect(!classify(processes, headless: [30], driven: [30]).contains { $0.kind == .detached })
        #expect(!classify(processes, headless: [30], now: Date(timeIntervalSince1970: 300)).contains { $0.kind == .detached })
        #expect(classify(processes, headless: [30], now: Date(timeIntervalSince1970: 900)).contains { $0.kind == .detached })
    }

    @Test func pythonIsAToolNotAnApp() {
        let items = classify([sample(50, "/opt/homebrew/Frameworks/Python.framework/Versions/3.11/Resources/Python.app/Contents/MacOS/Python")])
        #expect(items.map(\.kind) == [.process])
    }

    /// Les extensions de Claude sont des Python lancés par un intermédiaire : pas de bouton pour les arrêter une à une.
    @Test func toolsBelongToTheAppThatLaunchedThem() {
        let python = "/opt/homebrew/Frameworks/Python.framework/Versions/3.14/Resources/Python.app/Contents/MacOS/Python"
        let items = classify([sample(20, chrome), sample(60, "/Users/x/bin/disclaimer", parent: 20), sample(61, python, parent: 60)])
        #expect(items.map(\.id) == ["app:com.google.Chrome"] && items[0].pids.count == 3)
    }
}
