import Foundation

public struct RunningApp: Sendable, Equatable {
    public var pid: pid_t
    public var bundleID: String
    public var name: String
    public var path: String
    /// L'app a une icône dans le Dock.
    public var regular: Bool
    /// false : seuls des services de l'app tournent. macOS les relancerait, ils n'ont donc pas de bouton.
    public var isOpen: Bool
    public init(pid: pid_t, bundleID: String, name: String, path: String, regular: Bool = true, isOpen: Bool = true) {
        self.pid = pid; self.bundleID = bundleID; self.name = name; self.path = path; self.regular = regular; self.isOpen = isOpen
    }
}

public struct Simulator: Sendable, Equatable, Hashable {
    /// Nom donné quand la fiche de l'appareil ne se lit pas. Traduit à l'affichage.
    public static let fallbackName = "Simulator"
    public var id: String
    public var name: String
    public var platform: String
    public init(id: String, name: String, platform: String) { self.id = id; self.name = name; self.platform = platform }
}

/// Ce que Myactivities reconnaît. Chaque processus appartient à un seul élément.
public enum Kind: Sendable, Equatable {
    case simulator(Simulator)
    case server(port: UInt16, runtime: String)
    case session(ClaudeSession)
    case app(RunningApp)
    case system(SystemTask)
    case build
    /// Lancé par un programme ou une session qui l'a laissé derrière lui, par exemple un navigateur invisible.
    case detached
    case process
}

public struct Item: Sendable, Identifiable {
    public var id: String
    public var kind: Kind
    public var name: String
    public var pids: [ProcessKey] = []
    /// Processus à qui demander l'arrêt.
    public var roots: [ProcessKey] = []
    public var cpu = 0.0
    public var memory: UInt64 = 0
    /// Connexions ouvertes sur le port d'un serveur.
    public var connections = 0
    public var directory: String?
    /// Élément dans lequel celui-ci a été lancé (session, app).
    public var parent: String?
}

public enum SystemTask: Sendable, Equatable, Hashable {
    case spotlight, fileSync, photos, timeMachine, updates, security, display, simulators
    case other(String)

    static let names: [String: SystemTask] = {
        var result: [String: SystemTask] = [:]
        for (task, names) in [
            (SystemTask.spotlight, ["mds", "mds_stores", "mdworker", "mdworker_shared", "mdbulkimport", "mdwrite", "mdsync", "corespotlightd", "spotlightknowledged", "managedcorespotlightd", "spotlightknowledged.updater"]),
            (.fileSync, ["fileproviderd", "bird", "cloudd", "filecoordinationd"]),
            (.photos, ["photolibraryd", "photoanalysisd", "mediaanalysisd", "mediaanalysisd-access", "cloudphotod"]),
            (.timeMachine, ["backupd", "backupd-helper"]),
            (.updates, ["softwareupdated", "mobileassetd", "installd", "system_installd", "appstoreagent", "storedownloadd", "UpdateBrainService"]),
            (.security, ["XProtect", "XProtectService", "XprotectService", "XProtectPluginService", "syspolicyd", "trustd", "endpointsecurityd"]),
            (.display, ["WindowServer"]),
        ] { for name in names { result[name] = task } }
        return result
    }()

    /// Services qui calculent souvent et dont le nom ne dit rien. Textes du catalogue, à traduire avec `tr(key:)`.
    static let roles: [String: String] = [
        "launchd": "lancement des services", "tccd": "autorisations des apps", "bluetoothd": "Bluetooth", "mDNSResponder": "réseau",
        "fseventsd": "suivi des modifications de fichiers", "runningboardd": "gestion des apps ouvertes", "airportd": "Wi-Fi",
        "com.apple.DriverKit-AppleBCMWLAN": "Wi-Fi", "logd": "journaux du système", "diagnosticd": "journaux du système",
        "coreaudiod": "son", "loginwindow": "session de l’utilisateur", "opendirectoryd": "comptes et droits", "nsurlsessiond": "téléchargements",
        "cfprefsd": "réglages des apps", "locationd": "localisation", "sharingd": "AirDrop et Handoff", "configd": "réseau",
    ]

    public init(process name: String) { self = Self.names[name] ?? .other(name) }

    /// Nom affiché dans l'interface, traduit.
    public var title: String {
        switch self {
        case .spotlight: "Spotlight"
        case .fileSync: tr("Synchronisation de fichiers")
        case .photos: tr("Analyse des photos")
        case .timeMachine: "Time Machine"
        case .updates: tr("Mises à jour")
        case .security: tr("Contrôles de sécurité")
        case .display: tr("Affichage")
        case .simulators: tr("Services des simulateurs")
        case .other(let name): name
        }
    }

    public var explanation: String {
        switch self {
        case .spotlight: tr("Indexation probable")
        case .fileSync: "macOS · " + tr("iCloud et espaces en ligne")
        case .photos: "macOS · " + tr("reconnaissance dans Photos")
        case .timeMachine: "macOS · " + tr("sauvegarde")
        case .updates: "macOS · " + tr("téléchargement ou préparation")
        case .security: "macOS · " + tr("vérification des apps")
        case .display: "macOS · " + tr("fenêtres et écrans")
        case .simulators: "Xcode · " + tr("partagés entre les simulateurs")
        case .other(let name): Self.roles[name].map { "macOS · " + tr(key: $0) } ?? tr("Processus de macOS")
        }
    }

    public var symbol: (name: String, tint: Tint) {
        switch self {
        case .spotlight: ("magnifyingglass", .indigo)
        case .fileSync: ("arrow.triangle.2.circlepath", .blue)
        case .photos: ("photo.on.rectangle.angled", .orange)
        case .timeMachine: ("clock.arrow.circlepath", .green)
        case .updates: ("arrow.down.circle", .gray)
        case .security: ("checkmark.shield", .gray)
        case .display: ("display", .gray)
        case .simulators: ("iphone.gen3", .gray)
        case .other: ("gearshape", .gray)
        }
    }

    /// Dans une phrase : « Principalement … ».
    var phrase: String {
        switch self {
        case .spotlight: tr("l’indexation Spotlight")
        case .fileSync: tr("la synchronisation de fichiers")
        case .photos: tr("l’analyse des photos")
        case .updates: tr("les mises à jour")
        case .security: tr("les contrôles de sécurité")
        case .display: tr("l’affichage")
        case .simulators: tr("les services des simulateurs")
        case .timeMachine, .other: title
        }
    }

    /// Mérite une ligne dans « En cours » quand il calcule beaucoup.
    var noteworthy: Bool { switch self { case .fileSync, .photos, .timeMachine, .updates: true; default: false } }
}

/// Répartit les processus entre les éléments reconnus.
struct Classifier {
    static let runtimes: Set<String> = ["node", "bun", "deno", "ruby", "php", "java", "python", "Python", "uvicorn", "gunicorn", "next-server"]
    static let launchers: Set<String> = ["npm", "npx", "pnpm", "yarn"]
    static let shells: Set<String> = ["sh", "bash", "zsh", "dash"]
    static let builders: Set<String> = ["swift-frontend", "swift-build", "xcodebuild", "SWBBuildService", "XCBBuildService", "clang", "ld", "actool", "ibtoold", "swift-driver"]
    /// Ports attribués au hasard par macOS : pas un serveur que l'on a lancé.
    static let firstEphemeralPort: UInt16 = 49152
    static let genericFolders: Set<String> = ["app", "apps", "web", "www", "api", "server", "client", "backend", "frontend", "packages", "src", "dist", "site"]

    var processes: [ProcessSample]
    var sessions: [pid_t: ClaudeSession] = [:]
    var ports: [pid_t: PortUse] = [:]
    var simulators: [pid_t: Simulator] = [:]
    var directories: [pid_t: String] = [:]
    /// Navigateurs lancés sans fenêtre.
    var headless: Set<pid_t> = []
    /// Navigateurs sans fenêtre auxquels un programme est connecté : ils servent encore.
    var driven: Set<pid_t> = []
    var now = Date()
    var apps: [RunningApp] = []
    var me: uid_t = getuid()
    var share: (ProcessKey) -> Double = { _ in 0 }

    static func isRuntime(_ name: String) -> Bool { runtimes.contains(name) || name.hasPrefix("python3") }

    static func isSession(_ process: ProcessSample) -> Bool {
        (process.name == "claude" && process.path.contains("/claude-code")) || process.path.contains("/claude/versions/") || (process.name == "claude" && !process.path.contains(".app/"))
    }

    func items() -> [Item] {
        let byPid = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var items: [String: Item] = [:]
        var owner: [pid_t: String] = [:], detached: [pid_t: String] = [:]

        for (pid, simulator) in simulators where byPid[pid] != nil {
            let id = "simulator:" + simulator.id
            items[id] = Item(id: id, kind: .simulator(simulator), name: simulator.name)
            owner[pid] = id
        }
        for process in processes where process.uid == me && Self.isSession(process) {
            let session = sessions[process.pid] ?? ClaudeSession(pid: process.pid, directory: directories[process.pid], hasStatus: false)
            let id = "session:\(process.pid)"
            items[id] = Item(id: id, kind: .session(session), name: session.name ?? Self.project(session.directory) ?? "Session", roots: [process.key], directory: session.directory)
            owner[process.pid] = id
        }
        for process in processes where process.uid == me && Self.isRuntime(process.name) {
            guard let use = ports[process.pid], let port = use.listening.filter({ $0 < Self.firstEphemeralPort }).min() else { continue }
            let directory = directories[process.pid]
            let name = Self.project(directory) ?? process.name
            let id = "server:\(name):\(port)"
            var item = items[id] ?? Item(id: id, kind: .server(port: port, runtime: process.name), name: name, directory: directory)
            item.connections += use.listening.reduce(0) { $0 + (use.established[$1] ?? 0) }
            item.roots = Array(Set(item.roots + [process.key] + launcherChain(of: process, byPid)))
            items[id] = item
            for root in item.roots { owner[root.pid] = id }
        }
        for process in processes where isDetached(process, owner) {
            // Le programme principal d'une app porte son nom. Un outil rangé dans l'app garde le sien.
            // Le nom ne contient pas « (invisible) » : celui-ci s'ajoute à l'affichage, selon la langue.
            let bundle = Self.bundle(in: process.path).flatMap { process.path.hasPrefix($0 + "/Contents/MacOS/") ? (($0 as NSString).lastPathComponent as NSString).deletingPathExtension : nil }
            let name = bundle ?? process.name, id = "detached:" + name
            var item = items[id] ?? Item(id: id, kind: .detached, name: name)
            item.roots.append(process.key)
            items[id] = item
            detached[process.pid] = id
        }
        owner.merge(detached) { first, _ in first }

        for process in processes {
            let id = root(of: process, owner, byPid) ?? fallback(for: process, byPid, &items)
            var item = items[id]!
            item.pids.append(process.key)
            item.cpu += share(process.key)
            item.memory += process.memory ?? 0
            items[id] = item
        }
        // Dans quoi chaque élément a été lancé : utile avant de quitter une app ou d'arrêter une session.
        for (id, item) in items where item.kind != .detached {
            guard let first = item.roots.first, let process = byPid[first.pid] else { continue }
            // Un élément reconnu d'abord, sinon la première app en remontant : Claude lance ses sessions par un intermédiaire.
            let line = ancestors(of: process, byPid)
            if let found = line.lazy.compactMap({ owner[$0.pid] ?? owner[$0.responsible] }).first(where: { $0 != id }) {
                items[id]?.parent = found
            } else if let app = (line + [process]).lazy.compactMap({ app(of: $0, byPid) }).first(where: { "app:" + $0.bundleID != id && !Self.isSessionBundle($0.path) }) {
                items[id]?.parent = "app:" + app.bundleID
            }
        }
        return items.values.sorted { $0.id < $1.id }
    }

    /// Son programme d'origine est terminé (macOS l'a adopté), alors qu'il dépendait d'une session ou qu'il n'a pas de fenêtre.
    private func isDetached(_ process: ProcessSample, _ owner: [pid_t: String]) -> Bool {
        // Un script peut détacher un navigateur et s'en servir quelques instants : on attend avant de parler d'oubli.
        guard process.key.start > 0, now.timeIntervalSince1970 - Double(process.key.start) / 1e6 >= Thresholds.detachedAge, !driven.contains(process.pid), !Self.builders.contains(process.name), !process.name.contains("crashpad") else { return false }
        guard process.uid == me, process.parent <= 1, owner[process.pid] == nil, !Self.isSystem(process.path), !process.path.contains(".xpc/"), !process.path.hasPrefix("/Library/Developer/") else { return false }
        return headless.contains(process.pid) || (process.responsible != process.pid && owner[process.responsible]?.hasPrefix("session:") == true)
    }

    /// Remonte de `node` à `npm`, sinon le lanceur pourrait relancer le serveur.
    private func launcherChain(of process: ProcessSample, _ byPid: [pid_t: ProcessSample]) -> [ProcessKey] {
        var result: [ProcessKey] = [], pending: [ProcessKey] = [], current = byPid[process.parent]
        while let ancestor = current, ancestor.uid == me {
            if Self.isRuntime(ancestor.name) || Self.launchers.contains(ancestor.name) {
                result += pending + [ancestor.key]
                pending = []
            } else if Self.shells.contains(ancestor.name), pending.isEmpty {
                pending = [ancestor.key]
            } else { break }
            current = byPid[ancestor.parent]
        }
        return result
    }

    private func ancestors(of process: ProcessSample, _ byPid: [pid_t: ProcessSample]) -> [ProcessSample] {
        var result: [ProcessSample] = [], current = process
        while current.parent > 1, result.count < 40, let next = byPid[current.parent] { result.append(next); current = next }
        return result
    }

    private func root(of process: ProcessSample, _ owner: [pid_t: String], _ byPid: [pid_t: ProcessSample]) -> String? {
        if let id = owner[process.pid] ?? ancestors(of: process, byPid).lazy.compactMap({ owner[$0.pid] }).first { return id }
        // Un service lancé par macOS pour le compte d'une session.
        if let id = owner[process.responsible] { return id }
        // Affichage et son des simulateurs : comptés avec le simulateur s'il est seul.
        if process.uid == me, Self.isSimulatorService(process), Set(simulators.values).count == 1 { return simulators.keys.lazy.compactMap { owner[$0] }.first }
        return nil
    }

    static func isSimulatorService(_ process: ProcessSample) -> Bool { process.path.contains("/CoreSimulator.framework/") && process.name != "simctl" }

    /// Claude Code est rangé dans son propre paquet, qui n'est pas l'app qui l'a lancé.
    static func isSessionBundle(_ path: String) -> Bool { path.hasSuffix("/claude.app") && path.contains("/claude-code") }

    private func fallback(for process: ProcessSample, _ byPid: [pid_t: ProcessSample], _ items: inout [String: Item]) -> String {
        if process.uid == me, Self.builders.contains(process.name) {
            if items["build"] == nil { items["build"] = Item(id: "build", kind: .build, name: "Build tools") }
            return "build"
        }
        // Un outil lancé par une app lui appartient : l'arrêter couperait une de ses fonctions. Cas réel : les extensions Python de Claude.
        let isMine = process.uid == me && !Self.isSystem(process.path) && !Self.isSimulatorService(process)
        if let app = app(of: process, byPid) ?? (isMine ? ancestors(of: process, byPid).lazy.compactMap({ app(of: $0, byPid) }).first : nil) {
            let id = "app:" + app.bundleID
            if items[id] == nil { items[id] = Item(id: id, kind: .app(app), name: app.name, roots: byPid[app.pid].map { [$0.key] } ?? []) }
            return id
        }
        if process.uid != me || Self.isSystem(process.path) || Self.isSimulatorService(process) {
            let task = Self.isSimulatorService(process) ? .simulators : SystemTask(process: process.name)
            // Identifiant en anglais, indépendant de la langue : il sert de clé dans le journal.
            let id = "system:" + task.exported.code
            if items[id] == nil { items[id] = Item(id: id, kind: .system(task), name: task.exported.name) }
            return id
        }
        let id = "process:" + process.name
        if items[id] == nil { items[id] = Item(id: id, kind: .process, name: process.name) }
        items[id]?.roots.append(process.key)
        return id
    }

    /// L'app responsable, ou nil pour un processus de macOS.
    private func app(of process: ProcessSample, _ byPid: [pid_t: ProcessSample]) -> RunningApp? {
        for candidate in [byPid[process.responsible], process] {
            guard let path = candidate?.path, let bundle = Self.bundle(in: path), !Self.isSystem(bundle) else { continue }
            // Un navigateur invisible porte le même chemin que celui que l'on utilise : l'app avec une icône passe d'abord.
            if let app = apps.first(where: { $0.path == bundle && $0.regular }) ?? apps.first(where: { $0.path == bundle }) { return app }
            let info = Bundle(path: bundle)?.infoDictionary
            let name = info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String ?? ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
            return RunningApp(pid: candidate!.pid, bundleID: bundle, name: name, path: bundle, regular: false, isOpen: false)
        }
        return nil
    }

    static func bundle(in path: String) -> String? {
        // Python est rangé dans un paquet d'app, mais c'est un outil : son dossier de travail en dit plus.
        if path.contains("/Python.framework/") { return nil }
        return path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
    }

    static func isSystem(_ path: String) -> Bool {
        if path.contains("/System/Applications/") { return false }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }

    /// Service installé hors de macOS, même s'il tourne avec les droits du système.
    static func isThirdPartyService(_ path: String) -> Bool {
        !isSystem(path) && !path.hasPrefix("/Library/Developer/") && !path.hasPrefix("/System/") && ["/Library/", "/Applications/", "/opt/", "/usr/local/", "/Users/"].contains { path.hasPrefix($0) }
    }

    static let browsers: Set<String> = ["Google Chrome", "Google Chrome for Testing", "Chromium", "chrome-headless-shell", "Microsoft Edge", "Brave Browser", "firefox"]

    /// Nom du projet d'après le dossier de travail, sans lire le disque.
    static func project(_ directory: String?) -> String? {
        guard var path = directory, path != "/", path != NSHomeDirectory() else { return nil }
        if let worktree = path.range(of: "/.claude/worktrees/") { path = String(path[..<worktree.lowerBound]) }
        var parts = path.split(separator: "/").map(String.init)
        while parts.count > 3, let last = parts.last, genericFolders.contains(last.lowercased()) { parts.removeLast() }
        return parts.last
    }
}

extension Item {
    /// Nom affiché : traduit. Le nom réel (`name`) reste celui du journal et du JSON, indépendant de la langue.
    public var displayName: String {
        switch kind {
        case .system(let task): task.title
        case .build: tr("Compilation")
        case .detached: tr("\(name) (invisible)")
        case .simulator(let simulator) where simulator.name == Simulator.fallbackName: tr("Simulateur")
        default: name
        }
    }
}
