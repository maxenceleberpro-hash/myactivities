import AppKit
import MyactivitiesCore
import Observation
import UniformTypeIdentifiers

@Observable final class AppModel {
    enum Screen: Equatable { case menu, sessions, simulators, restart, journal }

    private(set) var report: Report
    private(set) var diagnosis = Diagnosis()
    let settings = AppSettings()
    let updater: Updater
    var screen = Screen.menu
    /// Contenu du journal. nil pendant la lecture.
    private(set) var journal: JournalReport?
    private(set) var journalExpanded: Set<String> = []
    var journalPeriod = JournalPeriod.today { didSet { refreshJournal() } }
    var journalByMemory = false { didSet { refreshJournal() } }
    /// Cases cochées. nil : la présélection de l'app.
    var chosen: Set<String>?
    /// Lignes dont l'action est en cours.
    private(set) var pending: Set<String> = []
    /// Apps qui n'ont pas encore quitté : elles posent sans doute une question.
    private(set) var awaitingAnswer: Set<String> = []
    private(set) var isOpen = false
    /// Une confirmation est affichée : le panneau reste ouvert derrière.
    private(set) var isAsking = false
    /// Le contenu ne bouge pas sous le pointeur : un clic ne doit jamais tomber sur la ligne voisine.
    /// La position réelle de la souris fait foi : si la sortie du bouton n'est pas signalée, la liste ne reste pas figée.
    var pointerOnButton: Bool {
        guard let hoveredButton, let panel else { return false }
        let mouse = NSEvent.mouseLocation
        return hoveredButton.contains(CGPoint(x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y))
    }
    /// Cadre du bouton survolé, depuis le haut du panneau.
    @ObservationIgnored var hoveredButton: CGRect? { didSet { if hoveredButton == nil { publish() } } }
    /// Panneau au-dessus duquel placer les confirmations.
    @ObservationIgnored weak var panel: NSWindow?
    @ObservationIgnored var onStateChange: () -> Void = {}

    /// Emplacements dans le panneau, pour la visite du premier lancement.
    @ObservationIgnored var gaugesFrame = CGRect.zero { didSet { onLayout() } }
    @ObservationIgnored var listFrame = CGRect.zero { didSet { onLayout() } }
    @ObservationIgnored var onLayout: () -> Void = {}

    private var selection: Resource?
    @ObservationIgnored private let actions: any ActionPerforming
    @ObservationIgnored private let monitor: Monitor
    @ObservationIgnored let isPreview: Bool
    @ObservationIgnored private var frontmost: String?
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(preview: Report?, actions: any ActionPerforming) {
        self.actions = actions
        isPreview = preview != nil
        #if DEBUG
        updater = Updater(preview: DebugOptions.update)
        #else
        updater = Updater()
        #endif
        report = preview ?? Diagnosis().report()
        let folder = URL.applicationSupportDirectory.appending(path: "Myactivities")
        // Les essais ne se mélangent pas au journal de l'app installée.
        #if DEBUG
        let journalFolder = folder.appending(path: "journal-essai")
        #else
        let journalFolder = folder.appending(path: "journal")
        #endif
        monitor = Monitor(storageFile: folder.appending(path: "stockage.json"), journalFolder: preview == nil ? journalFolder : nil)
    }

    func start() {
        guard !isPreview else { onStateChange(); return }
        noteFrontmost(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.noteFrontmost(app) }
        }
        restartLoop()
    }

    /// Ouvrir le menu peut activer Myactivities : on garde l'app que l'on utilisait juste avant.
    private func noteFrontmost(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != getpid() else { return }
        frontmost = app.bundleIdentifier ?? app.bundleURL?.path
    }

    private func restartLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            // Au lancement, les jauges d'abord : l'analyse des processus peut prendre plusieurs secondes sur un Mac chargé.
            if let self, !self.diagnosis.isReady {
                try? await Task.sleep(for: .milliseconds(300))
                let first = await self.monitor.glance()
                guard !Task.isCancelled else { return }
                if !self.diagnosis.isReady { self.diagnosis = first; self.publish() }
                try? await Task.sleep(for: .milliseconds(400))
            }
            while !Task.isCancelled {
                guard let self else { return }
                await self.measure()
                try? await Task.sleep(for: .seconds(self.isOpen ? 3 : 5), tolerance: .seconds(self.isOpen ? 0.2 : 1))
            }
        }
    }

    private func measure() async {
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
            guard let path = app.bundleURL?.path else { return nil }
            return RunningApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? path, name: app.localizedName ?? (path as NSString).lastPathComponent, path: path, regular: app.activationPolicy == .regular)
        }
        let context = Monitor.Context(frontmost: frontmost, apps: apps, ignored: Set(settings.ignored.map(\.id)), alwaysConfirm: settings.alwaysConfirms)
        let next = await monitor.tick(open: isOpen, context: context)
        guard !Task.isCancelled else { return }
        diagnosis = next
        publish()
    }

    /// Menu fermé, seule l'icône a besoin d'être à jour.
    private func publish() {
        guard !isPreview, !pointerOnButton else { return }
        let next = isOpen ? diagnosis.report(selection: selection) : diagnosis.summary()
        if next != report { report = next }
        onStateChange()
        #if DEBUG
        if DebugOptions.logsState { DebugOptions.log("\(report.title) | \(report.detail) | \(report.gauges.map { "\($0.value) \($0.state)" }.joined(separator: ", ")) | bleu : \(report.sections.flatMap(\.rows).filter(\.recommended).map(\.title))") }
        #endif
    }

    // MARK: Premier lancement

    var mainResource: Resource { report.cause ?? .cpu }

    /// Premier élément de la liste d'une ressource.
    func mainRow(for resource: Resource) -> Row? {
        let source = isPreview ? report : diagnosis.report(selection: resource)
        return source.sections.first { $0.kind == .usage }?.rows.first
    }

    // MARK: Menu

    func willOpen() {
        isOpen = true
        selection = nil
        updater.refresh()
        awaitingAnswer = []
        if !isPreview { screen = .menu; publish(); restartLoop() }
        chosen = nil
    }

    func didClose() {
        isOpen = false
        hoveredButton = nil
        if !isPreview { restartLoop() }
    }

    func select(_ resource: Resource) {
        selection = resource
        if isPreview { report.selection = resource } else { publish() }
    }

    func show(_ next: Screen) {
        chosen = nil
        hoveredButton = nil
        screen = next
        if next == .journal { journalExpanded = []; refreshJournal() }
        if next == .restart, !isPreview { Task { await monitor.refreshStorageIfOlder(than: 1800) } }
    }

    // MARK: Journal

    private func refreshJournal() {
        #if DEBUG
        if isPreview { journal = PreviewData.journal(byMemory: journalByMemory); return }
        #endif
        let period = journalPeriod, byMemory = journalByMemory
        Task {
            let digest = await monitor.journal(period)
            // Un autre choix a pu être fait pendant la lecture.
            guard period == journalPeriod, byMemory == journalByMemory else { return }
            journal = diagnosis.journal(digest, byMemory: byMemory)
        }
    }

    /// Demande où enregistrer la période affichée, puis montre le fichier dans le Finder.
    func exportJournal() {
        let period = journalPeriod, day = Date().formatted(.iso8601.year().month().day()), save = NSSavePanel()
        save.title = String(localized: "Exporter le journal")
        save.nameFieldStringValue = String(localized: "Myactivities - \(period.title) - \(day).csv")
        save.allowedContentTypes = [.commaSeparatedText]
        NSApp.activate()
        save.begin { [weak self] response in
            guard response == .OK, let url = save.url else { return }
            Task {
                guard let self else { return }
                do {
                    try await self.writeJournal(period, to: url)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } catch { self.inform(String(localized: "Le journal n’a pas pu être enregistré à cet emplacement.")) }
            }
        }
    }

    func writeJournal(_ period: JournalPeriod, to url: URL) async throws {
        let digest = await monitor.journal(period)
        try Data(diagnosis.journalCSV(digest).utf8).write(to: url, options: .atomic)
    }

    func toggleJournal(_ id: String) { if journalExpanded.remove(id) == nil { journalExpanded.insert(id) } }

    /// À la fermeture de l'app, pour ne pas perdre les dernières minutes.
    func saveJournal() async { await monitor.saveJournal() }

    // MARK: Choix de sessions ou de simulateurs

    var choices: [Choice] { screen == .simulators ? report.simulators : report.sessions }
    var countsMemory: Bool { report.selection != .cpu }

    /// Depuis la mémoire, les éléments inactifs sont proposés. Depuis le processeur, rien n'est coché d'avance.
    var selectedChoices: [Choice] {
        let selected = chosen ?? (countsMemory ? Set(choices.filter(\.inactive).map(\.id)) : [])
        return choices.filter { selected.contains($0.id) }
    }

    func toggle(_ choice: Choice) {
        var selected = Set(selectedChoices.map(\.id))
        if selected.remove(choice.id) == nil { selected.insert(choice.id) }
        chosen = selected
    }

    func selectInactive() { chosen = Set(choices.filter(\.inactive).map(\.id)) }

    func stopSelection() {
        let selected = selectedChoices
        guard !selected.isEmpty else { return }
        if screen == .simulators {
            let ids = Set(selected.map(\.id)), items = diagnosis.items.filter { ids.contains($0.id) }
            let confirmation = diagnosis.simulatorConfirmation(items)
            ask(confirmation) { self.run(.shutDownSimulators(selected.map { String($0.id.dropFirst("simulator:".count)) }), id: "simulators") }
        } else {
            ask(diagnosis.sessionConfirmation(selected.count)) { self.run(.stopSessions(selected.compactMap(\.target)), id: "sessions") }
        }
    }

    // MARK: Actions

    func trigger(_ shown: Row) {
        // La ligne affichée peut dater de quelques secondes : la confirmation se fonde sur la dernière mesure.
        let latest = isPreview ? nil : screen == .journal ? diagnosis.refreshed(shown) : diagnosis.report(selection: selection).sections.flatMap(\.rows).first { $0.id == shown.id && $0.action != nil }
        let row = latest ?? shown
        guard let action = row.action, !pending.contains(row.id) else { return }
        switch action {
        case .chooseSessions: show(.sessions)
        case .chooseSimulators: show(.simulators)
        default:
            if let confirmation = row.confirmation { ask(confirmation) { self.run(action, id: row.id) } } else { run(action, id: row.id) }
        }
    }

    func requestRestart() { ask(isPreview ? PreviewText.restart : diagnosis.restartConfirmation()) { self.run(.restart, id: "restart") } }

    private func run(_ action: Action, id: String) {
        pending.insert(id)
        if screen != .restart, screen != .journal { show(.menu) }
        Task {
            let outcome = await actions.perform(action)
            #if DEBUG
            DebugOptions.log("résultat : \(outcome)")
            #endif
            if case .stopContainers = action { await monitor.expireDocker() }
            if !isPreview { await measure() }
            pending.remove(id)
            if screen == .journal { refreshJournal() }
            if outcome == .waiting { awaitingAnswer.insert(id) } else { awaitingAnswer.remove(id) }
            switch (outcome, action) {
            case (.failed(let message), _): inform(message)
            case (.unresponsive, .quitApp(let app)):
                ask(Confirmation(title: String(localized: "\(app.name) ne répond pas"), message: String(localized: "Forcer la fermeture fait perdre les modifications non enregistrées."), button: String(localized: "Forcer à quitter"), destructive: true)) { self.run(.forceQuit(app), id: id) }
            default: break
            }
        }
    }

    func ask(_ confirmation: Confirmation, then action: @escaping @MainActor @Sendable () -> Void) {
        let alert = NSAlert()
        alert.messageText = confirmation.title
        alert.informativeText = confirmation.message
        if case .app(let path) = confirmation.icon { alert.icon = NSWorkspace.shared.icon(forFile: path) }
        let button = alert.addButton(withTitle: confirmation.button)
        // Aucun bouton présélectionné : la touche Retour ne doit rien arrêter.
        button.keyEquivalent = ""
        button.hasDestructiveAction = confirmation.destructive
        alert.addButton(withTitle: String(localized: "Annuler")).keyEquivalent = "\u{1b}"
        present(alert) { if $0 == .alertFirstButtonReturn { action() } }
    }

    private func inform(_ message: String) {
        let alert = NSAlert()
        alert.messageText = String(localized: "L’action n’a pas abouti")
        alert.informativeText = message
        present(alert) { _ in }
    }

    private func present(_ alert: NSAlert, _ completion: @escaping @MainActor @Sendable (NSApplication.ModalResponse) -> Void) {
        hoveredButton = nil
        isAsking = true
        // Depuis la boucle d'événements, pas depuis la file principale : les mesures continuent pendant l'alerte.
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { [self] in
            if let panel, panel.isVisible {
                alert.layout()
                let window = alert.window
                // Une fois l'alerte affichée, car macOS fixe lui-même son niveau et sa position.
                DispatchQueue.main.async {
                    window.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
                    window.setFrameOrigin(NSPoint(x: panel.frame.midX - window.frame.width / 2, y: max(panel.frame.midY - window.frame.height / 2, 40)))
                    window.makeKeyAndOrderFront(nil)
                }
            } else { NSApp.activate() }
            #if DEBUG
            DebugOptions.answer(alert)
            #endif
            let response = alert.runModal()
            isAsking = false
            completion(response)
            if isOpen { panel?.makeKey() }
        } }
    }
}

enum PreviewText {
    static let restart = Confirmation(title: String(localized: "Redémarrer le Mac ?"), message: String(localized: "10 archives Xcode et tous les fichiers temporaires seront supprimés. Les apps ouvertes seront fermées."), button: String(localized: "Redémarrer"), destructive: true)
}
