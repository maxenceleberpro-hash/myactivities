import Foundation
import MyactivitiesCore
import Observation
import ServiceManagement

struct IgnoredItem: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var kind: String
    var iconPath: String?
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
        ignored = defaults.data(forKey: "ignored").flatMap { try? JSONDecoder().decode([IgnoredItem].self, from: $0) } ?? []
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
        case "app": "Application"
        case "project": "Projet Docker"
        case "server": "Serveur"
        case "simulator": "Simulateur"
        default: "Processus"
        }
        var path: String?
        if case .app(let icon) = row.icon { path = icon }
        ignored.append(IgnoredItem(id: row.id, title: row.title, kind: kind, iconPath: path))
    }
}
