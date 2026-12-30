import Foundation

/// Retient depuis quand chaque élément est sans activité. Les durées partent du lancement de l'app.
public struct ActivityTracker: Sendable {
    private var active: [String: Double] = [:]
    private var traffic: [String: UInt64] = [:]
    public init() {}

    /// `time` ne compte pas la veille : un Mac endormi la nuit ne rend pas tout inactif.
    public mutating func note(_ id: String, active isActive: Bool, at time: Double) {
        if isActive || active[id] == nil { active[id] = time }
    }

    /// Vrai si le trafic a bougé depuis la dernière mesure.
    mutating func moved(_ id: String, _ bytes: UInt64) -> Bool {
        defer { traffic[id] = bytes }
        guard let previous = traffic[id] else { return false }
        return bytes > previous + 2_000
    }

    public mutating func forget(except ids: Set<String>) {
        active = active.filter { ids.contains($0.key) }
        traffic = traffic.filter { ids.contains($0.key) }
    }

    public func idle(_ id: String, at time: Double) -> Double { active[id].map { time - $0 } ?? 0 }
}

/// Tout ce que l'app sait à un instant donné. Produit le contenu du menu, sans toucher au Mac.
public struct Diagnosis: Sendable {
    public var levels = LevelTracker()
    public var items: [Item] = []
    public var docker = DockerState.absent
    /// Connexions ouvertes depuis le Mac vers les ports publiés par Docker.
    public var dockerConnections: [UInt16: Int] = [:]
    public var occupation = Occupation()
    public var frontmost: String?
    public var activity = ActivityTracker()
    public var storage = StorageReport()
    public var pendingUpdate: String?
    public var ignored: Set<String> = []
    public var alwaysConfirm = false
    public var uptime = 0.0
    public var now = Date()

    public init() {}

    static let dockerApp = "app:com.docker.docker"
    static let claudeApp = "app:com.anthropic.claudefordesktop"
    static let ownBundle = "com.maxence.myactivities"

    // MARK: Niveaux

    var level: Level { max(levels.cpuLevel, levels.memoryLevel, levels.storage) }

    /// À niveau égal, le processeur et la mémoire passent avant le stockage : ils gênent tout de suite.
    var cause: Resource? {
        guard level > .normal else { return nil }
        return levels.cpuLevel == level ? .cpu : levels.memoryLevel == level ? .memory : .storage
    }

    func gauges() -> [Gauge] {
        let cpu = levels.cpu.value, cpuLevel = levels.cpuLevel, shown = levels.gpuLeads ? levels.gpu.value : cpu
        let cpuState = levels.last.throttled ? tr("Ralenti (chaleur)") : levels.gpuLeads ? tr("Graphique") :
            cpuLevel == .critical ? tr("Très élevé") : cpuLevel == .sustained ? tr("Soutenu") : cpu >= Thresholds.cpu.sustained ? tr("Pic passager") : tr("Normal")
        let memory = levels.memoryLevel, disk = levels.last
        return [
            Gauge(resource: .cpu, value: Format.percent(shown), state: cpuState, level: cpuLevel, fill: .continuous(shown)),
            Gauge(resource: .memory, value: [tr("Normale"), tr("Élevée"), tr("Critique")][memory.rawValue - 1], state: [tr("Faible pression"), tr("Sous pression"), tr("Forte pression")][memory.rawValue - 1], level: memory, fill: .steps(memory.rawValue)),
            Gauge(resource: .storage, value: Format.disk(disk.free), state: [tr("Disponibles"), tr("Espace limité"), tr("Presque plein")][levels.storage.rawValue - 1], level: levels.storage, fill: .continuous(disk.total > 0 ? 1 - Double(disk.free) / Double(disk.total) : 0)),
        ]
    }

    // MARK: Éléments

    var sessions: [Item] { items.filter { if case .session = $0.kind { true } else { false } } }
    var servers: [Item] { items.filter { if case .server = $0.kind { true } else { false } } }
    var simulators: [Item] { items.filter { if case .simulator = $0.kind { true } else { false } } }

    func idle(_ item: Item) -> Double { activity.idle(item.id, at: uptime) }

    /// Raison de ne jamais proposer l'arrêt d'une app.
    enum Protection {
        case ownApp, frontmost, audio, awake

        var title: String {
            switch self {
            case .ownApp: tr("Cette app")
            case .frontmost: tr("En cours d’utilisation")
            case .audio: tr("Utilise le son ou le micro")
            case .awake: tr("Empêche la mise en veille")
            }
        }
    }

    func protection(_ item: Item) -> String? { guardReason(item)?.title }

    func guardReason(_ item: Item) -> Protection? {
        guard case .app(let app) = item.kind else { return nil }
        if app.bundleID == Self.ownBundle { return .ownApp }
        if app.bundleID == frontmost { return .frontmost }
        let pids = Set(item.pids.map(\.pid))
        if !pids.isDisjoint(with: occupation.audio) { return .audio }
        // Docker et Claude gardent le Mac éveillé pour ce qu'ils hébergent : leur confirmation le détaille.
        let explainsItself = item.id == Self.dockerApp || (item.id == Self.claudeApp && !hosted(by: item).isEmpty)
        if !explainsItself, !pids.isDisjoint(with: occupation.awake) { return .awake }
        return nil
    }

    func hosted(by item: Item) -> [Item] { items.filter { $0.parent == item.id } }

    func isIdle(_ item: Item) -> Bool {
        guard !ignored.contains(item.id) else { return false }
        switch item.kind {
        case .app(let app):
            guard app.regular, protection(item) == nil, item.id != Self.dockerApp, hosted(by: item).isEmpty else { return false }
            return idle(item) >= Thresholds.appIdle && item.cpu < Thresholds.quiet && item.memory >= Thresholds.usefulMemory
        case .simulator: return idle(item) >= Thresholds.simulatorIdle
        case .server: return idle(item) >= Thresholds.serviceIdle
        case .detached: return idle(item) >= Thresholds.serviceIdle && item.memory >= Thresholds.usefulMemory
        default: return false
        }
    }

    public struct Project: Sendable { public var name: String; public var containers: [Container]; public var id: String { "project:" + name } }

    var projects: [Project] {
        Dictionary(grouping: docker.containers, by: \.project).map { Project(name: $0.key, containers: $0.value.sorted { $0.name < $1.name }) }.sorted { $0.name < $1.name }
    }

    func connections(_ container: Container) -> Int { container.ports.reduce(0) { $0 + (dockerConnections[$1] ?? 0) } }

    /// Met à jour les durées d'inactivité. À appeler après chaque mesure.
    public mutating func noteActivity(dockerFresh: Bool) {
        var known: Set<String> = []
        for item in items {
            known.insert(item.id)
            switch item.kind {
            case .app(let app): activity.note(item.id, active: app.bundleID == frontmost, at: uptime)
            case .simulator: activity.note(item.id, active: item.cpu >= 2 * Thresholds.quiet, at: uptime)
            case .server: activity.note(item.id, active: item.connections > 0, at: uptime)
            case .detached: activity.note(item.id, active: item.cpu >= Thresholds.quiet, at: uptime)
            case .session: activity.note(item.id, active: item.cpu >= Thresholds.quiet / 2, at: uptime)
            default: break
            }
        }
        for project in projects {
            known.insert(project.id)
            guard dockerFresh else { continue }
            // Un conteneur sans port publié ne se juge qu'à son trafic.
            let published = project.containers.contains { !$0.ports.isEmpty }
            let moved = activity.moved(project.id, project.containers.reduce(0) { $0 + $1.traffic })
            activity.note(project.id, active: published ? project.containers.contains { connections($0) > 0 } : moved, at: uptime)
        }
        activity.forget(except: known)
    }

    /// Depuis quand une session attend, ou nil si elle travaille.
    func waiting(_ item: Item) -> Double? {
        guard case .session(let session) = item.kind else { return nil }
        if session.hasStatus { return session.idleSince.map { max(now.timeIntervalSince($0), 0) } }
        let quiet = idle(item)
        return quiet >= 60 ? quiet : nil
    }

    /// Une session qui a lancé un serveur n'est pas inactive, même en attente.
    func isInactive(_ item: Item) -> Bool { (waiting(item) ?? 0) >= Thresholds.sessionIdle && hosted(by: item).isEmpty && !ignored.contains(item.id) }

    // MARK: Lignes

    func button(_ item: Item) -> (title: String, action: Action, confirmation: Confirmation?)? {
        guard !ignored.contains(item.id) else { return nil }
        switch item.kind {
        case .app(let app):
            guard app.isOpen, protection(item) == nil, let root = item.roots.first, root.start > 0 else { return nil }
            return (tr("Quitter"), .quitApp(AppReference(key: root, bundleID: app.bundleID, name: item.name)), quitConfirmation(item, app))
        case .server(let port, _):
            let title = tr("Serveur \(item.name)")
            let message = item.connections > 0 ? tr("Des connexions sont actives sur le port \(String(port)).") : tr("Le port \(String(port)) sera libéré.")
            return (tr("Arrêter"), .stopProcesses(name: title, item.roots), item.connections > 0 || alwaysConfirm ? Confirmation(title: tr("Arrêter le serveur \(item.name) ?"), message: message, button: tr("Arrêter")) : nil)
        case .simulator(let simulator):
            return (tr("Éteindre"), .shutDownSimulators([simulator.id]), simulatorConfirmation([item]))
        case .detached:
            let many = item.roots.count > 1
            let message = many ? tr("Le programme qui a lancé ces \(String(item.roots.count)) instances est terminé. Un travail encore en cours sera interrompu.") : tr("Le programme qui l’a lancé est terminé. Un travail encore en cours sera interrompu.")
            return (tr("Arrêter"), .stopProcesses(name: item.displayName, item.roots), Confirmation(title: tr("Arrêter « \(item.displayName) » ?"), message: message, button: tr("Arrêter")))
        case .process:
            guard !item.roots.isEmpty else { return nil }
            return (tr("Arrêter"), .stopProcesses(name: item.displayName, item.roots), Confirmation(title: tr("Arrêter « \(item.displayName) » ?"), message: tr("Ce processus n’appartient à aucune app reconnue. Son travail en cours sera interrompu."), button: tr("Arrêter")))
        case .session, .system, .build: return nil
        }
    }

    func quitConfirmation(_ item: Item, _ app: RunningApp) -> Confirmation? {
        var parts: [String] = []
        if item.id == Self.dockerApp {
            let all = docker.containers, used = all.filter { connections($0) > 0 }
            if docker == .unavailable { parts.append(tr("Docker ne répond pas : ses conteneurs seront arrêtés.")) }
            if !all.isEmpty {
                let detail = used.isEmpty ? "" : all.count == 1 ? tr(" : \(used[0].name), en cours d’utilisation") : tr(", dont \(used[0].name), en cours d’utilisation")
                parts.append(Format.count(all.count, "conteneur sera arrêté", "conteneurs seront arrêtés") + detail + ".")
            }
        }
        let inside = nested(in: item)
        let sessions = inside.filter { if case .session = $0.kind { true } else { false } }, servers = inside.filter { if case .server = $0.kind { true } else { false } }
        if !sessions.isEmpty {
            let working = sessions.count { waiting($0) == nil }
            let count = Format.count(sessions.count, "session Claude Code sera arrêtée", "sessions Claude Code seront arrêtées")
            parts.append(count + (working > 0 ? tr(", dont \(Format.count(working, "active", "actives"))") : "") + ".")
        }
        if !servers.isEmpty { parts.append(tr("\(Format.count(servers.count, "serveur sera arrêté", "serveurs seront arrêtés")) : \(servers.map(serverName).joined(separator: ", ")).")) }
        if app.bundleID == "com.apple.dt.Xcode", let build = items.first(where: { $0.kind == .build }), build.cpu >= Thresholds.quiet { parts.append(tr("Une compilation est en cours.")) }
        if parts.isEmpty, !isIdle(item) || alwaysConfirm { parts.append(app.regular ? tr("\(item.name) demandera d’enregistrer les documents modifiés.") : tr("\(item.name) tourne en arrière-plan.")) }
        return parts.isEmpty ? nil : Confirmation(title: tr("Quitter \(item.name) ?"), message: parts.joined(separator: " "), button: tr("Quitter"), icon: .app(app.path))
    }

    private func serverName(_ item: Item) -> String { if case .server(let port, _) = item.kind { "\(item.name) (port \(String(port)))" } else { item.name } }

    func nested(in item: Item) -> [Item] {
        var result: [Item] = [], queue = hosted(by: item), seen: Set<String> = [item.id]
        while let next = queue.popLast() {
            guard seen.insert(next.id).inserted else { continue }
            result.append(next)
            queue += hosted(by: next)
        }
        return result
    }

    public func simulatorConfirmation(_ chosen: [Item]) -> Confirmation {
        let title = chosen.count == 1 ? tr("Éteindre « \(chosen[0].name) » ?") : tr("Éteindre \(Format.count(chosen.count, "simulateur", "simulateurs")) ?")
        let projects = Set(sessions.compactMap { Classifier.project($0.directory) })
        let linked = projects.filter { project in chosen.contains { $0.name.localizedCaseInsensitiveContains(project) } }.sorted()
        let one = chosen.count == 1
        let message = if let project = linked.first {
            one ? tr("Une session Claude Code est ouverte sur \(project) et peut utiliser ce simulateur.") : tr("Une session Claude Code est ouverte sur \(project) et peut utiliser ces simulateurs.")
        } else if sessions.contains(where: { waiting($0) == nil }) {
            one ? tr("Une session Claude Code est active et peut utiliser ce simulateur.") : tr("Une session Claude Code est active et peut utiliser ces simulateurs.")
        } else { one ? tr("Les apps ouvertes dans ce simulateur seront fermées.") : tr("Les apps ouvertes dans ces simulateurs seront fermées.") }
        return Confirmation(title: title, message: message, button: tr("Éteindre"))
    }

    public func sessionConfirmation(_ count: Int) -> Confirmation {
        let work = count > 1 ? tr("Le travail en cours dans ces sessions sera interrompu.") : tr("Le travail en cours dans cette session sera interrompu.")
        return Confirmation(title: tr("Arrêter \(Format.count(count, "session", "sessions")) ?"), message: work + (count < sessions.count ? tr(" Les autres sessions continuent.") : ""), button: tr("Arrêter"))
    }

    func icon(_ item: Item) -> Icon {
        switch item.kind {
        case .app(let app): .app(app.path)
        case .simulator: .symbol("iphone.gen3", .blue)
        case .server: .symbol("terminal.fill", .dark)
        case .session: .symbol("terminal.fill", .orange)
        case .system(let task): .symbol(task.symbol.name, task.symbol.tint)
        case .build: .symbol("hammer.fill", .blue)
        case .process, .detached: .symbol("terminal.fill", .gray)
        }
    }

    func subtitle(_ item: Item) -> String {
        switch item.kind {
        case .app:
            if item.id == Self.dockerApp {
                if docker == .unavailable { return tr("État indisponible") }
                if !docker.containers.isEmpty { return Format.count(docker.containers.count, "conteneur", "conteneurs") }
            }
            if let reason = protection(item) { return reason }
            if case .app(let app) = item.kind, !app.isOpen { return tr("Services en arrière-plan") }
            let quiet = idle(item)
            return quiet >= Thresholds.appIdle ? tr("Inactif depuis \(Format.duration(quiet))") : tr("En arrière-plan")
        case .server(let port, let runtime): return "\(runtime), port \(String(port))"
        case .simulator(let simulator): return tr("Simulateur \(simulator.platform)")
        case .session: return tr("Session Claude Code")
        case .system(let task): return task.explanation
        case .build: return tr("Xcode et outils de développement")
        case .detached: return (item.roots.count > 1 ? tr("\(String(item.roots.count)) instances") : tr("Sans fenêtre")) + tr(" · sans programme d’origine")
        case .process: return tr("Processus sans app")
        }
    }

    func row(_ item: Item, value: String) -> Row {
        let button = button(item)
        var title = item.displayName
        if case .server = item.kind { title = tr("Serveur \(item.name)") }
        return Row(id: item.id, icon: icon(item), title: title, subtitle: subtitle(item), value: value, button: button?.title, action: button?.action, confirmation: button?.confirmation, ignorable: button != nil)
    }

    /// Une ligne par responsable : les sessions Claude Code et les simulateurs sont regroupés.
    private struct Group { var row: Row; var cpu: Double; var memory: UInt64; var phrase: String; var system: Bool }

    private func groups(byMemory: Bool) -> [Group] {
        func value(_ cpu: Double, _ memory: UInt64) -> String { byMemory ? Format.memory(memory) : Format.percent(cpu) }
        var result: [Group] = []
        let sessions = sessions, simulators = simulators
        if !sessions.isEmpty {
            let cpu = sessions.reduce(0) { $0 + $1.cpu }, memory = sessions.reduce(0) { $0 + $1.memory }
            let claude = items.first { $0.id == Self.claudeApp }
            result.append(Group(row: Row(id: "sessions", icon: claude.map(icon) ?? .symbol("terminal.fill", .orange), title: "Claude Code", subtitle: Format.count(sessions.count, "session", "sessions"), value: value(cpu, memory), button: tr("Sessions"), action: .chooseSessions), cpu: cpu, memory: memory, phrase: "Claude Code", system: false))
        }
        if !simulators.isEmpty {
            let cpu = simulators.reduce(0) { $0 + $1.cpu }, memory = simulators.reduce(0) { $0 + $1.memory }
            result.append(Group(row: simulatorRow(simulators, value: value(cpu, memory)), cpu: cpu, memory: memory, phrase: simulators.count > 1 ? tr("les simulateurs") : tr("le simulateur"), system: false))
        }
        for item in items {
            switch item.kind {
            case .session, .simulator: continue
            case .system(let task): result.append(Group(row: row(item, value: value(item.cpu, item.memory)), cpu: item.cpu, memory: item.memory, phrase: task.phrase, system: true))
            case .build: result.append(Group(row: row(item, value: value(item.cpu, item.memory)), cpu: item.cpu, memory: item.memory, phrase: tr("une compilation"), system: false))
            case .server: result.append(Group(row: row(item, value: value(item.cpu, item.memory)), cpu: item.cpu, memory: item.memory, phrase: tr("le serveur \(item.name)"), system: false))
            case .app, .process, .detached: result.append(Group(row: row(item, value: value(item.cpu, item.memory)), cpu: item.cpu, memory: item.memory, phrase: item.displayName, system: false))
            }
        }
        return result
    }

    func simulatorRow(_ list: [Item], value: String) -> Row {
        let platforms = Set(list.compactMap { if case .simulator(let simulator) = $0.kind { simulator.platform } else { nil } })
        // La plateforme entre dans le nom au pluriel et au singulier : « 2 simulateurs iOS », « 2 iOS simulators ».
        let title = platforms.count == 1 ? Format.count(list.count, "simulateur \(platforms.first!)", "simulateurs \(platforms.first!)")
            : Format.count(list.count, "simulateur", "simulateurs")
        let names = list.map(\.name).joined(separator: ", ")
        if list.count == 1, let button = button(list[0]) {
            return Row(id: list[0].id, icon: icon(list[0]), title: title, subtitle: names, value: value, button: button.title, action: button.action, confirmation: button.confirmation, ignorable: true)
        }
        return Row(id: "simulators", icon: .symbol("iphone.gen3", .blue), title: title, subtitle: names, value: value, button: list.count > 1 ? tr("Éteindre") : nil, action: list.count > 1 ? .chooseSimulators : nil)
    }

    private static func join(_ phrases: [String]) -> String { phrases.count < 2 ? phrases.joined() : phrases.dropLast().joined(separator: ", ") + " " + tr("et") + " " + phrases.last! }

    // MARK: Rapport

    /// Avant la première mesure : ne rien affirmer. Sur un Mac saturé, elle peut prendre quelques secondes.
    static var starting: Report {
        Report(title: tr("Analyse en cours"), detail: tr("Première mesure du Mac"), level: .normal,
               gauges: Resource.allCases.map { Gauge(resource: $0, value: "–", state: tr("Mesure"), level: .normal, fill: $0 == .memory ? .steps(0) : .continuous(0)) })
    }

    public var isReady: Bool { !items.isEmpty }

    /// Les jauges sont connues bien avant la liste des processus : on les montre sans attendre.
    private var startingReport: Report {
        var report = Self.starting
        if levels.isMeasured { report.gauges = gauges() }
        return report
    }

    public func report(selection chosen: Resource? = nil) -> Report {
        guard isReady else { return startingReport }
        let selection = chosen ?? cause, level = level, cause = cause
        var idleRows = idleRows()
        var usage: ReportSection?
        var detail = tr("Aucune action nécessaire")

        switch selection {
        case .cpu: usage = cpuSection()
        case .memory:
            usage = memorySection(excluding: Set(idleRows.map(\.id)))
            if levels.memoryLevel > .normal { recommendMemory(&idleRows, &usage) }
        case .storage: usage = storageSection()
        case nil: break
        }

        switch cause {
        case .cpu:
            // La phrase suit la vraie cause, même si une autre jauge est affichée.
            let section = cpuSection(), main = groups(byMemory: false).filter { $0.cpu >= Thresholds.usefulCPU }.sorted { $0.cpu > $1.cpu }.prefix(2)
            detail = main.isEmpty ? tr("Beaucoup de petites tâches") : tr("Principalement") + " " + Self.join(main.map(\.phrase))
            if !section.rows.contains(where: \.recommended) { detail = main.isEmpty ? tr("Aucun élément à arrêter") : detail + tr(" · aucun élément à arrêter") }
        case .memory:
            let bytes = idleMemory()
            var rows = self.idleRows()
            var section: ReportSection? = memorySection(excluding: Set(rows.map(\.id)))
            recommendMemory(&rows, &section)
            if bytes > 0 { detail = tr("\(Format.memory(bytes)) occupés par des éléments sans activité") }
            else if let first = section?.rows.first { detail = tr("Principalement \(first.title)") }
            if !(rows + (section?.rows ?? [])).contains(where: \.recommended) { detail = tr("Aucun élément à arrêter") }
        case .storage: detail = tr("\(Format.disk(levels.last.free)) disponibles sur \(Format.disk(levels.last.total))")
        case nil: break
        }

        let idleSection = selection == nil || idleRows.isEmpty ? nil : ReportSection(kind: .idle, title: tr("Sans activité"), unit: tr("Mémoire"), rows: idleRows)
        // Un élément déjà montré plus haut n'est pas répété.
        let shown = Set((usage?.rows ?? []).map(\.id))
        let running = runningRows().filter { !shown.contains($0.id) }
        var sections = selection == .memory ? [idleSection, usage] : [usage, idleSection]
        if !running.isEmpty { sections.append(ReportSection(kind: .running, title: tr("En cours"), unit: tr("Mémoire"), rows: running)) }

        return Report(title: title, detail: detail, level: level, cause: level == .critical ? cause : nil, gauges: gauges(), selection: selection, restart: restartNotice(),
                      sections: sections.compactMap { $0 }.filter { !$0.rows.isEmpty }, sessions: sessionChoices(byMemory: selection != .cpu), simulators: simulatorChoices(byMemory: selection != .cpu))
    }

    /// Ce dont l'icône a besoin quand le menu est fermé, sans construire les listes.
    public func summary() -> Report { !isReady ? startingReport : Report(title: title, detail: "", level: level, cause: level == .critical ? cause : nil, gauges: gauges()) }

    #if DEBUG
    /// Essais : la ligne d'un élément précis, même s'il est trop petit pour figurer dans le menu.
    public func row(forTesting id: String) -> Row? { items.first { $0.id == id }.map { row($0, value: Format.memory($0.memory)) } }
    #endif

    var title: String {
        switch cause {
        case .cpu:
            if levels.last.throttled { return tr("Processeur ralenti par la chaleur") }
            if levels.gpuLeads { return level == .critical ? tr("Processeur graphique très sollicité") : tr("Processeur graphique sollicité") }
            return level == .critical ? tr("Processeur très sollicité") : tr("Processeur sollicité")
        case .memory: return level == .critical ? tr("Mémoire sous pression") : tr("Mémoire sollicitée")
        case .storage: return level == .critical ? tr("Stockage presque plein") : tr("Espace de stockage limité")
        case nil: return tr("Fonctionnement normal")
        }
    }

    func cpuSection() -> ReportSection {
        var top = groups(byMemory: false).filter { $0.cpu >= Thresholds.quiet }.sorted { $0.cpu > $1.cpu }.prefix(3).map { $0 }
        if levels.cpuLevel > .normal {
            for index in top.indices.filter({ top[$0].row.action != nil && top[$0].cpu >= Thresholds.usefulCPU }).prefix(2) { top[index].row.recommended = true }
        }
        var rows = top.map(\.row)
        let rest = levels.cpu.value - top.reduce(0) { $0 + $1.cpu }
        if rest >= Thresholds.quiet { rows.append(Row(id: "others", icon: .symbol("ellipsis", .gray), title: tr("Autres processus"), subtitle: tr("macOS et tâches brèves"), value: Format.percent(rest))) }
        return ReportSection(kind: .usage, title: tr("Utilisation du processeur"), rows: rows)
    }

    func memorySection(excluding shown: Set<String>) -> ReportSection {
        let all = groups(byMemory: true).filter { !$0.system && $0.memory >= Thresholds.usefulMemory && !shown.contains($0.row.id) }.sorted { $0.memory > $1.memory }
        var top = Array(all.prefix(3))
        // Des sessions inactives peuvent libérer de la mémoire : elles restent visibles même hors du trio de tête.
        if let claude = all.dropFirst(3).first(where: { $0.row.id == "sessions" }), sessions.contains(where: isInactive) { top[2] = claude }
        return ReportSection(kind: .usage, title: tr("Utilisation de la mémoire"), rows: top.map(\.row))
    }

    /// D'abord ce qui ne sert pas, puis les sessions inactives, puis le plus gros élément que l'on peut arrêter.
    func recommendMemory(_ idle: inout [Row], _ usage: inout ReportSection?) {
        let candidates = idle.indices.filter { idle[$0].action != nil }.prefix(2)
        if !candidates.isEmpty { for index in candidates { idle[index].recommended = true }; return }
        guard var section = usage else { return }
        let inactive = sessions.contains(where: isInactive)
        if let index = section.rows.firstIndex(where: { $0.id == "sessions" && inactive }) ?? section.rows.firstIndex(where: { $0.action != nil && $0.id != "sessions" }) ?? section.rows.firstIndex(where: { $0.action != nil }) {
            section.rows[index].recommended = true
            usage = section
        }
    }

    func storageSection() -> ReportSection {
        var rows: [Row] = []
        let candidates: [(String, Icon, String, String, StorageReport.Size?, String)] = [
            ("disk:simulators", .symbol("iphone.gen3", .blue), tr("Simulateurs iOS"), Format.count(storage.simulatorCount, "appareil", "appareils"), storage.simulators, StorageReport.simulatorFolder),
            ("disk:temporary", .symbol("folder.fill", .gray), tr("Fichiers temporaires"), tr("Libérés au redémarrage"), storage.temporary, StorageReport.temporaryFolder),
            ("disk:xcode", .app("/Applications/Xcode.app"), tr("Données Xcode"), "DerivedData", storage.derivedData, StorageReport.derivedDataFolder),
        ]
        for (id, icon, title, subtitle, size, folder) in candidates.sorted(by: { ($0.4?.bytes ?? 0) > ($1.4?.bytes ?? 0) }) where size.map({ $0.bytes >= 100_000_000 }) ?? true {
            rows.append(Row(id: id, icon: icon, title: title, subtitle: size == nil ? tr("Calcul en cours") : subtitle, value: size.map { Format.disk($0.bytes) } ?? "", button: tr("Afficher"), action: .reveal(folder)))
        }
        if levels.storage == .critical, restartNotice()?.urgent != true, !rows.isEmpty, storage.simulators != nil || storage.temporary != nil { rows[0].recommended = true }
        return ReportSection(kind: .usage, title: tr("Occupation du disque"), rows: rows)
    }

    func projectRow(_ project: Project) -> Row {
        let quiet = activity.idle(project.id, at: uptime)
        let confirmation = alwaysConfirm ? Confirmation(title: tr("Arrêter \(project.name) ?"), message: Format.count(project.containers.count, "conteneur sera arrêté", "conteneurs seront arrêtés") + ".", button: tr("Arrêter")) : nil
        return Row(id: project.id, icon: items.first { $0.id == Self.dockerApp }.map(icon) ?? .symbol("shippingbox.fill", .blue), title: project.name, subtitle: tr("Sans connexion depuis \(Format.duration(quiet))"),
                   value: Format.memory(project.containers.reduce(0) { $0 + $1.memory }), button: tr("Arrêter"), action: .stopContainers(project: project.name, ids: project.containers.map(\.id)), confirmation: confirmation, ignorable: true)
    }

    var idleProjects: [Project] { projects.filter { !ignored.contains($0.id) && activity.idle($0.id, at: uptime) >= Thresholds.serviceIdle } }

    func idleMemory() -> UInt64 {
        items.filter(isIdle).reduce(0) { $0 + $1.memory } + idleProjects.flatMap(\.containers).reduce(0) { $0 + $1.memory }
    }

    func idleRows() -> [Row] {
        var list: [(Row, UInt64)] = idleProjects.map { (projectRow($0), $0.containers.reduce(0) { $0 + $1.memory }) }
        for item in items where isIdle(item) {
            var row = row(item, value: Format.memory(item.memory))
            let quiet = Format.duration(idle(item))
            switch item.kind {
            case .simulator(let simulator): row.subtitle = tr("Simulateur \(simulator.platform) · inactif depuis \(quiet)")
            case .server(let port, _): row.subtitle = tr("Port \(String(port)) · sans connexion depuis \(quiet)")
            default: break
            }
            list.append((row, item.memory))
        }
        return list.sorted { $0.1 > $1.1 }.prefix(4).map(\.0)
    }

    func runningRows() -> [Row] {
        var rows: [Row] = []
        let lit = simulators.filter { !isIdle($0) }
        if !lit.isEmpty { rows.append(simulatorRow(lit, value: Format.memory(lit.reduce(0) { $0 + $1.memory }))) }
        rows += servers.filter { !isIdle($0) }.sorted { $0.name < $1.name }.map { row($0, value: Format.memory($0.memory)) }
        if docker == .unavailable { rows.append(Row(id: "docker", icon: items.first { $0.id == Self.dockerApp }.map(icon) ?? .symbol("shippingbox.fill", .blue), title: "Docker", subtitle: tr("État indisponible"))) }
        for item in items {
            switch item.kind {
            case .system(.spotlight) where item.cpu >= 3 * Thresholds.quiet || (occupation.spotlightTask && item.cpu >= Thresholds.quiet):
                rows.append(row(item, value: ""))
            case .system(let task) where task.noteworthy && item.cpu >= Thresholds.usefulCPU: rows.append(row(item, value: ""))
            case .build where item.cpu >= Thresholds.quiet: rows.append(row(item, value: Format.memory(item.memory)))
            default: break
            }
        }
        return rows
    }

    func restartNotice() -> RestartNotice? {
        let bytes = storage.temporary?.bytes ?? 0, gain = bytes >= Thresholds.restartGain ? tr("jusqu’à \(Format.disk(bytes)) à libérer") : nil
        if levels.storage == .critical, let gain {
            return RestartNotice(urgent: true, detail: [gain.prefix(1).uppercased() + gain.dropFirst(), pendingUpdate].compactMap { $0 }.joined(separator: " · "))
        }
        guard gain != nil || pendingUpdate != nil else { return nil }
        return RestartNotice(urgent: false, detail: gain == nil ? tr("\(pendingUpdate!) en attente") : [pendingUpdate, pendingUpdate == nil ? tr("Jusqu’à \(Format.disk(bytes)) à libérer") : gain].compactMap { $0 }.joined(separator: " · "))
    }

    public func restartConfirmation() -> Confirmation {
        let archives = storage.unsavedArchives.count, working = sessions.count { waiting($0) == nil }
        var parts = [archives > 0 ? tr("\(Format.count(archives, "archive Xcode", "archives Xcode")) et tous les fichiers temporaires seront supprimés.") : tr("Tous les fichiers temporaires seront supprimés.")]
        if working > 0 { parts.append(Format.count(working, "session Claude Code active sera interrompue", "sessions Claude Code actives seront interrompues") + ".") }
        parts.append(tr("Les apps ouvertes seront fermées."))
        return Confirmation(title: tr("Redémarrer le Mac ?"), message: parts.joined(separator: " "), button: tr("Redémarrer"), destructive: archives > 0)
    }

    // MARK: Choix

    func sessionChoices(byMemory: Bool) -> [Choice] {
        let list = sessions.map { item -> Choice in
            let project = Classifier.project(item.directory)
            let servers = hosted(by: item).filter { if case .server = $0.kind { true } else { false } }
            var state = tr("Active")
            if let wait = waiting(item) {
                let duration = Format.duration(wait)
                state = wait >= Thresholds.sessionIdle ? tr("Inactive depuis \(duration)") : tr("En attente depuis \(duration)")
            }
            if case .server(let port, _) = servers.first?.kind { state += tr(" · serveur, port \(String(port))") }
            return Choice(id: item.id, title: item.name, subtitle: project == nil || project == item.name ? state : "\(project!) · \(state)", value: byMemory ? Format.memory(item.memory) : Format.percent(item.cpu),
                          gain: byMemory ? Double(item.memory) : item.cpu, inactive: isInactive(item), target: item.roots.first)
        }
        return list.sorted { a, b in byMemory && a.inactive != b.inactive ? a.inactive : a.gain != b.gain ? a.gain > b.gain : a.id < b.id }
    }

    func simulatorChoices(byMemory: Bool) -> [Choice] {
        simulators.map { item in
            Choice(id: item.id, title: item.name, subtitle: subtitle(item), value: byMemory ? Format.memory(item.memory) : Format.percent(item.cpu), gain: byMemory ? Double(item.memory) : item.cpu, inactive: isIdle(item))
        }.sorted { $0.gain > $1.gain }
    }
}
