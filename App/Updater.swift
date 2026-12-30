import AppKit
import MyactivitiesCore
import Observation

/// Mise à jour locale : `scripts/publier.sh` dépose la nouvelle version sur ce Mac, l'app la propose puis se remplace.
@Observable final class Updater {
    enum State: Equatable { case idle, installing, failed(String) }
    private(set) var available: AppUpdate?
    private(set) var state = State.idle

    static let installed = URL(filePath: "/Applications/Myactivities.app")
    private static let folder = URL.applicationSupportDirectory.appending(path: "Myactivities/mise-a-jour")
    private static func build(_ bundle: Bundle?) -> Int { (bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init) ?? 0 }
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    init(preview: AppUpdate? = nil) { available = preview }

    func refresh() {
        // Une version de développement ne se remplace pas : elle montre seulement l'état demandé pour l'essai.
        #if !DEBUG
        guard state != .installing else { return }
        let next = WelcomeView.isInstalled ? AppUpdate.available(in: Self.folder, current: Self.build(.main)) : nil
        if next != available { available = next; state = .idle }
        #endif
    }

    func install() {
        guard let update = available, state != .installing else { return }
        #if DEBUG
        DebugOptions.log("[essai] installer la version \(update.version)")
        #else
        guard let identifier = Bundle.main.bundleIdentifier else { return }
        // Une app signée localement n'a pas d'équipe : elle ne peut pas vérifier l'auteur d'une mise à jour.
        guard let team = AppInstaller.currentTeam() else { state = .failed(String(localized: "La signature de cette version n’est pas valide.")); return }
        state = .installing
        let target = Bundle.main.bundleURL, folder = Self.folder, installer = AppInstaller(identifier: identifier, team: team)
        Task {
            do {
                try await Task.detached { try installer.install(update, from: folder, replacing: target) }.value
                try Self.reopen(target)
                // Hors de cette tâche : sinon elle bloque l'enregistrement du journal, que la fermeture attend.
                NSApp.perform(#selector(NSApplication.terminate), with: nil, afterDelay: 0)
            } catch {
                let reason = switch error as? AppUpdateError {
                case .unreadable: String(localized: "Le fichier de mise à jour est illisible.")
                case .untrusted: String(localized: "La signature de cette version n’est pas valide.")
                case .notWritable: String(localized: "Le dossier de l’app n’est pas modifiable.")
                case nil: String(localized: "L’installation a échoué.")
                }
                state = .failed(reason)
            }
        }
        #endif
    }

    /// Un processus à part attend la fin de celui-ci, qui enregistre d'abord son journal, puis ouvre la nouvelle version.
    private static func reopen(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "n=0; while kill -0 \"$1\" 2>/dev/null; do n=$((n+1)); [ $n -gt 300 ] && exit 1; sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", app.path]
        try process.run()
    }

    /// Une copie oubliée ailleurs laisse la place à l'app installée, si celle-ci est au moins aussi récente.
    static func yieldsToInstalledApp() -> Bool {
        guard Bundle.main.bundleURL.standardizedFileURL.path != installed.path, let other = Bundle(url: installed),
              other.bundleIdentifier == Bundle.main.bundleIdentifier, build(other) >= build(.main) else { return false }
        return (try? reopen(installed)) != nil
    }
}
