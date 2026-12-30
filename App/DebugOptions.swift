#if DEBUG
import AppKit
import MyactivitiesCore
import SwiftUI

/// Options de lancement pour vérifier l'interface, par exemple :
/// `Myactivities -etat memoire -theme sombre -ecran sessions -capture /chemin.png`
/// Une version de développement n'arrête rien, sauf avec `-actionsReelles YES`.
enum DebugOptions {
    private static func option(_ name: String) -> String? { UserDefaults.standard.string(forKey: name) }
    static var liveActions: Bool { UserDefaults.standard.bool(forKey: "actionsReelles") }
    static var preview: Report? { option("etat").flatMap(PreviewData.report) }
    /// `-maj 1.2` montre une mise à jour disponible.
    static var update: AppUpdate? { option("maj").map { AppUpdate(version: $0, build: 0, archive: "") } }

    /// Seule l'action lancée par l'essai peut être réelle, une seule fois.
    fileprivate static var isArmed = false
    private static var awaitsAlert = false

    /// Survol affiché partout, pour les captures.
    static let forcesHover = UserDefaults.standard.bool(forKey: "survol")
    /// Ralentit l'ouverture du panneau, pour l'examiner.
    static let slowness = max(UserDefaults.standard.double(forKey: "lenteur"), 1)

    /// `-accueil YES -capture dossier` : photographie la fenêtre du premier lancement, puis chaque étape de la visite.
    static var showsWelcome: Bool { UserDefaults.standard.bool(forKey: "accueil") }
    static func captureWelcome(_ window: NSWindow?, startTour: @escaping () -> (Tour?, StatusItemController)) {
        guard let window, let folder = option("capture") else { return }
        func photo(_ window: NSWindow, _ name: String) {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l\(window.windowNumber)", "\(folder)/\(name).png"]
            try? process.run()
            process.waitUntilExit()
        }
        Task {
            try? await Task.sleep(for: .seconds(4))
            photo(window, "accueil")
            let (tour, statusItem) = startTour()
            guard let tour else { log("pas de visite"); exit(1) }
            try? await Task.sleep(for: .seconds(1))
            for step in Tour.Step.allCases {
                tour.show(step)
                try? await Task.sleep(for: .milliseconds(700))
                if let overlay = tour.window { photo(overlay, "visite\(step.rawValue)") }
                photo(statusItem.panel, "panneau\(step.rawValue)")
                log("étape \(step), éclairé \(tour.light), panneau \(tour.panelFrame), écran \(tour.screenSize)")
            }
            tour.advance()
            try? await Task.sleep(for: .milliseconds(500))
            log("après la visite : panneau ouvert \(statusItem.panel.isShown), clé \(statusItem.panel.isKeyWindow), visite fermée \(tour.window == nil), guidage \(statusItem.isGuiding)")
            exit(0)
        }
    }

    private static func click(_ point: NSPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            NSApp.postEvent(event, atStart: false)
        }
    }

    static var logsState: Bool { UserDefaults.standard.bool(forKey: "journal") }
    static func log(_ text: String) { FileHandle.standardOutput.write(Data("\(Date().formatted(date: .omitted, time: .standard)) \(text)\n".utf8)) }

    /// `-confirmer YES` répond à la place de l'utilisateur, pour les essais sur des éléments créés exprès.
    static func answer(_ alert: NSAlert) {
        // Seulement l'alerte ouverte par l'essai : jamais celle d'un clic de l'utilisateur.
        guard awaitsAlert else { return }
        awaitsAlert = false
        isArmed = UserDefaults.standard.bool(forKey: "confirmer")
        log("alerte : \(alert.messageText) \(alert.informativeText) [\(alert.buttons.map(\.title).joined(separator: " / "))]")
        let confirms = UserDefaults.standard.bool(forKey: "confirmer")
        let timer = Timer(timeInterval: 1, repeats: false) { _ in MainActor.assumeIsolated { alert.buttons[confirms ? 0 : 1].performClick(nil) } }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// `-essai <identifiant exact>` déclenche une ligne, `-cocher <identifiant exact>` un choix dans une liste.
    private static func test(_ model: AppModel, _ statusItem: StatusItemController) async {
        for _ in 0..<40 where !model.diagnosis.isReady { try? await Task.sleep(for: .milliseconds(500)) }
        if let id = option("cocher") {
            // Un clic ailleurs a pu fermer le panneau.
            statusItem.open()
            model.screen = id.hasPrefix("simulator") ? .simulators : .sessions
            guard model.choices.contains(where: { $0.id == id }) else { log("introuvable : \(id)"); return }
            log("choix : \(model.choices.map(\.title))")
            model.chosen = [id]
            guard model.selectedChoices.map(\.id) == [id] else { return }
            awaitsAlert = true
            model.stopSelection()
        } else if let id = option("essai") {
            guard let row = model.diagnosis.row(forTesting: id) else { log("introuvable : \(id)"); return }
            log("ligne : \(row.title) | \(row.subtitle) | \(row.value) | bouton : \(row.buttonTitle ?? "aucun")")
            awaitsAlert = row.confirmation != nil
            isArmed = row.confirmation == nil
            if UserDefaults.standard.bool(forKey: "forcer"), case .quitApp(let app) = row.action {
                model.trigger(Row(id: row.id, icon: row.icon, title: row.title, subtitle: "", button: "Forcer", action: .forceQuit(app), confirmation: row.confirmation))
            } else { model.trigger(row) }
        }
        try? await Task.sleep(for: .seconds(UserDefaults.standard.object(forKey: "attente") == nil ? 5 : UserDefaults.standard.double(forKey: "attente")))
        if let id = option("cocher") ?? option("essai") { log(model.diagnosis.items.contains { $0.id == id } ? "encore là : \(id)" : "disparu : \(id)") }
        log("ouvert \(model.isOpen), pointeur sur un bouton \(model.pointerOnButton), simulateurs mesurés \(model.diagnosis.report().simulators.count), affichés \(model.report.simulators.count)")
        log("en cours : \(model.report.sections.first { $0.kind == .running }?.rows.map { "\($0.title) (\($0.subtitle))" } ?? [])")
    }

    static func run(model: AppModel, statusItem: StatusItemController, openSettings: @escaping () -> Void, settingsWindow: @escaping () -> NSWindow?, storage: StorageModel, openStorage: @escaping () -> NSWindow?) {
        if let theme = option("theme") { NSApp.appearance = NSAppearance(named: theme == "sombre" ? .darkAqua : .aqua) }
        if option("essai") != nil || option("cocher") != nil {
            Task {
                try? await Task.sleep(for: .seconds(UserDefaults.standard.object(forKey: "delai") == nil ? 5 : UserDefaults.standard.double(forKey: "delai")))
                statusItem.open()
                try? await Task.sleep(for: .seconds(4))
                await test(model, statusItem)
                exit(0)
            }
        }
        // `-film dossier` photographie le panneau pendant son ouverture, puis vérifie une réouverture immédiate.
        if let folder = option("film") {
            Task {
                try? await Task.sleep(for: .seconds(1))
                statusItem.open()
                let panel = statusItem.panel
                for index in 0..<5 {
                    let process = Process()
                    process.executableURL = URL(filePath: "/usr/sbin/screencapture")
                    process.arguments = ["-x", "-o", "-l\(panel.windowNumber)", "\(folder)/film\(index).png"]
                    try? process.run()
                    try? await Task.sleep(for: .milliseconds(500))
                }
                try? await Task.sleep(for: .seconds(4))
                log("suivi du pointeur : \(panel.trackingSummary)")
                statusItem.close(); statusItem.open()
                try? await Task.sleep(for: .seconds(3))
                log("fermé puis rouvert aussitôt : visible \(panel.isVisible), opacité \(panel.alphaValue)")
                statusItem.close()
                try? await Task.sleep(for: .seconds(3))
                log("fermé : visible \(panel.isVisible)")
                exit(0)
            }
        }
        // `-navigation dossier` passe du menu à chaque écran de détail puis revient, panneau ouvert, et photographie chaque étape.
        // Chaque ligne du journal doit dire CORRECT. États adaptés : memoire, processeur, ou aucun pour les vraies mesures.
        if let folder = option("navigation") {
            Task {
                for _ in 0..<40 where !model.isPreview && !model.diagnosis.isReady { try? await Task.sleep(for: .milliseconds(500)) }
                statusItem.open()
                let panel = statusItem.panel
                var index = 0
                for screen in [AppModel.Screen.menu, .restart, .menu, .sessions, .menu, .restart, .menu, .journal, .menu] where screen != .restart || model.report.restart != nil {
                    // Vrais clics, envoyés à cette app seulement : un changement d'écran par le code ne révèle pas les défauts de mise en page.
                    let height = panel.frame.height
                    if index > 0 {
                        switch screen {
                        case .menu: click(NSPoint(x: 27, y: height - 31), in: panel)
                        case .restart: click(NSPoint(x: 311, y: 72), in: panel)
                        case .journal: click(NSPoint(x: 45, y: 25), in: panel)
                        case .sessions where option("etat") == "memoire": click(NSPoint(x: 306, y: height - 369), in: panel)
                        case .sessions where option("etat") == "processeur": click(NSPoint(x: 306, y: height - 208), in: panel)
                        default: model.show(screen)
                        }
                    }
                    for (moment, delay) in [("debut", 80), ("fin", 700)] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        log("\(index) \(screen) \(moment)\(model.screen == screen ? "" : " (CLIC MANQUÉ : \(model.screen))") : \(panel.layoutSummary)")
                        let process = Process()
                        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
                        process.arguments = ["-x", "-o", "-l\(panel.windowNumber)", "\(folder)/navigation\(index)-\(screen)-\(moment).png"]
                        try? process.run()
                        process.waitUntilExit()
                    }
                    if screen == .journal, model.isPreview {
                        // Déplie la première ligne, elle aussi d'un vrai clic.
                        click(NSPoint(x: 120, y: panel.frame.height - 167), in: panel)
                        try? await Task.sleep(for: .milliseconds(700))
                        log("\(index) journal déplié : \(model.journalExpanded.isEmpty ? "CLIC MANQUÉ" : panel.layoutSummary)")
                    }
                    index += 1
                }
                if model.isPreview {
                    // Export, d'un vrai clic : la fenêtre d'enregistrement doit s'ouvrir et le menu se fermer.
                    model.show(.journal)
                    try? await Task.sleep(for: .milliseconds(700))
                    click(NSPoint(x: 325, y: 25), in: panel)
                    try? await Task.sleep(for: .seconds(2))
                    let save = NSApp.windows.lazy.compactMap { $0 as? NSSavePanel }.first { $0.isVisible }
                    log("export \(save != nil && !panel.isShown ? "CORRECT" : "CLIC MANQUÉ") : \(save?.nameFieldStringValue ?? "pas de fenêtre")")
                    save?.cancel(nil)
                    // Fenêtre Stockage, depuis le menu puis dans un dossier, toujours par de vrais clics.
                    model.screen = .menu
                    statusItem.open()
                    try? await Task.sleep(for: .milliseconds(900))
                    click(NSPoint(x: 120, y: 25), in: panel)
                    try? await Task.sleep(for: .seconds(1.5))
                    let window = NSApp.windows.first { $0.isVisible && $0.title == String(localized: "Stockage") }
                    log("stockage \(window != nil && !panel.isShown ? "CORRECT" : "CLIC MANQUÉ")")
                    if let window {
                        storage.show(PreviewData.disk)
                        try? await Task.sleep(for: .seconds(1))
                        click(NSPoint(x: 120, y: 200), in: window)
                        try? await Task.sleep(for: .seconds(1))
                        log("dossier \(storage.folder?.name == "Library" ? "CORRECT" : "CLIC MANQUÉ") : \(storage.path(at: storage.trail.count - 1))")
                        window.performClose(nil)
                        try? await Task.sleep(for: .seconds(0.5))
                        log("fermeture \(storage.scan == nil && !window.isVisible ? "CORRECT" : "ANALYSE GARDÉE")")
                    }
                }
                exit(0)
            }
        }
        // `-analyser dossier` (ou `disque`) mesure pour de vrai, photographie les deux pages, puis ferme la fenêtre et vérifie que tout est libéré.
        if let path = option("analyser") {
            Task {
                func footprint() -> Int {
                    var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
                    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
                    return Int(info.phys_footprint / 1_048_576)
                }
                try? await Task.sleep(for: .seconds(4))
                log("mémoire avant \(footprint()) Mo, accès complet : \(storage.hasFullAccess)")
                let window = openStorage(), start = ContinuousClock.now
                storage.start(path == "disque" ? DiskScanner.wholeDisk : path)
                var peak = 0
                while storage.isScanning { peak = max(peak, footprint()); try? await Task.sleep(for: .milliseconds(250)) }
                guard let scan = storage.scan else { log("analyse impossible"); exit(1) }
                log("\(scan.root.bytes / 1024) Kio, \(scan.root.files) fichiers, \(scan.large.count) gros, \(scan.unreadCount) non mesurés, \(start.duration(to: .now)), mémoire max \(peak) Mo")
                for node in scan.root.children.prefix(8) { log("  \(node.name) \(Format.disk(node.bytes))") }
                for file in scan.large.prefix(8) { log("  gros : \(StorageModel.readable(file.path)) \(Format.disk(file.bytes))") }
                for path in scan.unread.prefix(20) { log("  non mesuré : \(StorageModel.readable(path))") }
                if let output = option("capture"), let window {
                    for page in StorageModel.Page.allCases {
                        storage.page = page
                        try? await Task.sleep(for: .seconds(1.5))
                        let process = Process()
                        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
                        process.arguments = ["-x", "-o", "-l\(window.windowNumber)", "\(output)/\(page).png"]
                        try? process.run()
                        process.waitUntilExit()
                    }
                }
                window?.close()
                try? await Task.sleep(for: .seconds(3))
                log("fenêtre fermée : analyse libérée \(storage.scan == nil), mémoire \(footprint()) Mo")
                exit(0)
            }
            return
        }
        // `-exporter fichier.csv` écrit le journal du jour après quelques mesures.
        if let path = option("exporter") {
            Task {
                try? await Task.sleep(for: .seconds(25))
                do { try await model.writeJournal(.today, to: URL(filePath: path)); log("exporté") } catch { log("échec : \(error)") }
                exit(0)
            }
        }
        guard let output = option("capture") else { return }
        Task {
            try? await Task.sleep(for: .seconds(UserDefaults.standard.object(forKey: "delai") == nil ? 0.5 : UserDefaults.standard.double(forKey: "delai")))
            var window: NSWindow? = statusItem.panel
            if option("ecran") == "reglages" { openSettings(); window = settingsWindow() } else if option("ecran") == "stockage" {
                window = openStorage()
                if option("page") != "accueil" { storage.show(PreviewData.disk) }
                if option("page") == "gros" { storage.page = .large }
            } else {
                switch option("ecran") {
                case "sessions": model.screen = .sessions
                case "simulateurs": model.screen = .simulators
                case "redemarrage": model.screen = .restart
                case "journal": model.screen = .journal
                default: model.screen = .menu
                }
                let screen = model.screen
                statusItem.open()
                // `-maj 1.2 -clicMaj YES` : vrai clic sur « Installer », sans rien remplacer.
                if UserDefaults.standard.bool(forKey: "clicMaj") { try? await Task.sleep(for: .seconds(1)); click(NSPoint(x: 313, y: 71), in: statusItem.panel) }
                if let gauge = option("jauge").flatMap(Resource.init) { model.select(gauge) }
                if option("ressource") == "memoire" { model.journalByMemory = true }
                model.show(screen)
                if let id = option("deplier") { model.toggleJournal(id) }
            }
            try? await Task.sleep(for: .seconds(1.2))
            if let id = option("alerte") {
                if id == "relance" { model.requestRestart() } else if let row = model.report.sections.flatMap(\.rows).first(where: { $0.id.contains(id) || $0.title.contains(id) }) { model.trigger(row) }
                try? await Task.sleep(for: .seconds(0.8))
            }
            if let window {
                let backdrop = Backdrop(behind: window, dark: option("theme") == "sombre")
                try? await Task.sleep(for: .seconds(0.7))
                print("fenêtre \(Int(window.frame.width))×\(Int(window.frame.height))", model.report.title, "|", model.report.detail)
                let process = Process()
                process.executableURL = URL(filePath: "/usr/sbin/screencapture")
                process.arguments = window === statusItem.panel ? ["-x", "-R\(backdrop.region)", output] : ["-x", "-l\(window.windowNumber)", output]
                try? process.run()
                process.waitUntilExit()
                backdrop.orderOut(nil)
            }
            exit(0)
        }
    }
}

struct GuardedActions: ActionPerforming {
    func perform(_ action: Action) async -> ActionOutcome {
        guard DebugOptions.isArmed else { return await DryRunActions().perform(action) }
        DebugOptions.isArmed = false
        return await LiveActions().perform(action)
    }
}

/// Fond placé derrière le panneau pendant une capture : on juge le verre sans photographier l'écran.
private final class Backdrop: NSWindow {
    init(behind window: NSWindow, dark: Bool) {
        // `-hauteur 740` : même cadre pour des panneaux de tailles différentes, afin de les enchaîner dans une animation.
        let extra = max(UserDefaults.standard.double(forKey: "hauteur") - window.frame.height, 0)
        var area = window.frame.insetBy(dx: -28, dy: -28)
        area.origin.y -= extra; area.size.height += extra
        super.init(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: window.level.rawValue - 1)
        let colors = dark ? [Color(red: 0.02, green: 0.08, blue: 0.18), Color(red: 0.08, green: 0.38, blue: 0.55), Color(red: 0.48, green: 0.35, blue: 0.23)] : [Color(red: 0.04, green: 0.3, blue: 0.64), Color(red: 0.37, green: 0.71, blue: 0.9), Color(red: 0.96, green: 0.85, blue: 0.66)]
        contentView = NSHostingView(rootView: LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        order(.below, relativeTo: window.windowNumber)
    }

    /// Région au format de `screencapture`, dont l'origine est en haut de l'écran principal.
    var region: String {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return "\(Int(frame.minX)),\(Int(height - frame.maxY)),\(Int(frame.width)),\(Int(frame.height))"
    }
}

/// Des états fictifs, pour les captures. Les textes passent par le catalogue, comme ceux de l'app : une capture en anglais est entièrement anglaise.
enum PreviewData {
    private static func L(_ value: String.LocalizationValue) -> String { String(localized: value) }

    /// Disque imaginaire, pour les captures de la fenêtre Stockage.
    static var disk: DiskScan {
        let go: UInt64 = 1_000_000_000
        func file(_ name: String, _ size: Double) -> DiskNode { DiskNode(name: name, bytes: UInt64(size * Double(go)), isFolder: false) }
        func folder(_ name: String, _ files: Int, _ children: [DiskNode], small: Double = 0.4) -> DiskNode {
            let rest = UInt64(small * Double(go))
            return DiskNode(name: name, bytes: children.reduce(rest) { $0 + $1.bytes }, isFolder: true, children: children.sorted { $0.bytes > $1.bytes }, small: rest, smallCount: files / 2, files: files)
        }
        let library = folder("Library", 412_000, [folder("Developer", 180_000, [file("CoreSimulator", 14), file("Xcode", 9)]), folder("Application Support", 96_000, [file("Claude", 16), file("Mail", 2)]), file("Caches", 5), file("Containers", 3)])
        let downloads = folder("Downloads", 240_000, [folder("Atlas", 190_000, [file("Orbit", 6), file("Studio", 4)]), file("montage-final.mov", 7.2), file("Xcode_27.xip", 3.1)])
        let root = folder("moi", 760_000, [library, downloads, folder("Pictures", 21_000, [file("Photos.photoslibrary", 12)]), folder("Movies", 90, [file("holidays.mp4", 8)]), folder("Documents", 5200, [file("archives.zip", 2)])], small: 1.2)
        let day = Date(timeIntervalSince1970: 1_798_500_000)
        let large = [("Downloads/montage-final.mov", 7.2), ("Movies/holidays.mp4", 8), ("Downloads/Xcode_27.xip", 3.1), ("Documents/archives.zip", 2), ("Library/Application Support/Claude/vm_bundles/rootfs.img", 9.6), ("Music/concert.wav", 0.6)].map { LargeFile(path: DiskScanner.home + "/" + $0.0, bytes: UInt64($0.1 * Double(go)), modified: day) }
        return DiskScan(path: DiskScanner.home, root: root, large: large.sorted { $0.bytes > $1.bytes }, unread: [DiskScanner.home + "/Library/Containers", DiskScanner.home + "/Library/Group Containers"], unreadCount: 2, date: day)
    }

    static func journal(byMemory: Bool) -> JournalReport {
        func line(_ id: String, _ icon: Icon, _ title: String.LocalizationValue, _ subtitle: String.LocalizationValue, _ cpu: String.LocalizationValue, _ memory: String.LocalizationValue, button: String.LocalizationValue? = nil, parts: [JournalRow.Part] = []) -> JournalRow {
            let name = String(localized: title), label = button.map { String(localized: $0) }
            let ask = Confirmation(title: String(localized: "Arrêter « \(name) » ?"), message: L("Un travail encore en cours sera interrompu."), button: label ?? "")
            return JournalRow(row: Row(id: id, icon: icon, title: name, subtitle: String(localized: subtitle), value: String(localized: byMemory ? memory : cpu), button: label, action: label == nil ? nil : .stopProcesses(name: name, []), confirmation: label == nil ? nil : ask), parts: parts)
        }
        return JournalReport(measured: 22_300, sections: [
            JournalSection(id: "background", title: L("En arrière-plan"), rows: [
                line("cloud", .symbol("cloud.fill", .blue), "Cumulus", "Utilitaire, jamais au premier plan", "8 min", "92 Mo", button: "Quitter", parts: [.init(name: "CumulusSync", value: "5 min"), .init(name: "CumulusMenu", value: "3 min")]),
                line("chrome", .app("/Applications/Google Chrome.app"), "Google Chrome (invisible)", "4 instances · sans programme d’origine", "42 s", "206 Mo", button: "Arrêter"),
            ]),
            JournalSection(id: "used", title: L("Utilisés"), rows: [
                line("claude", .app("/Applications/Claude.app"), "Claude", "Au premier plan 3 h 05", "58 min", "1,9 Go"),
                line("session", .symbol("terminal.fill", .orange), "Claude Code · Studio", "Au travail 1 h 10 · surtout Blender", "2 h 12", "840 Mo"),
            ]),
            JournalSection(id: "system", title: L("macOS"), rows: [line("window", .symbol("display", .gray), "Affichage", "macOS · fenêtres et écrans", "54 min", "61 Mo"), line("others", .symbol("ellipsis", .gray), "Non attribué", "Noyau, petits processus et tâches brèves", "1 h 20", "")]),
        ])
    }

    static func report(_ state: String) -> Report? {
        let claude = Icon.app("/Applications/Claude.app"), docker = Icon.app("/Applications/Docker.app"), key = ProcessKey(pid: 0, start: 0)
        let ask = Confirmation(title: L("Éteindre « Nimbus Tests » ?"), message: L("Une session Claude Code est ouverte sur Nimbus et peut utiliser ce simulateur."), button: L("Éteindre"))
        let running = ReportSection(kind: .running, title: L("En cours"), unit: L("Mémoire"), rows: [
            Row(id: "simulator:A", icon: .symbol("iphone.gen3", .blue), title: L("1 simulateur iOS"), subtitle: "Nimbus Tests", value: Format.memory(2 << 30), button: L("Éteindre"), action: .shutDownSimulators(["A"]), confirmation: ask, ignorable: true),
            Row(id: "server", icon: .symbol("terminal.fill", .dark), title: L("Serveur Atlas"), subtitle: "node, port 3000", value: Format.memory(130 << 20), button: L("Arrêter"), action: .stopProcesses(name: L("Serveur Atlas"), []), confirmation: ask, ignorable: true),
            Row(id: "spotlight", icon: .symbol("magnifyingglass", .indigo), title: "Spotlight", subtitle: L("Indexation probable")),
        ])
        func idle(_ blue: Bool) -> ReportSection {
            ReportSection(kind: .idle, title: L("Sans activité"), unit: L("Mémoire"), rows: [
                Row(id: "shop", icon: docker, title: "shop-demo", subtitle: L("Sans connexion depuis 2 h"), value: Format.memory(UInt64(0.9 * 1_073_741_824)), button: L("Arrêter"), action: .stopContainers(project: "shop-demo", ids: []), recommended: blue, ignorable: true),
                Row(id: "chrome", icon: .app("/Applications/Google Chrome.app"), title: "Google Chrome", subtitle: L("Inactif depuis 3 h"), value: Format.memory(1 << 30), button: L("Quitter"), action: .quitApp(AppReference(key: key, bundleID: "", name: "Google Chrome")), recommended: blue, ignorable: true),
            ])
        }
        func gauges(_ cpu: Double, _ cpuLevel: Level, _ memory: Level, _ free: UInt64, _ storage: Level) -> [MyactivitiesCore.Gauge] {
            let cpuStates = [L("Normal"), L("Soutenu"), L("Très élevé")], memoryValues = [L("Normale"), L("Élevée"), L("Critique")]
            let memoryStates = [L("Faible pression"), L("Sous pression"), L("Forte pression")], storageStates = [L("Disponibles"), L("Espace limité"), L("Presque plein")]
            return [MyactivitiesCore.Gauge(resource: .cpu, value: Format.percent(cpu), state: cpuStates[cpuLevel.rawValue - 1], level: cpuLevel, fill: .continuous(cpu)),
                    MyactivitiesCore.Gauge(resource: .memory, value: memoryValues[memory.rawValue - 1], state: memoryStates[memory.rawValue - 1], level: memory, fill: .steps(memory.rawValue)),
                    MyactivitiesCore.Gauge(resource: .storage, value: Format.disk(free), state: storageStates[storage.rawValue - 1], level: storage, fill: .continuous(storage == .critical ? 0.96 : 0.9))]
        }
        let sessionList: [(String, String, Double, Bool)] = [("Atlas", L("Inactive depuis 25 min"), 280, true), ("Atlas", L("Inactive depuis 1 h"), 270, true), ("Atlas", L("Inactive depuis 1 h"), 270, true), ("Atlas", L("Inactive depuis 40 min"), 260, true), ("Atlas", L("Active"), 320, false), ("Orbit", L("Active"), 300, false), ("Myactivities", L("Active"), 290, false), ("Nimbus", L("Active"), 270, false), ("Lumen", L("Active"), 240, false)]
        let sessions = sessionList.enumerated().map { index, session in
            Choice(id: "session:\(index)", title: session.0, subtitle: session.1, value: Format.memory(UInt64(session.2) << 20), gain: session.2 * 1_048_576, inactive: session.3)
        }
        let notice = RestartNotice(urgent: false, detail: L("macOS 27.3.1 · jusqu’à 31 Go à libérer"))
        switch state {
        case "processeur":
            return Report(title: L("Processeur très sollicité"), detail: L("Principalement Claude Code et la synchronisation"), level: .critical, cause: .cpu, gauges: gauges(0.83, .critical, .normal, 51_000_000_000, .normal), selection: .cpu, restart: notice, sections: [
                ReportSection(kind: .usage, title: L("Utilisation du processeur"), rows: [
                    Row(id: "sessions", icon: claude, title: "Claude Code", subtitle: Format.count(9, "session", "sessions"), value: Format.percent(0.13), button: L("Sessions"), action: .chooseSessions, recommended: true),
                    Row(id: "sync", icon: .symbol("arrow.triangle.2.circlepath", .blue), title: L("Synchronisation de fichiers"), subtitle: L("macOS · iCloud et espaces en ligne"), value: Format.percent(0.13)),
                    Row(id: "claude", icon: claude, title: "Claude", subtitle: L("En cours d’utilisation"), value: Format.percent(0.07)),
                    Row(id: "others", icon: .symbol("ellipsis", .gray), title: L("Autres processus"), subtitle: L("macOS et tâches brèves"), value: Format.percent(0.5)),
                ]), idle(false), running], sessions: sessions)
        case "memoire":
            let quit = Confirmation(title: L("Quitter Docker ?"), message: L("4 conteneurs seront arrêtés, dont atlas-db, en cours d’utilisation."), button: L("Quitter"), icon: docker)
            return Report(title: L("Mémoire sous pression"), detail: String(localized: "\(Format.memory(UInt64(1.9 * 1_073_741_824))) occupés par des éléments sans activité"), level: .critical, cause: .memory, gauges: gauges(0.41, .normal, .critical, 51_000_000_000, .normal), selection: .memory, restart: notice, sections: [
                idle(true), ReportSection(kind: .usage, title: L("Utilisation de la mémoire"), rows: [
                    Row(id: "docker", icon: docker, title: "Docker", subtitle: Format.count(4, "conteneur", "conteneurs"), value: Format.memory(UInt64(3.6 * 1_073_741_824)), button: L("Quitter"), action: .quitApp(AppReference(key: key, bundleID: "", name: "Docker")), confirmation: quit),
                    Row(id: "sessions", icon: claude, title: "Claude Code", subtitle: Format.count(9, "session", "sessions"), value: Format.memory(UInt64(2.5 * 1_073_741_824)), button: L("Sessions"), action: .chooseSessions),
                    Row(id: "claude", icon: claude, title: "Claude", subtitle: L("En cours d’utilisation"), value: Format.memory(UInt64(2.5 * 1_073_741_824))),
                ]), running], sessions: sessions)
        case "stockage":
            return Report(title: L("Stockage presque plein"), detail: String(localized: "\(Format.disk(18_000_000_000)) disponibles sur \(Format.disk(494_000_000_000))"), level: .critical, cause: .storage, gauges: gauges(0.24, .normal, .normal, 18_000_000_000, .critical), selection: .storage, restart: RestartNotice(urgent: true, detail: L("Jusqu’à 31 Go à libérer · macOS 27.3.1")), sections: [
                ReportSection(kind: .usage, title: L("Occupation du disque"), rows: [
                    Row(id: "a", icon: .symbol("iphone.gen3", .blue), title: L("Simulateurs iOS"), subtitle: Format.count(20, "appareil", "appareils"), value: Format.disk(60_000_000_000), button: L("Afficher"), action: .reveal("/")),
                    Row(id: "b", icon: .symbol("folder.fill", .gray), title: L("Fichiers temporaires"), subtitle: L("Libérés au redémarrage"), value: Format.disk(31_000_000_000), button: L("Afficher"), action: .reveal("/")),
                    Row(id: "c", icon: .app("/Applications/Xcode.app"), title: L("Données Xcode"), subtitle: "DerivedData", value: Format.disk(500_000_000), button: L("Afficher"), action: .reveal("/")),
                ]), idle(false), running], sessions: sessions)
        case "normal":
            return Report(title: L("Fonctionnement normal"), detail: L("Aucune action nécessaire"), level: .normal, gauges: gauges(0.18, .normal, .normal, 51_000_000_000, .normal), sections: [running], sessions: sessions)
        default: return nil
        }
    }
}
#endif
