import Foundation

public enum Tint: Sendable { case blue, indigo, orange, green, gray, dark }

public enum Icon: Sendable, Equatable {
    /// Vraie icône de l'app située à ce chemin.
    case app(String)
    case symbol(String, Tint)
}

public struct AppReference: Sendable, Hashable {
    public var key: ProcessKey
    public var bundleID: String
    public var name: String
    public init(key: ProcessKey, bundleID: String, name: String) { self.key = key; self.bundleID = bundleID; self.name = name }
}

public enum Action: Sendable, Hashable {
    case quitApp(AppReference)
    case forceQuit(AppReference)
    case stopContainers(project: String, ids: [String])
    /// Serveur ou processus isolé : demande d'arrêt simple (SIGTERM).
    case stopProcesses(name: String, [ProcessKey])
    case stopSessions([ProcessKey])
    case shutDownSimulators([String])
    case reveal(String)
    case restart
    case chooseSessions
    case chooseSimulators
}

public struct Confirmation: Sendable, Equatable {
    public var title: String
    public var message: String
    public var button: String
    /// Rouge : l'action fait perdre des fichiers que l'on n'a pas choisi de supprimer.
    public var destructive = false
    public var icon: Icon?
    public init(title: String, message: String, button: String, destructive: Bool = false, icon: Icon? = nil) {
        self.title = title; self.message = message; self.button = button; self.destructive = destructive; self.icon = icon
    }
}

public struct Row: Sendable, Identifiable, Equatable {
    public var id: String
    public var icon: Icon
    public var title: String
    public var subtitle: String
    public var value: String
    public var button: String?
    public var action: Action?
    public var confirmation: Confirmation?
    /// Action qui soulage la ressource en cause : bouton bleu.
    public var recommended = false
    public var ignorable = false
    /// Emplacement à montrer dans le Finder.
    public var path: String?

    public init(id: String, icon: Icon, title: String, subtitle: String, value: String = "", button: String? = nil, action: Action? = nil, confirmation: Confirmation? = nil, recommended: Bool = false, ignorable: Bool = false, path: String? = nil) {
        self.path = path
        self.id = id; self.icon = icon; self.title = title; self.subtitle = subtitle; self.value = value
        self.button = button; self.action = action; self.confirmation = confirmation
        self.recommended = recommended; self.ignorable = ignorable
    }

    /// Points de suspension : un choix ou une confirmation suit.
    public var buttonTitle: String? {
        guard let button else { return nil }
        return confirmation != nil || action == .chooseSessions || action == .chooseSimulators ? button + "…" : button
    }
}

public struct ReportSection: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable { case usage, idle, running }
    public var kind: Kind
    public var title: String
    public var unit: String
    public var rows: [Row]
    public var id: String { kind.rawValue }
    public init(kind: Kind, title: String, unit: String = "", rows: [Row]) { self.kind = kind; self.title = title; self.unit = unit; self.rows = rows }
}

public struct Gauge: Sendable, Identifiable, Equatable {
    public enum Fill: Sendable, Equatable { case continuous(Double), steps(Int) }
    public var resource: Resource
    public var value: String
    public var state: String
    public var level: Level
    public var fill: Fill
    public var id: String { resource.rawValue }
    public init(resource: Resource, value: String, state: String, level: Level, fill: Fill) { self.resource = resource; self.value = value; self.state = state; self.level = level; self.fill = fill }
    public var title: String { switch resource { case .cpu: tr("Processeur"); case .memory: tr("Mémoire"); case .storage: tr("Stockage") } }
}

public struct RestartNotice: Sendable, Equatable {
    /// Stockage critique et place à récupérer : s'affiche juste sous les jauges.
    public var urgent: Bool
    public var detail: String
    public init(urgent: Bool, detail: String) { self.urgent = urgent; self.detail = detail }
}

public struct Choice: Sendable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var value: String
    /// Mémoire en octets ou part de la puce, selon la jauge d'origine.
    public var gain: Double
    public var inactive: Bool
    public var target: ProcessKey?
    public init(id: String, title: String, subtitle: String, value: String, gain: Double, inactive: Bool, target: ProcessKey? = nil) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.value = value; self.gain = gain; self.inactive = inactive; self.target = target
    }
}

public struct Report: Sendable, Equatable {
    public var title: String
    public var detail: String
    public var level: Level
    public var cause: Resource?
    public var gauges: [Gauge]
    public var selection: Resource?
    public var restart: RestartNotice?
    public var sections: [ReportSection]
    public var sessions: [Choice]
    public var simulators: [Choice]
    public init(title: String, detail: String, level: Level, cause: Resource? = nil, gauges: [Gauge], selection: Resource? = nil, restart: RestartNotice? = nil, sections: [ReportSection] = [], sessions: [Choice] = [], simulators: [Choice] = []) {
        self.title = title; self.detail = detail; self.level = level; self.cause = cause; self.gauges = gauges; self.selection = selection
        self.restart = restart; self.sections = sections; self.sessions = sessions; self.simulators = simulators
    }
}

/// Textes et nombres, selon la langue de l'interface. Le français garde ses conventions (virgule, « Go », espace
/// avant le pourcentage) ; l'anglais utilise celles de macOS en anglais.
public enum Format {
    public static func percent(_ share: Double) -> String {
        let value = share * 100
        let number = value > 0 && value < 1 ? "< 1" : "\(Int(value.rounded()))"
        return Localization.isFrench ? number + " %" : number + "%"
    }

    /// Mémoire : base 1 024, comme le Moniteur d'activité.
    public static func memory(_ bytes: UInt64) -> String { size(Double(bytes), base: 1024) }
    /// Disque : base 1 000, comme le Finder.
    public static func disk(_ bytes: UInt64) -> String { size(Double(bytes), base: 1000) }

    private static func size(_ bytes: Double, base: Double) -> String {
        let giga = bytes / (base * base * base)
        if giga >= 0.95 { return decimal(giga, digits: giga >= 10 ? 0 : 1) + " " + tr("Go") }
        return "\(Int((bytes / (base * base)).rounded())) " + tr("Mo")
    }

    static func decimal(_ value: Double, digits: Int) -> String {
        let text = String(format: "%.\(digits)f", value)
        return Localization.isFrench ? text.replacingOccurrences(of: ".", with: ",") : text
    }

    public static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return tr("moins d’une minute") }
        if minutes < 60 { return "\(minutes) min" }
        return minutes < 48 * 60 ? "\(minutes / 60) h" : "\(minutes / 1440) " + tr("jours")
    }

    /// Temps de calcul ou d'utilisation : « 45 s », « 12 min », « 1 h 25 ».
    public static func time(_ seconds: Double) -> String {
        if seconds > 0, seconds < 1 { return "< 1 s" }
        if seconds < 60 { return "\(Int(max(seconds, 0))) s" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        if minutes % 60 == 0 { return "\(minutes / 60) h" }
        let rest = String(format: "%02d", minutes % 60)
        return Localization.isFrench ? "\(minutes / 60) h \(rest)" : "\(minutes / 60) h \(rest) min"
    }

    /// Un nombre et son nom : « 1 session », « 2 sessions ». Le français met le singulier pour 0 et 1, l'anglais pour 1 seulement.
    /// Les deux formes sont des expressions entières du catalogue, pour que l'ordre des mots puisse changer.
    public static func count(_ number: Int, _ singular: L10n, _ plural: L10n) -> String {
        "\(number) " + noun(number, singular, plural)
    }

    /// Le nom seul, accordé au nombre : pour les phrases où le nombre est déjà écrit ailleurs.
    public static func noun(_ number: Int, _ singular: L10n, _ plural: L10n) -> String {
        let isSingular = Localization.isFrench ? number <= 1 : number == 1
        return tr(isSingular ? singular : plural)
    }
}
