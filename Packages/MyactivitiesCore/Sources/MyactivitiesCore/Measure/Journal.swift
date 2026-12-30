import Foundation

/// Ce que l'on constate sur un élément au moment d'une mesure.
struct Evidence: Sendable, Equatable {
    /// Au premier plan.
    var front = false
    /// Utilise le son ou le micro.
    var sound = false
    /// Sert à autre chose : connexions, session au travail, éléments lancés par lui.
    var work = false
    /// L'app est ouverte, et pas seulement ses services.
    var open = false
    var awake = false
}

/// Consommation d'un élément pendant une heure, ou sur une période une fois les heures réunies.
public struct JournalEntry: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case app, detached, process, service, server, session, simulator, build, system }
    public struct Part: Codable, Sendable, Equatable { public var cpu = 0.0; public var memory = 0.0 }

    public var kind: Kind
    public var name: String
    /// Paquet de l'app, ou exécutable. Les arguments de lancement ne sont jamais notés : ils peuvent contenir des secrets.
    public var path: String?
    /// Processus de macOS, port d'un serveur ou dossier d'un programme.
    public var detail: String?
    /// App avec une icône dans le Dock.
    public var regular = false
    /// Temps de calcul, en secondes d'un cœur.
    public var cpu = 0.0
    /// Mémoire multipliée par la durée, en octets-secondes : donne la moyenne sur la période.
    public var memory = 0.0
    public var instances = 1
    public var seen = 0.0
    public var front = 0.0, sound = 0.0, work = 0.0, open = 0.0, awake = 0.0
    public var parts: [String: Part] = [:]

    init(kind: Kind, name: String, path: String? = nil, detail: String? = nil, regular: Bool = false) {
        self.kind = kind; self.name = name; self.path = path; self.detail = detail; self.regular = regular
    }

    mutating func add(_ other: JournalEntry) {
        name = other.name; path = other.path ?? path; detail = other.detail ?? detail; regular = regular || other.regular
        cpu += other.cpu; memory += other.memory; seen += other.seen
        instances = other.instances
        front += other.front; sound += other.sound; work += other.work; open += other.open; awake += other.awake
        for (key, part) in other.parts { parts[key, default: Part()].cpu += part.cpu; parts[key, default: Part()].memory += part.memory }
    }

    /// Rien n'indique que l'élément a servi. macOS, les compilations et les sessions ne sont pas jugés ainsi.
    public var isBackground: Bool {
        switch kind {
        case .app: front == 0 && sound == 0 && work == 0
        case .server, .simulator, .session: work == 0
        case .detached, .process, .service: true
        case .system, .build: false
        }
    }
}

public struct JournalHour: Codable, Sendable, Equatable {
    public var start: Date
    /// Durée réellement mesurée, veille exclue.
    public var measured = 0.0
    /// Calcul total du Mac, en secondes d'un cœur.
    public var busy = 0.0
    public var entries: [String: JournalEntry] = [:]
}

public enum JournalPeriod: String, CaseIterable, Sendable { case hour, today, week }

/// Heures réunies pour l'affichage.
public struct JournalDigest: Sendable, Equatable {
    public var measured = 0.0
    public var busy = 0.0
    public var entries: [String: JournalEntry] = [:]
    public init() {}

    init(_ hours: [JournalHour]) {
        for hour in hours.sorted(by: { $0.start < $1.start }) {
            measured += hour.measured
            busy += hour.busy
            for (key, entry) in hour.entries { if entries[key] == nil { entries[key] = entry } else { entries[key]!.add(entry) } }
        }
    }
}

/// Additionne la consommation réelle de chaque élément, heure par heure. Ne garde que le jour en cours en mémoire.
struct Journal: Sendable {
    private(set) var hours: [JournalHour] = []
    private var previous: [ProcessKey: (cpu: UInt64?, name: String)] = [:]
    private var last: Double?
    private var lastSystem: Double?

    init(hours: [JournalHour] = []) { self.hours = hours }

    /// En dessous, un élément n'est pas gardé une fois l'heure terminée.
    static let usefulCPU = 1.0
    static let usefulMemory = 20.0 * 1_048_576
    /// Au-delà, le Mac n'a pas été suivi : on ne répartit rien sur ce trou.
    static let longestGap = 300.0

    /// `processes` donne le calcul cumulé. Celui des processus de macOS n'est fourni que si `ps` vient d'être lu (`systemFresh`).
    mutating func record(_ items: [Item], processes: [ProcessSample], systemFresh: Bool, busy: Double, at time: Double, now: Date, describe: (Item) -> Evidence, place: (Item) -> String? = { _ in nil }) {
        let elapsed = last.map { time - $0 }, isTracked = elapsed.map { $0 > 0 && $0 <= Self.longestGap } ?? false
        let systemElapsed = lastSystem.map { time - $0 }
        defer { last = time; if systemFresh { lastSystem = time } }

        // Un compteur jamais vu part de zéro s'il est né depuis la dernière lecture. Au premier passage, il sert seulement de repère.
        var spent = [Double](repeating: 0, count: processes.count), names: [String] = []
        names.reserveCapacity(processes.count)
        var table: [ProcessKey: (cpu: UInt64?, name: String)] = [:], index: [ProcessKey: Int] = [:]
        table.reserveCapacity(processes.count); index.reserveCapacity(processes.count)
        for (position, process) in processes.enumerated() {
            let old = previous[process.key], span = process.key.start == 0 ? systemElapsed : elapsed
            index[process.key] = position
            names.append(old?.name ?? process.name)
            table[process.key] = (process.cpu ?? old?.cpu, names[position])
            guard isTracked, let cpu = process.cpu, let span, old == nil || old?.cpu != nil else { continue }
            let before = old?.cpu ?? 0
            let seconds = cpu >= before ? Double(cpu - before) / 1e9 : 0
            // Plus que ce que la puce peut calculer : c'est un ancien processus vu pour la première fois.
            if seconds <= span * SystemReader.cores * 1.1 + 0.1 { spent[position] = seconds }
        }
        previous = table
        guard isTracked, let elapsed else { return }

        let start = Calendar.current.dateInterval(of: .hour, for: now)?.start ?? now
        if hours.last?.start != start {
            if !hours.isEmpty { hours[hours.count - 1] = Self.pruned(hours[hours.count - 1]) }
            hours.append(JournalHour(start: start))
        }
        var hour = hours.removeLast()
        hour.measured += elapsed
        hour.busy += busy * elapsed * SystemReader.cores
        var touched: Set<String> = []
        for item in items {
            let positions = item.pids.compactMap { index[$0] }
            guard let first = positions.first else { continue }
            let key = Self.key(item)
            if hour.entries[key] == nil { hour.entries[key] = Self.entry(item, path: processes[first].path, process: processes[first].name, place: place(item)) }
            let isFirst = touched.insert(key).inserted
            // Modifié sur place : une copie par élément et par mesure coûterait plus que tout le reste.
            Self.add(item, describe(item), positions, processes, spent, names, elapsed, isFirst, to: &hour.entries[key]!)
        }
        hours.append(hour)
    }

    private static func add(_ item: Item, _ evidence: Evidence, _ positions: [Int], _ processes: [ProcessSample], _ spent: [Double], _ names: [String], _ elapsed: Double, _ isFirst: Bool, to entry: inout JournalEntry) {
        for position in positions {
            let memory = Double(processes[position].memory ?? 0) * elapsed, cpu = spent[position]
            entry.cpu += cpu
            entry.memory += memory
            guard cpu > 0 || memory > 0 else { continue }
            func add(_ part: inout JournalEntry.Part) { part.cpu += cpu; part.memory += memory }
            add(&entry.parts[names[position], default: .init()])
        }
        if case .app(let app) = item.kind, app.regular { entry.regular = true }
        // Plusieurs sessions d'un même projet partagent une ligne : la durée n'est comptée qu'une fois.
        guard isFirst else {
            entry.instances += max(item.roots.count, 1)
            if evidence.work { entry.work = min(entry.work + elapsed, entry.seen) }
            return
        }
        entry.seen += elapsed
        entry.instances = max(item.roots.count, 1)
        if evidence.front { entry.front += elapsed }
        if evidence.sound { entry.sound += elapsed }
        if evidence.work { entry.work += elapsed }
        if evidence.open { entry.open += elapsed }
        if evidence.awake { entry.awake += elapsed }
    }

    /// Identifiant qui reste le même d'un lancement à l'autre.
    static func key(_ item: Item) -> String {
        switch item.kind {
        case .app(let app): "app:" + app.path
        case .session: "session:" + (Classifier.project(item.directory) ?? "")
        default: item.id
        }
    }

    private static func entry(_ item: Item, path: String, process: String, place: String?) -> JournalEntry {
        switch item.kind {
        case .app(let app): return JournalEntry(kind: .app, name: item.name, path: app.path, regular: app.regular)
        case .detached: return JournalEntry(kind: .detached, name: item.name, path: Classifier.bundle(in: path) ?? path)
        case .process: return JournalEntry(kind: .process, name: item.name, path: path, detail: place)
        case .server(let port, let runtime): return JournalEntry(kind: .server, name: item.name, path: item.directory, detail: "\(runtime), port \(port)")
        case .session: return JournalEntry(kind: .session, name: Classifier.project(item.directory) ?? "Claude Code", path: item.directory)
        case .simulator: return JournalEntry(kind: .simulator, name: item.name)
        case .build: return JournalEntry(kind: .build, name: item.name)
        case .system(let task):
            if Classifier.isThirdPartyService(path) { return JournalEntry(kind: .service, name: item.name, path: path) }
            return JournalEntry(kind: .system, name: item.name, detail: task == .simulators ? "" : process)
        }
    }

    /// Une heure terminée ne garde que l'utile. Le reste demeure compté dans le total du Mac.
    static func pruned(_ hour: JournalHour) -> JournalHour {
        var result = hour
        result.entries = hour.entries.filter { $0.value.kind == .detached || $0.value.cpu >= usefulCPU || $0.value.memory >= usefulMemory * max(hour.measured, 1) }.mapValues { entry in
            var entry = entry
            let byCPU = entry.parts.sorted { $0.value.cpu > $1.value.cpu }.prefix(4), byMemory = entry.parts.sorted { $0.value.memory > $1.value.memory }.prefix(4)
            let kept = Set(byCPU.map(\.key) + byMemory.map(\.key))
            entry.parts = entry.parts.filter { kept.contains($0.key) }
            return entry
        }
        return result
    }

    /// Retire les jours terminés, à écrire une dernière fois.
    mutating func takeFinishedDays(now: Date) -> [JournalHour] {
        let today = Calendar.current.startOfDay(for: now), finished = hours.filter { $0.start < today }
        if !finished.isEmpty { hours.removeAll { $0.start < today } }
        return finished
    }
}

/// Les identifiants écrits avant la traduction contenaient des textes français. Ils sont ramenés à leur forme actuelle,
/// pour que le journal déjà enregistré sur le Mac reste lisible et garde ses lignes.
public enum LegacyIdentifiers {
    static let systemCodes: [String: String] = [
        "Spotlight": "spotlight", "Synchronisation de fichiers": "file_sync", "Analyse des photos": "photos", "Time Machine": "time_machine",
        "Mises à jour": "updates", "Contrôles de sécurité": "security", "Affichage": "display", "Services des simulateurs": "simulator_services",
    ]
    static let suffix = " (invisible)"

    /// Ancien identifiant (en français) vers l’identifiant stable. Sert aux journaux et aux réglages déjà écrits.
    public static func key(_ key: String) -> String {
        if key.hasPrefix("system:"), let code = systemCodes[String(key.dropFirst("system:".count))] { return "system:" + code }
        if key.hasPrefix("detached:"), key.hasSuffix(suffix) { return String(key.dropLast(suffix.count)) }
        return key
    }

    static func name(_ entry: JournalEntry) -> String {
        guard entry.kind == .detached, entry.name.hasSuffix(suffix) else { return entry.name }
        return String(entry.name.dropLast(suffix.count))
    }
}

/// Un fichier par jour, sept jours au plus.
struct JournalStore: Sendable {
    let folder: URL
    static let days = 7

    static func name(_ day: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d.json", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func read(_ day: Date) -> [JournalHour] {
        let hours = (try? Data(contentsOf: folder.appending(path: Self.name(day)))).flatMap { try? JSONDecoder().decode([JournalHour].self, from: $0) } ?? []
        return hours.map(Self.normalized)
    }

    /// Fusionne les entrées dont l'identifiant a changé depuis leur écriture.
    static func normalized(_ hour: JournalHour) -> JournalHour {
        var result = hour
        result.entries = [:]
        for (key, entry) in hour.entries {
            var entry = entry
            entry.name = LegacyIdentifiers.name(entry)
            let id = LegacyIdentifiers.key(key)
            if var existing = result.entries[id] { existing.add(entry); result.entries[id] = existing } else { result.entries[id] = entry }
        }
        return result
    }

    /// Les heures doivent appartenir au même jour.
    func write(_ hours: [JournalHour]) {
        guard let day = hours.first?.start, let data = try? JSONEncoder().encode(hours.map(Journal.pruned)) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appending(path: Self.name(day)), options: .atomic)
    }

    func past(now: Date) -> [JournalHour] {
        (1..<Self.days).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: now) }.flatMap(read)
    }

    /// Ne supprime que les fichiers écrits par le journal.
    func removeOld(now: Date) {
        guard let limit = Calendar.current.date(byAdding: .day, value: -(Self.days - 1), to: now).map(Self.name) else { return }
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where file.wholeMatch(of: /\d{4}-\d{2}-\d{2}\.json/) != nil && file < limit {
            try? FileManager.default.removeItem(at: folder.appending(path: file))
        }
    }
}
