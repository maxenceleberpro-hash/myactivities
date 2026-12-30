import Foundation

/// Mesure le Mac à intervalle régulier et tient le diagnostic à jour.
public actor Monitor {
    /// Ce que seule l'app connaît : apps ouvertes, app au premier plan, réglages.
    public struct Context: Sendable {
        public var frontmost: String?
        public var apps: [RunningApp]
        public var ignored: Set<String>
        public var alwaysConfirm: Bool
        public init(frontmost: String?, apps: [RunningApp], ignored: Set<String>, alwaysConfirm: Bool) {
            self.frontmost = frontmost; self.apps = apps; self.ignored = ignored; self.alwaysConfirm = alwaysConfirm
        }
    }

    private let system = SystemReader()
    private let reader = ProcessReader()
    private let storageFile: URL?
    /// Lit le dernier calcul de l'app sans le refaire ni l'enregistrer : pour la ligne de commande.
    private let readOnly: Bool
    private var history = CPUHistory()
    private var diagnosis = Diagnosis()
    private var systemUsage: [pid_t: (cpu: UInt64, memory: UInt64)] = [:]
    private var simulators: [ProcessKey: Simulator] = [:]
    private var directories: [ProcessKey: String] = [:]
    private var ports: [pid_t: PortUse] = [:]
    private var sessions: [pid_t: ClaudeSession] = [:]
    private var last = (system: -Double.infinity, details: -Double.infinity, docker: -Double.infinity, storage: -Double.infinity)
    private var headless: [ProcessKey: Bool] = [:]
    private var driven: Set<pid_t> = []
    private var places: [String: String?] = [:]
    private let journalStore: JournalStore?
    private var journal: Journal
    private var lastSave = 0.0
    private var dockerBusy = false, storageBusy = false, dockerFresh = false

    public init(storageFile: URL? = nil, journalFolder: URL? = nil, readOnly: Bool = false) {
        self.storageFile = storageFile
        self.readOnly = readOnly
        let journalFolder = readOnly ? nil : journalFolder
        journalStore = journalFolder.map(JournalStore.init)
        journal = Journal(hours: journalStore?.read(Date()) ?? [])
        if let storageFile, let data = try? Data(contentsOf: storageFile), let saved = try? JSONDecoder().decode(StorageReport.self, from: data) { diagnosis.storage = saved }
        // Première lecture : sert de point de départ aux suivantes.
        _ = system.read()
    }

    /// Les trois jauges seules, en moins d'une milliseconde. À appeler avant la première mesure complète.
    public func glance() -> Diagnosis {
        diagnosis.levels.add(system.read(), at: ProcessInfo.processInfo.systemUptime)
        return diagnosis
    }

    /// `open` : le menu est affiché, on mesure plus finement.
    public func tick(open: Bool, context: Context) -> Diagnosis {
        let time = ProcessInfo.processInfo.systemUptime, now = Date(), me = getuid()
        diagnosis.uptime = time
        diagnosis.now = now
        diagnosis.frontmost = context.frontmost
        diagnosis.ignored = context.ignored
        diagnosis.alwaysConfirm = context.alwaysConfirm
        diagnosis.levels.add(system.read(), at: time)

        var processes = reader.read()
        // `ps` coûte dix fois plus que le reste : seulement si le détail sert.
        let systemFresh = open || diagnosis.levels.cpuLevel > .normal || time - last.system >= 60
        if systemFresh { systemUsage = ProcessReader.readSystem(); last.system = time }
        for index in processes.indices {
            let process = processes[index]
            if let cpu = process.cpu {
                let age = now.timeIntervalSince1970 - Double(process.key.start) / 1e6
                if process.key.start > 0, age > 0.05, age < CPUHistory.window, !history.has(process.key) { history.add(process.key, 0, at: time - age) }
                history.add(process.key, cpu, at: time)
            } else if let usage = systemUsage[process.pid] {
                processes[index].memory = usage.memory
                if systemFresh { processes[index].cpu = usage.cpu; history.add(process.key, usage.cpu, at: time) }
            }
        }
        history.keep(Set(processes.map(\.key)))

        if open || time - last.details >= 15 { readDetails(processes, me); last.details = time }
        for process in processes where process.uid == me && process.name == "launchd_sim" && simulators[process.key] == nil { simulators[process.key] = Self.simulator(process.pid) }

        var classifier = Classifier(processes: processes)
        classifier.sessions = sessions
        classifier.ports = ports
        for process in processes {
            if let simulator = simulators[process.key] { classifier.simulators[process.pid] = simulator }
            if let directory = directories[process.key] { classifier.directories[process.pid] = directory }
        }
        classifier.apps = context.apps
        classifier.now = now
        classifier.headless = findHeadless(processes, me)
        classifier.driven = driven
        let history = history
        classifier.share = { history.share($0, cores: SystemReader.cores) }
        diagnosis.items = classifier.items()

        let backend = processes.first { $0.uid == me && $0.name == "com.docker.backend" }
        if backend == nil { diagnosis.docker = .absent; diagnosis.dockerConnections = [:]; last.docker = -.infinity } else if !dockerBusy, time - last.docker >= (open ? 10 : 60) { last.docker = time; refreshDocker() }
        diagnosis.noteActivity(dockerFresh: dockerFresh)
        dockerFresh = false
        record(processes, systemFresh: systemFresh, at: time, now: now)

        if !readOnly, !storageBusy, time - last.storage >= 1800 { last.storage = time; refreshStorage(maximumAge: 3 * 3600) }
        return diagnosis
    }

    // MARK: Journal

    private func record(_ processes: [ProcessSample], systemFresh: Bool, at time: Double, now: Date) {
        let hosts = Set(diagnosis.items.compactMap(\.parent)), diagnosis = diagnosis
        for item in diagnosis.items where item.kind == .process && places[item.id] == nil {
            places[item.id] = .some(item.roots.first.flatMap { Classifier.project(ProcessReader.workingDirectory(of: $0.pid)) })
        }
        let places = places
        journal.record(diagnosis.items, processes: processes, systemFresh: systemFresh, busy: diagnosis.levels.last.cpu, at: time, now: now,
                       describe: { diagnosis.evidence($0, hosts: hosts) }, place: { places[$0.id] ?? nil })
        guard let journalStore else { return }
        let finished = journal.takeFinishedDays(now: now)
        for day in Dictionary(grouping: finished, by: { Calendar.current.startOfDay(for: $0.start) }).values { journalStore.write(day.sorted { $0.start < $1.start }) }
        if !finished.isEmpty || lastSave == 0 { journalStore.removeOld(now: now) }
        if lastSave == 0 { lastSave = time } else if time - lastSave >= 300 { saveJournal(); lastSave = time }
    }

    public func saveJournal() { journalStore?.write(journal.hours) }

    public func journal(_ period: JournalPeriod) -> JournalDigest {
        let now = Date()
        switch period {
        case .hour: return JournalDigest(journal.hours.filter { $0.start == Calendar.current.dateInterval(of: .hour, for: now)?.start })
        case .today: return JournalDigest(journal.hours)
        case .week: return JournalDigest((journalStore?.past(now: now) ?? []) + journal.hours)
        }
    }

    /// Les arguments ne sont lus qu'une fois par navigateur, et ne sont pas gardés.
    private func findHeadless(_ processes: [ProcessSample], _ me: uid_t) -> Set<pid_t> {
        var known: [ProcessKey: Bool] = [:], result: Set<pid_t> = []
        for process in processes where process.uid == me && process.parent <= 1 && Classifier.browsers.contains(process.name) {
            let isHeadless = headless[process.key] ?? ProcessReader.arguments(of: process.pid).contains { $0.hasPrefix("--headless") || $0 == "-headless" }
            known[process.key] = isHeadless
            if isHeadless { result.insert(process.pid) }
        }
        headless = known
        return result
    }

    public func current() -> Diagnosis { diagnosis }

    /// Demandé à l'ouverture du détail du redémarrage.
    public func refreshStorageIfOlder(than age: Double) { if !readOnly, !storageBusy { refreshStorage(maximumAge: age) } }

    /// Après une action : relit Docker sans attendre.
    public func expireDocker() { last.docker = -.infinity }

    private func readDetails(_ processes: [ProcessSample], _ me: uid_t) {
        sessions = ClaudeSessionReader.read()
        diagnosis.occupation = Occupation.read()
        diagnosis.pendingUpdate = StorageReader.pendingUpdate()
        ports = [:]
        driven = Set(headless.lazy.filter(\.value).map(\.key.pid).filter { !Sockets.read(pid: $0).established.isEmpty })
        var known: [ProcessKey: String] = [:]
        diagnosis.dockerConnections = [:]
        for process in processes where process.uid == me {
            if process.name == "com.docker.backend" {
                for (port, count) in Sockets.read(pid: process.pid).established { diagnosis.dockerConnections[port, default: 0] += count }
            } else if Classifier.isRuntime(process.name) {
                let use = Sockets.read(pid: process.pid)
                if !use.listening.isEmpty { ports[process.pid] = use; known[process.key] = directories[process.key] ?? ProcessReader.workingDirectory(of: process.pid) }
            } else if Classifier.isSession(process) {
                known[process.key] = directories[process.key] ?? ProcessReader.workingDirectory(of: process.pid)
            }
        }
        directories = known
    }

    private func refreshDocker() {
        dockerBusy = true
        Task.detached(priority: .utility) {
            let containers = DockerClient.containers()
            await self.store(containers.map(DockerState.running) ?? .unavailable)
        }
    }

    private func store(_ state: DockerState) { diagnosis.docker = state; dockerBusy = false; dockerFresh = true }

    private func refreshStorage(maximumAge: Double) {
        storageBusy = true
        let previous = diagnosis.storage
        Task.detached(priority: .background) {
            await self.store(StorageReader.read(previous: previous, maximumAge: maximumAge, slowMaximumAge: 24 * 3600))
        }
    }

    private func store(_ report: StorageReport) {
        diagnosis.storage = report
        storageBusy = false
        guard let storageFile, let data = try? JSONEncoder().encode(report) else { return }
        try? FileManager.default.createDirectory(at: storageFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storageFile, options: .atomic)
    }

    /// Nom du simulateur, lu dans sa fiche : plus rapide que `simctl`.
    static func simulator(_ pid: pid_t) -> Simulator? {
        guard let argument = ProcessReader.arguments(of: pid).first(where: { $0.contains("/Devices/") }), let range = argument.range(of: "/Devices/") else { return nil }
        let id = String(argument[range.upperBound...].prefix(36))
        guard id.count == 36 else { return nil }
        let root = String(argument[..<range.upperBound])
        guard let data = FileManager.default.contents(atPath: root + id + "/device.plist"), let entry = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return Simulator(id: id, name: Simulator.fallbackName, platform: "iOS") }
        return Simulator(id: id, name: entry["name"] as? String ?? Simulator.fallbackName, platform: platform(entry["runtime"] as? String ?? ""))
    }

    static func platform(_ runtime: String) -> String {
        for (key, name) in [("watchOS", "watchOS"), ("tvOS", "tvOS"), ("xrOS", "visionOS"), ("visionOS", "visionOS")] where runtime.contains(key) { return name }
        return "iOS"
    }
}
