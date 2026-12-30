import Foundation
import Testing
@testable import MyactivitiesCore

/// Un Mac simulé, avec des données fictives. Le temps avance à la demande.
private struct FakeMac {
    var processes: [ProcessSample] = []
    var sessions: [pid_t: ClaudeSession] = [:]
    var ports: [pid_t: PortUse] = [:]
    var simulators: [pid_t: Simulator] = [:]
    var directories: [pid_t: String] = [:]
    var apps: [RunningApp] = []
    var load: [pid_t: Double] = [:]
    var sample = SystemSample()
    var diagnosis = Diagnosis()
    var time = 0.0
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let gb = UInt64(1 << 30), mb = UInt64(1 << 20)

    init() {
        apps = [RunningApp(pid: 10, bundleID: "com.anthropic.claudefordesktop", name: "Claude", path: "/Applications/Claude.app"),
                RunningApp(pid: 20, bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app"),
                RunningApp(pid: 30, bundleID: "com.docker.docker", name: "Docker", path: "/Applications/Docker.app")]
        add(10, "/Applications/Claude.app/Contents/MacOS/Claude", memory: 2 * gb)
        add(20, "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", memory: 600 * mb)
        add(21, "/Applications/Google Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", parent: 20, responsible: 20, memory: 400 * mb)
        add(30, "/Applications/Docker.app/Contents/MacOS/Docker Desktop", memory: 100 * mb)
        add(31, "/System/Library/Frameworks/Virtualization.framework/VM", responsible: 30, memory: 3 * gb)
        for (index, pid) in [pid_t(40), 41, 42].enumerated() {
            add(pid, "/Users/x/Library/Application Support/Claude/claude-code/claude.app/Contents/MacOS/claude", parent: 10, responsible: 10, memory: 280 * mb)
            sessions[pid] = ClaudeSession(pid: pid, name: "Session \(index)", directory: "/Users/x/Projets/Atlas", idleSince: index == 0 ? nil : start.addingTimeInterval(-3600))
        }
        add(50, "/usr/local/bin/npm", parent: 42, responsible: 10)
        add(51, "/bin/sh", parent: 50, responsible: 10)
        add(52, "/usr/local/bin/node", parent: 51, responsible: 10, memory: 130 * mb)
        ports[52] = PortUse(listening: [3000, 51000], established: [3000: 4])
        directories[52] = "/Users/x/Projets/Atlas/apps/web"
        add(60, "/Library/Developer/PrivateFrameworks/launchd_sim", memory: 10 * mb)
        add(61, "/Library/Developer/CoreSimulator/SpringBoard", parent: 60, responsible: 60, memory: 2 * gb)
        simulators[60] = Simulator(id: "A", name: "Nimbus Tests", platform: "iOS")
        add(70, "/System/Library/Frameworks/CoreServices.framework/mds_stores", uid: 0)
        add(71, "/System/Library/Frameworks/FileProvider.framework/fileproviderd")
        diagnosis.docker = .running([Container(id: "1", name: "atlas-db", project: "atlas", ports: [5432], memory: 150 * mb)] + ["web", "api", "cache"].enumerated().map { Container(id: "a\($0)", name: $1, project: "shop-demo", ports: [UInt16(8000 + $0)], memory: 300 * mb) })
        diagnosis.dockerConnections = [5432: 14]
    }

    mutating func add(_ pid: pid_t, _ path: String, parent: pid_t = 1, responsible: pid_t? = nil, uid: uid_t = getuid(), memory: UInt64 = 0) {
        processes.append(ProcessSample(pid: pid, start: UInt64(pid), parent: parent, responsible: responsible, uid: uid, path: path, memory: memory))
    }

    mutating func run(_ seconds: Double, step: Double = 5) {
        let end = time + seconds
        while time < end {
            time += step
            diagnosis.uptime = time
            diagnosis.now = start.addingTimeInterval(time)
            diagnosis.levels.add(sample, at: time)
            var classifier = Classifier(processes: processes)
            classifier.sessions = sessions; classifier.ports = ports; classifier.simulators = simulators; classifier.directories = directories; classifier.apps = apps
            let load = load
            classifier.share = { load[$0.pid] ?? 0 }
            diagnosis.items = classifier.items()
            diagnosis.noteActivity(dockerFresh: true)
        }
    }

    func item(_ id: String) -> Item? { diagnosis.items.first { $0.id == id } }
    func rows(_ kind: ReportSection.Kind, _ selection: Resource? = nil) -> [Row] { diagnosis.report(selection: selection).sections.first { $0.kind == kind }?.rows ?? [] }
}

@Suite struct ClassifierTests {
    @Test func everyProcessHasOneOwner() {
        var mac = FakeMac(); mac.run(5)
        let owned = mac.diagnosis.items.flatMap(\.pids)
        #expect(owned.count == mac.processes.count && Set(owned).count == owned.count)
    }

    @Test func groupsFollowTheRealOwner() throws {
        var mac = FakeMac(); mac.run(5)
        #expect(mac.item("app:com.google.Chrome")?.pids.count == 2)
        #expect(mac.item("app:com.docker.docker")?.pids.count == 2)
        #expect(mac.item("simulator:A")?.pids.count == 2)
        #expect(mac.item("app:com.anthropic.claudefordesktop")?.pids.count == 1)
        let server = try #require(mac.item("server:Atlas:3000"))
        #expect(server.parent == "session:42" && server.connections == 4)
        // Le lanceur est arrêté avec le serveur, sinon il pourrait le relancer. Jamais la session.
        #expect(Set(server.roots.map(\.pid)) == [50, 51, 52])
        #expect(mac.item("system:Spotlight") != nil && mac.item("system:Synchronisation de fichiers") != nil)
    }

    /// Situation relevée le 23 décembre 2026 : Claude lance ses sessions depuis un autre dossier, par un intermédiaire.
    @Test func sessionsStartedThroughAHelper() throws {
        var mac = FakeMac()
        mac.add(90, "/Applications/Claude.app/Contents/Helpers/disclaimer", parent: 10)
        mac.add(91, "/Users/x/Library/Application Support/Claude/claude-code-fixed/a/claude.app/Contents/MacOS/claude", parent: 90, memory: 100 * mac.mb)
        mac.add(92, "/Applications/Xcode.app/Contents/XPCServices/SourceKitService.xpc/Contents/MacOS/SourceKitService", responsible: 91, memory: 700 * mac.mb)
        mac.run(5)
        let session = try #require(mac.item("session:91")), claude = try #require(mac.item("app:com.anthropic.claudefordesktop"))
        #expect(session.parent == claude.id && session.memory == 800 * mac.mb)
        guard case .app(let app) = claude.kind else { return }
        #expect(mac.diagnosis.quitConfirmation(claude, app)?.message.contains("4 sessions Claude Code") == true)
    }

    @Test func simulatorServicesAreNotUnknownProcesses() throws {
        let service = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/SimMetalHost.xpc/Contents/MacOS/SimMetalHost"
        var mac = FakeMac(); mac.add(93, service, memory: 300 * mac.mb); mac.run(5)
        #expect(mac.item("process:SimMetalHost") == nil)
        #expect(mac.item("simulator:A")?.pids.contains { $0.pid == 93 } == true)
        mac.add(62, "/Library/Developer/PrivateFrameworks/launchd_sim"); mac.simulators[62] = Simulator(id: "B", name: "B", platform: "iOS"); mac.run(5)
        let shared = try #require(mac.item("system:Services des simulateurs"))
        #expect(mac.diagnosis.button(shared) == nil)
    }

    @Test func servicesOfAClosedAppHaveNoButton() throws {
        var mac = FakeMac(); mac.add(94, "/Applications/Utilitaire.app/Contents/Library/LoginItems/Menu.app/Contents/MacOS/Menu", memory: 5 * mac.gb); mac.run(5)
        let item = try #require(mac.item("app:/Applications/Utilitaire.app"))
        #expect(mac.diagnosis.button(item) == nil && mac.diagnosis.subtitle(item) == "Services en arrière-plan")
    }

    @Test func randomPortsAreNotServers() {
        var mac = FakeMac()
        mac.ports[52] = PortUse(listening: [51000]); mac.run(5)
        #expect(mac.diagnosis.servers.isEmpty)
    }

    @Test func projectNames() {
        #expect(Classifier.project("/Users/x/Projets/Atlas/apps/web") == "Atlas")
        #expect(Classifier.project("/Users/x/Projets/Atlas/.claude/worktrees/essai") == "Atlas")
        #expect(Classifier.project("/") == nil && Classifier.project(NSHomeDirectory()) == nil)
    }
}

@Suite struct DiagnosisTests {
    @Test func nothingIsClaimedBeforeTheFirstMeasure() {
        for report in [Diagnosis().report(), Diagnosis().report(selection: .storage), Diagnosis().summary()] {
            #expect(report.title == "Analyse en cours" && report.level == .normal && report.sections.isEmpty && report.restart == nil)
        }
    }

    @Test func atRestTheMenuIsShort() {
        var mac = FakeMac(); mac.run(60)
        let report = mac.diagnosis.report()
        #expect(report.title == "Fonctionnement normal" && report.detail == "Aucune action nécessaire" && report.selection == nil)
        #expect(report.sections.map(\.kind) == [.running])
        #expect(report.sections[0].rows.map(\.title) == ["1 simulateur iOS", "Serveur Atlas"])
        #expect(report.sections[0].rows.map(\.buttonTitle) == ["Éteindre…", "Arrêter…"])
    }

    @Test func criticalChipNamesTheRightCulprit() {
        var mac = FakeMac()
        mac.sample.cpu = 0.9; mac.load = [40: 0.4, 71: 0.13, 10: 0.03]; mac.run(80)
        let report = mac.diagnosis.report()
        #expect(report.title == "Processeur très sollicité" && report.cause == .cpu && report.selection == .cpu)
        #expect(report.detail == "Principalement Claude Code et la synchronisation de fichiers")
        let usage = mac.rows(.usage)
        #expect(usage.map(\.title) == ["Claude Code", "Synchronisation de fichiers", "Claude", "Autres processus"])
        #expect(usage.filter(\.recommended).map(\.title) == ["Claude Code"] && usage[1].button == nil && usage[3].value == "34 %")
        mac.sample.cpu = 0.2; mac.run(25)
        #expect(mac.diagnosis.report().title == "Fonctionnement normal")
    }

    @Test func nothingToStopIsSaid() {
        var mac = FakeMac()
        mac.sample.cpu = 0.95; mac.load = [70: 0.6]; mac.run(80)
        let report = mac.diagnosis.report()
        #expect(report.detail == "Principalement l’indexation Spotlight · aucun élément à arrêter")
        #expect(!report.sections.flatMap(\.rows).contains { $0.recommended })
        #expect(mac.diagnosis.report().sections.flatMap(\.rows).filter { $0.subtitle == "Indexation probable" && $0.button == nil }.count == 1)
        mac.load = [:]; mac.sample.cpu = 0.1; mac.run(25)
        #expect(!mac.rows(.running).contains { $0.title == "Spotlight" })
    }

    @Test func unusedItemsComeFirstWhenMemoryIsShort() {
        var mac = FakeMac(); mac.run(2 * 3600 + 60, step: 60)
        mac.sample.pressure = 4; mac.run(10)
        let report = mac.diagnosis.report()
        #expect(report.title == "Mémoire sous pression" && report.sections.first?.kind == .idle)
        let idle = mac.rows(.idle)
        #expect(idle.map(\.title) == ["Nimbus Tests", "Google Chrome", "shop-demo"])
        #expect(idle.filter(\.recommended).count == 2)
        // La base Atlas sert : elle n'apparaît pas.
        #expect(!idle.contains { $0.title == "atlas" })
        #expect(idle[1].buttonTitle == "Quitter" && idle[1].confirmation == nil && idle[2].buttonTitle == "Arrêter")
        #expect(report.detail.hasSuffix("occupés par des éléments sans activité"))
        #expect(!mac.rows(.usage).contains { $0.title == "Google Chrome" })
    }

    @Test func sessionsAreNextWhenNothingIsUnused() {
        var mac = FakeMac(); mac.sample.pressure = 4; mac.run(10)
        #expect(mac.rows(.usage).filter(\.recommended).map(\.title) == ["Claude Code"])
        #expect(mac.diagnosis.report().detail == "Principalement Docker")
    }

    @Test func blueOnlyHelpsTheResourceAtFault() {
        var mac = FakeMac(); mac.run(2 * 3600 + 60, step: 60)
        mac.sample.cpu = 0.95; mac.load = [40: 0.5]; mac.run(80)
        #expect(!mac.rows(.idle).isEmpty && !mac.rows(.idle).contains { $0.recommended })
        #expect(!mac.rows(.usage, .memory).contains { $0.recommended } && !mac.rows(.idle, .memory).contains { $0.recommended })
    }

    @Test func usedAppsAreNeverOffered() {
        var mac = FakeMac(); mac.run(3 * 3600, step: 60)
        #expect(mac.rows(.idle, .memory).contains { $0.title == "Google Chrome" })
        for protect in [{ (mac: inout FakeMac) in mac.diagnosis.frontmost = "com.google.Chrome" }, { $0.diagnosis.occupation.audio = [21] }, { $0.diagnosis.occupation.awake = [20] }] {
            var other = mac; protect(&other); other.run(5)
            #expect(!other.rows(.idle, .memory).contains { $0.title == "Google Chrome" })
            #expect(other.rows(.usage, .memory).first { $0.title == "Google Chrome" }?.button == nil)
        }
    }

    @Test func ignoredItemsLoseTheirButton() {
        var mac = FakeMac(); mac.run(3 * 3600, step: 60)
        mac.diagnosis.ignored = ["app:com.google.Chrome", "project:shop-demo"]
        #expect(!mac.rows(.idle, .memory).contains { ["Google Chrome", "shop-demo"].contains($0.title) })
        #expect(mac.rows(.usage, .memory).first { $0.title == "Google Chrome" }?.button == nil)
    }

    @Test func systemProcessesNeverHaveAButton() {
        var mac = FakeMac(); mac.sample.cpu = 0.95; mac.load = [70: 0.3, 71: 0.3]; mac.run(80)
        for item in mac.diagnosis.items { if case .system = item.kind { #expect(mac.diagnosis.button(item) == nil) } }
    }

    @Test func quittingSaysWhatStops() throws {
        var mac = FakeMac(); mac.run(5)
        let docker = try #require(mac.item("app:com.docker.docker")), claude = try #require(mac.item("app:com.anthropic.claudefordesktop"))
        #expect(mac.diagnosis.button(docker)?.confirmation?.message == "4 conteneurs seront arrêtés, dont atlas-db, en cours d’utilisation.")
        #expect(mac.diagnosis.button(claude)?.confirmation?.message == "3 sessions Claude Code seront arrêtées, dont 1 active. 1 serveur sera arrêté : Atlas (port 3000).")
    }

    /// Claude garde le Mac éveillé pendant qu'une session travaille : on doit pouvoir le quitter, avec la confirmation.
    @Test func claudeCanBeQuitWhileItsSessionsWork() throws {
        var mac = FakeMac(); mac.run(5)
        mac.diagnosis.occupation.awake = [10, 20]
        let claude = try #require(mac.item("app:com.anthropic.claudefordesktop")), chrome = try #require(mac.item("app:com.google.Chrome"))
        #expect(mac.diagnosis.button(claude)?.confirmation?.message.contains("3 sessions Claude Code") == true)
        #expect(mac.diagnosis.button(chrome) == nil)
        mac.diagnosis.frontmost = "com.anthropic.claudefordesktop"
        #expect(mac.diagnosis.button(claude) == nil)
    }

    @Test func nothingIsListedTwice() {
        var mac = FakeMac(); mac.run(3 * 3600, step: 60)
        for selection in [Resource?.none, .cpu, .memory, .storage] {
            let ids = mac.diagnosis.report(selection: selection).sections.flatMap(\.rows).map(\.id)
            #expect(Set(ids).count == ids.count)
        }
    }

    @Test func silentDockerIsUnavailable() {
        var mac = FakeMac(); mac.diagnosis.docker = .unavailable; mac.run(5)
        #expect(mac.rows(.running).contains { $0.title == "Docker" && $0.subtitle == "État indisponible" && $0.button == nil })
    }

    @Test func sessionChoices() {
        var mac = FakeMac(); mac.run(5)
        let byMemory = mac.diagnosis.sessionChoices(byMemory: true)
        // La session 2 attend depuis une heure mais fait tourner un serveur : elle n'est pas présélectionnée.
        #expect(byMemory.filter(\.inactive).map(\.title) == ["Session 1"] && byMemory.first?.title == "Session 1")
        #expect(byMemory.first { $0.title == "Session 2" }?.subtitle == "Atlas · Inactive depuis 1 h · serveur, port 3000")
        #expect(byMemory.first { $0.title == "Session 0" }?.subtitle == "Atlas · Active")
        mac.load = [40: 0.2]; mac.run(5)
        #expect(mac.diagnosis.sessionChoices(byMemory: false).first?.title == "Session 0")
    }

    @Test func severalSimulators() throws {
        var mac = FakeMac()
        mac.add(65, "/Library/Developer/PrivateFrameworks/launchd_sim"); mac.simulators[65] = Simulator(id: "B", name: "iPhone 17", platform: "iOS"); mac.run(5)
        let row = try #require(mac.rows(.running).first)
        #expect(row.title == "2 simulateurs iOS" && row.subtitle == "Nimbus Tests, iPhone 17" && row.buttonTitle == "Éteindre…")
    }

    @Test func restartRule() {
        var mac = FakeMac(); mac.run(5)
        #expect(mac.diagnosis.report().restart == nil)
        mac.diagnosis.pendingUpdate = "macOS 27.3.1"
        #expect(mac.diagnosis.report().restart == RestartNotice(urgent: false, detail: "macOS 27.3.1 en attente"))
        mac.diagnosis.storage.temporary = .init(bytes: 31_000_000_000, date: Date())
        #expect(mac.diagnosis.report().restart?.detail == "macOS 27.3.1 · jusqu’à 31 Go à libérer")
        mac.sample.free = 18_000_000_000; mac.run(5)
        let report = mac.diagnosis.report()
        #expect(report.title == "Stockage presque plein" && report.restart == RestartNotice(urgent: true, detail: "Jusqu’à 31 Go à libérer · macOS 27.3.1"))
        mac.diagnosis.storage.temporary = .init(bytes: 2_000_000_000, date: Date())
        #expect(mac.diagnosis.report().restart?.urgent == false)
    }

    @Test func restartWarnsAboutArchives() {
        var mac = FakeMac(); mac.run(5)
        #expect(!mac.diagnosis.restartConfirmation().destructive)
        mac.diagnosis.storage.unsavedArchives = ["/private/tmp/a.xcarchive", "/private/tmp/b.xcarchive"]
        #expect(mac.diagnosis.restartConfirmation().destructive && mac.diagnosis.restartConfirmation().message.hasPrefix("2 archives Xcode et tous"))
    }

    @Test func alwaysConfirmSetting() {
        var mac = FakeMac(); mac.run(3 * 3600, step: 60); mac.diagnosis.alwaysConfirm = true
        #expect(mac.rows(.idle, .memory).allSatisfy { $0.confirmation != nil })
    }

    @Test("Au lancement, les jauges s'affichent avant la liste des processus")
    func gaugesFirst() {
        var diagnosis = Diagnosis()
        #expect(!diagnosis.levels.isMeasured)
        diagnosis.levels.add(SystemSample(cpu: 0.42), at: 0)
        #expect(!diagnosis.isReady)
        for report in [diagnosis.report(), diagnosis.summary()] {
            #expect(report.title == "Analyse en cours" && report.gauges == diagnosis.gauges() && report.sections.isEmpty)
        }
    }
}
