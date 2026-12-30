import Foundation

public struct JournalRow: Sendable, Identifiable, Equatable {
    public struct Part: Sendable, Equatable, Identifiable { public var name: String; public var value: String; public var id: String { name }; public init(name: String, value: String) { self.name = name; self.value = value } }
    public var row: Row
    /// Processus qui composent l'élément, du plus gros au plus petit.
    public var parts: [Part]
    public var id: String { row.id }
    public init(row: Row, parts: [Part] = []) { self.row = row; self.parts = parts }
}

public struct JournalSection: Sendable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var rows: [JournalRow]
    public init(id: String, title: String, rows: [JournalRow]) { self.id = id; self.title = title; self.rows = rows }
}

public struct JournalReport: Sendable, Equatable {
    public var measured: Double
    public var sections: [JournalSection]
    public init(measured: Double, sections: [JournalSection]) { self.measured = measured; self.sections = sections }
}

extension Diagnosis {
    /// Constats du moment, notés dans le journal. `hosts` : éléments qui en font tourner d'autres.
    func evidence(_ item: Item, hosts: Set<String>) -> Evidence {
        var result = Evidence()
        switch item.kind {
        case .app(let app):
            result.front = app.bundleID == frontmost
            result.open = app.isOpen
            result.sound = !occupation.audio.isEmpty && item.pids.contains { occupation.audio.contains($0.pid) }
            result.awake = !occupation.awake.isEmpty && item.pids.contains { occupation.awake.contains($0.pid) }
            result.work = hosts.contains(item.id) || (item.id == Self.dockerApp && dockerConnections.values.contains { $0 > 0 })
        case .server: result.work = item.connections > 0
        case .session: result.work = waiting(item) == nil
        case .simulator: result.work = item.cpu >= 2 * Thresholds.quiet
        default: break
        }
        return result
    }

    /// Classe ce qui a consommé sur la période : d'abord ce qui tourne sans avoir servi.
    public func journal(_ digest: JournalDigest, byMemory: Bool) -> JournalReport {
        let live = Dictionary(items.map { (Journal.key($0), $0) }, uniquingKeysWith: { a, _ in a }), span = max(digest.measured, 1)
        func amount(_ cpu: Double, _ memory: Double) -> Double { byMemory ? memory / span : cpu }
        func text(_ value: Double) -> String { byMemory ? Format.memory(UInt64(max(value, 0))) : Format.time(value) }
        let minimum = byMemory ? 50.0 * 1_048_576 : Journal.usefulCPU
        let kept = digest.entries.filter { key, entry in amount(entry.cpu, entry.memory) >= minimum || (entry.kind == .detached && live[key] != nil) }
        let all = kept.sorted { a, b in
            let first = amount(a.value.cpu, a.value.memory), second = amount(b.value.cpu, b.value.memory)
            return first != second ? first > second : a.key < b.key
        }
        var shown = 0.0
        func parts(_ entry: JournalEntry) -> [JournalRow.Part] {
            var list: [(name: String, value: Double)] = entry.parts.map { (name: $0.key, value: amount($0.value.cpu, $0.value.memory)) }
            list.removeAll { $0.value < minimum / 5 }
            list.sort { $0.value != $1.value ? $0.value > $1.value : $0.name < $1.name }
            // Un seul processus du même nom n'apprend rien.
            if list.count == 1, list[0].name == entry.name || entry.kind == .process { return [] }
            return list.prefix(5).map { JournalRow.Part(name: $0.name, value: text($0.value)) }
        }
        func line(_ key: String, _ entry: JournalEntry) -> JournalRow {
            let total = amount(entry.cpu, entry.memory), current = live[key]
            shown += total
            var row = Row(id: key, icon: Self.icon(entry), title: Self.title(entry), subtitle: Self.finding(entry), value: text(total), path: entry.path)
            if let current {
                let button = button(current)
                row.button = button?.title; row.action = button?.action; row.confirmation = button?.confirmation
            } else { row.subtitle += tr(" · arrêté") }
            return JournalRow(row: row, parts: parts(entry))
        }
        func rows(_ limit: Int, _ matches: (JournalEntry) -> Bool) -> [JournalRow] {
            all.filter { matches($0.value) }.prefix(limit).map { line($0.key, $0.value) }
        }
        let background = rows(12) { $0.isBackground }
        let used = rows(8) { !$0.isBackground && $0.kind != .system }
        var system = rows(8) { $0.kind == .system }
        let rest = digest.busy - shown
        if !byMemory, rest >= 1 { system.append(JournalRow(row: Row(id: "others", icon: .symbol("ellipsis", .gray), title: tr("Non attribué"), subtitle: tr("Noyau, petits processus et tâches brèves"), value: text(rest)))) }
        return JournalReport(measured: digest.measured, sections: [
            JournalSection(id: "background", title: tr("En arrière-plan"), rows: background),
            JournalSection(id: "used", title: tr("Utilisés"), rows: used),
            JournalSection(id: "system", title: "macOS", rows: system),
        ].filter { !$0.rows.isEmpty })
    }

    /// Une action lancée depuis le journal se fonde sur la dernière mesure, pas sur la ligne affichée.
    public func refreshed(_ shown: Row) -> Row {
        var row = shown
        let button = items.first { Journal.key($0) == shown.id }.flatMap(button)
        row.button = button?.title; row.action = button?.action; row.confirmation = button?.confirmation
        return row
    }

    static func task(_ entry: JournalEntry) -> SystemTask { entry.detail == "" ? .simulators : SystemTask(process: entry.detail ?? entry.name) }

    /// Nom affiché d'une entrée, traduit. Le journal garde le nom réel.
    static func displayName(_ entry: JournalEntry) -> String {
        switch entry.kind {
        case .detached: tr("\(entry.name) (invisible)")
        case .build: tr("Compilation")
        case .system: task(entry).title
        default: entry.name
        }
    }

    static func icon(_ entry: JournalEntry) -> Icon {
        switch entry.kind {
        case .app: return .app(entry.path ?? "")
        case .detached: return entry.path.flatMap { $0.hasSuffix(".app") ? .app($0) : nil } ?? .symbol("terminal.fill", .gray)
        case .process: return .symbol("terminal.fill", .gray)
        case .service: return .symbol("gearshape.2.fill", .orange)
        case .server: return .symbol("terminal.fill", .dark)
        case .session: return .symbol("terminal.fill", .orange)
        case .simulator: return .symbol("iphone.gen3", .blue)
        case .build: return .symbol("hammer.fill", .blue)
        case .system: let symbol = task(entry).symbol; return .symbol(symbol.name, symbol.tint)
        }
    }

    static func title(_ entry: JournalEntry) -> String {
        switch entry.kind {
        case .server: tr("Serveur \(entry.name)")
        case .simulator: tr("Simulateur \(entry.name)")
        case .session: entry.name == "Claude Code" ? entry.name : "Claude Code · " + entry.name
        default: displayName(entry)
        }
    }

    /// Un fait mesuré, jamais un jugement.
    static func finding(_ entry: JournalEntry) -> String {
        switch entry.kind {
        case .app:
            if entry.front > 0 { return tr("Au premier plan \(Format.time(entry.front))") }
            if entry.sound > 0 { return tr("Son ou micro utilisé \(Format.time(entry.sound))") }
            if entry.work > 0 { return tr("Sert à d’autres éléments") }
            if entry.open == 0 { return tr("App fermée, services actifs") }
            if entry.awake > 0 { return tr("Jamais au premier plan · empêche la veille") }
            return entry.regular ? tr("Jamais au premier plan") : tr("Utilitaire, jamais au premier plan")
        case .detached: return (entry.instances > 1 ? tr("\(String(entry.instances)) instances") : tr("Sans fenêtre")) + tr(" · sans programme d’origine")
        case .process: return entry.detail.map { tr("Sans app · dossier \($0)") } ?? tr("Processus sans app")
        case .service: return tr("Service installé par une app")
        case .server: return entry.work > 0 ? tr("Connexions actives \(Format.time(entry.work))") : tr("Aucune connexion · \(entry.detail ?? "")")
        case .session:
            let state = entry.work > 0 ? tr("Au travail \(Format.time(entry.work))") : tr("En attente")
            // Une session peut lancer un gros programme : on le nomme.
            guard let main = entry.parts.max(by: { $0.value.cpu < $1.value.cpu }), main.key != "claude", main.value.cpu > entry.cpu / 3 else { return state }
            return state + tr(" · surtout \(main.key)")
        case .simulator: return entry.work > 0 ? tr("Actif \(Format.time(entry.work))") : tr("Sans activité")
        case .build: return tr("Xcode et outils de développement")
        case .system: return task(entry).explanation
        }
    }
}
