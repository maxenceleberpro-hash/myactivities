import Foundation
import MyactivitiesCore
import Observation
import ServiceManagement

struct IgnoredItem: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    /// Type stable : app, project, server, simulator ou process. Le libellé affiché suit la langue.
    var kind: String
    var iconPath: String?

    var kindLabel: String {
        switch kind {
        case "app": String(localized: "Application")
        case "project": String(localized: "Projet Docker")
        case "server": String(localized: "Serveur")
        case "simulator": String(localized: "Simulateur")
        default: String(localized: "Processus")
        }
    }

    /// Anciens réglages : identifiants et types écrits en français, remplacés par leurs équivalents stables.
    static func migrated(_ item: IgnoredItem) -> IgnoredItem {
        var copy = item
        copy.id = LegacyIdentifiers.key(item.id)
        copy.kind = legacyKinds[item.kind] ?? item.kind
        return copy
    }

    private static let legacyKinds = ["Application": "app", "Projet Docker": "project", "Serveur": "server", "Simulateur": "simulator", "Processus": "process"]
}

@Observable final class AppSettings {
    private let defaults = UserDefaults.standard

    var showsPercentage: Bool { didSet { defaults.set(showsPercentage, forKey: "showsPercentage") } }
    var alwaysConfirms: Bool { didSet { defaults.set(alwaysConfirms, forKey: "alwaysConfirms") } }
    var hasSeenWelcome: Bool { didSet { defaults.set(hasSeenWelcome, forKey: "hasSeenWelcome") } }
    var ignored: [IgnoredItem] { didSet { defaults.set(try? JSONEncoder().encode(ignored), forKey: "ignored") } }
    private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled
    /// macOS attend un accord dans Réglages Système.
    private(set) var loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval

    init() {
        showsPercentage = defaults.bool(forKey: "showsPercentage")
        alwaysConfirms = defaults.bool(forKey: "alwaysConfirms")
        hasSeenWelcome = defaults.bool(forKey: "hasSeenWelcome")
        ignored = (defaults.data(forKey: "ignored").flatMap { try? JSONDecoder().decode([IgnoredItem].self, from: $0) } ?? []).map(IgnoredItem.migrated)
    }

    func setLaunchesAtLogin(_ enabled: Bool) {
        if enabled { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        refreshLogin()
    }

    func refreshLogin() {
        launchesAtLogin = SMAppService.mainApp.status == .enabled
        loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    }

    func ignore(_ row: Row) {
        guard !ignored.contains(where: { $0.id == row.id }) else { return }
        let kind = switch row.id.split(separator: ":").first {
        case "app": "app"
        case "project": "project"
        case "server": "server"
        case "simulator": "simulator"
        default: "process"
        }
        var path: String?
        if case .app(let icon) = row.icon { path = icon }
        ignored.append(IgnoredItem(id: row.id, title: row.title, kind: kind, iconPath: path))
    }
}
