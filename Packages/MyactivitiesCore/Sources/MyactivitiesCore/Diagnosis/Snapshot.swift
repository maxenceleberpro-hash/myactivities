import Foundation

/// Le diagnostic sous une forme stable, pour la ligne de commande et les assistants.
/// Clés et codes en anglais, tailles en octets, parts de 0 à 1 : aucun texte mis en forme.
public struct Snapshot: Codable, Sendable, Equatable {
    public enum Grade: String, Codable, Sendable { case normal, elevated, critical, undetermined }

    public struct Verdict: Codable, Sendable, Equatable {
        public var level: Grade
        public var cause: String?
        /// false : la charge du processeur n'a pas été suivie assez longtemps. Le niveau réel peut être plus élevé.
        public var complete: Bool
    }

    public struct Processor: Codable, Sendable, Equatable {
        /// Part de la puce entière, moyenne des 20 dernières secondes.
        public var usage: Double
        public var gpuUsage: Double?
        public var level: Grade
        public var thermallyThrottled: Bool
    }

    public struct Memory: Codable, Sendable, Equatable {
        /// Pression indiquée par macOS.
        public var pressure: Grade
        public var swapBytesPerSecond: Double
        public var level: Grade
    }

    public struct Storage: Codable, Sendable, Equatable {
        public var freeBytes: UInt64
        public var totalBytes: UInt64
        public var level: Grade
        /// Derniers calculs faits par l'app. Absents si elle n'a jamais tourné.
        public var temporaryBytes: UInt64?
        public var simulatorBytes: UInt64?
        public var derivedDataBytes: UInt64?
        public var measuredAt: Date?
    }

    public struct Element: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var kind: String
        public var name: String
        public var project: String?
        /// Part de la puce entière.
        public var cpu: Double
        public var memoryBytes: UInt64
        public var processCount: Int
        public var state: String?
        /// Pour une session, donnée par Claude Code. Sinon, une durée minimale : elle part du début de l'observation.
        public var idleSeconds: Double?
        public var port: UInt16?
        public var runtime: String?
        public var connections: Int?
        /// Élément dans lequel celui-ci a été lancé.
        public var parent: String?
        /// Éléments qui s'arrêteraient avec celui-ci.
        public var hosts: [String]?
        /// L'app proposerait de l'arrêter, avec confirmation si nécessaire.
        public var canStop: Bool
        /// Raison pour laquelle l'app ne le propose pas.
        public var protectedBecause: String?
        public var about: String?
    }

    public struct DockerProject: Codable, Sendable, Equatable {
        public var name: String
        public var containers: [String]
        public var memoryBytes: UInt64
        /// Connexions ouvertes depuis ce Mac. nil : aucun port publié, donc rien à observer.
        public var connections: Int?
    }

    public struct Docker: Codable, Sendable, Equatable {
        public var state: String
        public var projects: [DockerProject]
    }

    public var schemaVersion = 1
    public var demo: Bool?
    public var date: Date
    public var observedSeconds: Double
    public var verdict: Verdict
    public var cpu: Processor
    public var memory: Memory
    public var storage: Storage
    public var docker: Docker
    public var pendingMacOSUpdate: String?
    /// Du plus gros calcul au plus petit.
    public var items: [Element]

    public enum Order: String, Sendable, CaseIterable { case cpu, memory }

    public func sorted(by order: Order) -> [Element] {
        items.sorted { a, b in
            switch order {
            case .cpu: a.cpu != b.cpu ? a.cpu > b.cpu : a.id < b.id
            case .memory: a.memoryBytes != b.memoryBytes ? a.memoryBytes > b.memoryBytes : a.id < b.id
            }
        }
    }
}

extension Snapshot.Grade {
    init(_ level: Level) { self = switch level { case .normal: .normal; case .sustained: .elevated; case .critical: .critical } }
}

extension SystemTask {
    /// Nom et rôle en anglais, pour les échanges hors de l'interface.
    var exported: (code: String, name: String, about: String) {
        switch self {
        case .spotlight: ("spotlight", "Spotlight", "Search indexing. Settles on its own.")
        case .fileSync: ("file_sync", "File sync", "iCloud Drive and other cloud storage.")
        case .photos: ("photos", "Photo analysis", "Recognition in Photos. Settles on its own.")
        case .timeMachine: ("time_machine", "Time Machine", "Backup in progress.")
        case .updates: ("updates", "Software updates", "Downloading or preparing an update.")
        case .security: ("security", "Security checks", "macOS verifying apps.")
        case .display: ("display", "WindowServer", "Draws windows and screens.")
        case .simulators: ("simulator_services", "Simulator services", "Shared by the running simulators.")
        case .other(let name): (name, name, "macOS process.")
        }
    }
}

extension Diagnosis {
    public func snapshot(observed: Double) -> Snapshot {
        let processor: Snapshot.Grade = levels.cpuLevel > .normal || levels.cpu.isConclusive ? .init(levels.cpuLevel) : .undetermined
        let known = level, complete = processor != .undetermined
        let pressure: Snapshot.Grade = levels.last.pressure >= 4 ? .critical : levels.last.pressure >= 2 ? .elevated : .normal
        let measured = [storage.temporary, storage.simulators, storage.derivedData].compactMap { $0?.date }.min()
        return Snapshot(
            date: now, observedSeconds: observed.rounded(),
            // Un niveau critique est définitif : aucune autre mesure ne le ferait redescendre.
            verdict: .init(level: known == .normal && !complete ? .undetermined : .init(known), cause: cause?.rawValue, complete: complete || known == .critical),
            cpu: .init(usage: Self.rounded(levels.cpu.value), gpuUsage: levels.last.gpu.map { _ in Self.rounded(levels.gpu.value) }, level: processor, thermallyThrottled: levels.last.throttled),
            memory: .init(pressure: pressure, swapBytesPerSecond: levels.last.swapRate.rounded(), level: .init(levels.memoryLevel)),
            storage: .init(freeBytes: levels.last.free, totalBytes: levels.last.total, level: .init(levels.storage),
                           temporaryBytes: storage.temporary?.bytes, simulatorBytes: storage.simulators?.bytes, derivedDataBytes: storage.derivedData?.bytes, measuredAt: measured),
            docker: exportedDocker, pendingMacOSUpdate: pendingUpdate,
            items: items.map { exported($0, observed: observed) }.sorted { $0.cpu != $1.cpu ? $0.cpu > $1.cpu : $0.id < $1.id })
    }

    private static func rounded(_ share: Double) -> Double { (share * 10_000).rounded() / 10_000 }

    private var exportedDocker: Snapshot.Docker {
        let state = switch docker { case .absent: "not_running"; case .unavailable: "unavailable"; case .running: "running" }
        return .init(state: state, projects: projects.map { project in
            let published = project.containers.contains { !$0.ports.isEmpty }
            return .init(name: project.name, containers: project.containers.map(\.name), memoryBytes: project.containers.reduce(0) { $0 + $1.memory },
                         connections: published ? project.containers.reduce(0) { $0 + connections($1) } : nil)
        })
    }

    private func exportedID(_ item: Item) -> String {
        switch item.kind {
        case .system(let task): "system:" + task.exported.code
        case .detached: "detached:" + exportedName(item)
        default: item.id
        }
    }

    private func exportedName(_ item: Item) -> String {
        switch item.kind {
        case .system(let task): task.exported.name
        case .build: "Build tools"
        case .detached: item.name.replacingOccurrences(of: " (invisible)", with: " (headless)")
        default: item.name
        }
    }

    private func exported(_ item: Item, observed: Double) -> Snapshot.Element {
        let inside = nested(in: item)
        var element = Snapshot.Element(id: exportedID(item), kind: "process", name: exportedName(item), project: Classifier.project(item.directory), cpu: Self.rounded(item.cpu), memoryBytes: item.memory, processCount: item.pids.count,
                                       parent: item.parent.flatMap { id in items.first { $0.id == id }.map(exportedID) }, hosts: inside.isEmpty ? nil : inside.map(exportedID).sorted(), canStop: button(item) != nil)
        // Trop court pour dire quoi que ce soit de l'inactivité.
        // La première mesure arrive après une seconde : une minute d'observation donne un peu moins d'une minute d'inactivité.
        if observed >= Thresholds.window - 1, idle(item) >= Thresholds.window - 5 { element.idleSeconds = idle(item).rounded() }
        switch item.kind {
        case .app(let app):
            element.kind = "app"
            element.state = !app.isOpen ? "background_services" : app.bundleID == frontmost ? "frontmost" : "open"
            element.protectedBecause = switch guardReason(item) {
            case .ownApp: "myactivities_itself"
            case .frontmost: "frontmost"
            case .audio: "using_audio"
            case .awake: "preventing_sleep"
            case nil: app.isOpen ? nil : "relaunched_by_macos"
            }
        case .server(let port, let runtime):
            element.kind = "dev_server"; element.port = port; element.runtime = runtime; element.connections = item.connections
        case .simulator(let simulator):
            element.kind = "simulator"; element.about = simulator.platform
        case .session:
            element.kind = "claude_session"
            element.idleSeconds = waiting(item)?.rounded()
            element.state = waiting(item) == nil ? "working" : isInactive(item) ? "inactive" : "waiting"
            element.canStop = true
        case .system(let task):
            element.kind = "macos"; element.about = task.exported.about; element.protectedBecause = "macos"
        case .build:
            element.kind = "build"; element.about = "Xcode and developer tools."
        case .detached:
            element.kind = "orphan"; element.about = "The program that launched it has ended."
        case .process: break
        }
        return element
    }
}

/// Le journal tenu par l'app, en lecture seule.
public struct UsageHistory: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        public var id: String
        public var kind: String
        public var name: String
        /// Temps de calcul, en secondes d'un cœur.
        public var cpuSeconds: Double
        public var averageMemoryBytes: UInt64
        public var seenSeconds: Double
        public var frontmostSeconds: Double
        /// Connexions, session au travail ou éléments lancés par lui.
        public var workingSeconds: Double
        /// Rien n'indique qu'il ait servi. Absent quand la question n'a pas de sens, par exemple pour macOS.
        public var unused: Bool?
    }

    public var schemaVersion = 1
    public var demo: Bool?
    public var period: String
    /// Durée suivie par l'app, veille exclue. 0 : aucun journal.
    public var measuredSeconds: Double
    public var totalCPUSeconds: Double
    public var entries: [Entry]

    public static let folder = URL.applicationSupportDirectory.appending(path: "Myactivities/journal")

    /// L'app enregistre toutes les 5 minutes : les dernières peuvent manquer.
    public static func read(_ period: JournalPeriod, folder: URL = folder, order: Snapshot.Order = .cpu, limit: Int = 20, now: Date = Date()) -> UsageHistory {
        let store = JournalStore(folder: folder), today = store.read(now)
        let digest = switch period {
        case .hour: JournalDigest(today.filter { $0.start == Calendar.current.dateInterval(of: .hour, for: now)?.start })
        case .today: JournalDigest(today)
        case .week: JournalDigest(store.past(now: now) + today)
        }
        return UsageHistory(digest, period: period, order: order, limit: limit)
    }

    init(_ digest: JournalDigest, period: JournalPeriod, order: Snapshot.Order, limit: Int) {
        let span = max(digest.measured, 1)
        self.period = period.rawValue
        measuredSeconds = digest.measured.rounded()
        totalCPUSeconds = digest.busy.rounded()
        entries = Array(digest.entries.map { key, entry in
            var id = key, name = entry.name, kind = entry.kind.rawValue
            switch entry.kind {
            case .system: let task = Diagnosis.task(entry).exported; id = "system:" + task.code; name = task.name; kind = "macos"
            case .server: kind = "dev_server"
            case .session: kind = "claude_session"
            case .detached: kind = "orphan"; name = name.replacingOccurrences(of: " (invisible)", with: " (headless)"); id = "detached:" + name
            case .build: name = "Build tools"
            case .app, .process, .service, .simulator: break
            }
            let judged = entry.kind != .system && entry.kind != .build
            return Entry(id: id, kind: kind, name: name, cpuSeconds: entry.cpu.rounded(), averageMemoryBytes: UInt64(max(entry.memory, 0) / span), seenSeconds: entry.seen.rounded(),
                         frontmostSeconds: entry.front.rounded(), workingSeconds: entry.work.rounded(), unused: judged ? entry.isBackground : nil)
        }.sorted { a, b in
            switch order {
            case .cpu: a.cpuSeconds != b.cpuSeconds ? a.cpuSeconds > b.cpuSeconds : a.id < b.id
            case .memory: a.averageMemoryBytes != b.averageMemoryBytes ? a.averageMemoryBytes > b.averageMemoryBytes : a.id < b.id
            }
        }.prefix(max(limit, 0)))
    }

    init(demo: Bool, period: String, measuredSeconds: Double, totalCPUSeconds: Double, entries: [Entry]) {
        self.demo = demo; self.period = period; self.measuredSeconds = measuredSeconds; self.totalCPUSeconds = totalCPUSeconds; self.entries = entries
    }
}
