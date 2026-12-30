import AppKit
import MyactivitiesCore
import Observation

/// Fenêtre Stockage. Elle mesure et montre, sans pouvoir supprimer ni modifier un fichier.
@Observable final class StorageModel {
    enum Phase { case idle, scanning(DiskScanner.Progress), done(DiskScan), failed }
    enum Page: CaseIterable { case explorer, large }
    struct Volume { let total: UInt64, free: UInt64 }

    private(set) var phase = Phase.idle
    private(set) var target = DiskScanner.home
    private(set) var hasFullAccess = DiskScanner.hasFullAccess
    /// Du dossier analysé au dossier affiché.
    private(set) var trail: [DiskNode] = []
    var page = Page.explorer
    /// Espace réellement libre, comme la jauge du menu : sans ce que macOS pourrait purger.
    private(set) var volume = StorageModel.readVolume(DiskScanner.home)
    /// Noms traduits par macOS, demandés une seule fois par dossier.
    @ObservationIgnored private var titles: [String: String] = [:]

    // Gros fichiers
    var minimum: UInt64 = 100_000_000
    var kind: FileKind?
    var search = ""

    @ObservationIgnored private var task: Task<Void, Never>?

    var scan: DiskScan? { if case .done(let scan) = phase { scan } else { nil } }
    var isScanning: Bool { if case .scanning = phase { true } else { false } }
    var folder: DiskNode? { trail.last }

    // MARK: Analyse

    func start(_ path: String? = nil) {
        task?.cancel()
        if let path { target = path }
        hasFullAccess = DiskScanner.hasFullAccess
        trail = []
        titles = [:]
        volume = Self.readVolume(target)
        phase = .scanning(.init())
        let target = target, skipped = hasFullAccess ? [] : DiskScanner.protectedFolders
        task = Task { [weak self] in
            let (steps, feed) = AsyncStream.makeStream(of: DiskScanner.Progress.self, bufferingPolicy: .bufferingNewest(1))
            let follow = Task { [weak self] in for await step in steps { if let self, self.isScanning, !Task.isCancelled { self.phase = .scanning(step) } } }
            let result = await DiskScanner.scan(target, skipping: skipped) { feed.yield($0) }
            follow.cancel()
            feed.finish()
            guard let self, !Task.isCancelled else { return }
            if let result { self.trail = [result.root]; self.phase = .done(result) } else { self.phase = .failed }
        }
    }

    /// Arrête l'analyse et libère ses résultats.
    func stop() {
        task?.cancel()
        task = nil
        trail = []
        titles = [:]
        phase = .idle
        search = ""
    }

    func chooseFolder(from window: NSWindow?) {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.prompt = String(localized: "Analyser")
        let answer: (NSApplication.ModalResponse) -> Void = { [weak self] in if $0 == .OK, let url = open.url { self?.start(url.path) } }
        if let window { open.beginSheetModal(for: window, completionHandler: answer) } else { open.begin(completionHandler: answer) }
    }

    // MARK: Explorateur

    func open(_ node: DiskNode) { if node.isFolder { trail.append(node) } }
    func goBack() { if trail.count > 1 { trail.removeLast() } }
    func goBack(to index: Int) { trail = Array(trail.prefix(index + 1)) }

    /// Chemin réel d'un élément du dossier affiché, ou d'un dossier parcouru.
    func path(of child: DiskNode) -> String { ([path(at: trail.count - 1)] + [child.name]).joined(separator: "/") }
    func path(at index: Int) -> String { ([scan?.path ?? target] + trail.prefix(index + 1).dropFirst().map(\.name)).joined(separator: "/") }

    /// Nom montré par le Finder, traduit pour les dossiers de macOS.
    func title(of child: DiskNode) -> String { title(of: child, in: path(at: trail.count - 1)) }
    func title(of child: DiskNode, in parent: String) -> String {
        guard child.isFolder else { return child.name }
        let path = parent + "/" + child.name
        if let known = titles[path] { return known }
        let title = FileManager.default.displayName(atPath: path)
        titles[path] = title
        return title
    }
    func title(at index: Int) -> String { index == 0 ? Self.name(of: scan?.path ?? target) : FileManager.default.displayName(atPath: path(at: index)) }
    static func name(of target: String) -> String { target == DiskScanner.wholeDisk ? String(localized: "Tout le disque") : target == DiskScanner.home ? String(localized: "Dossier personnel") : FileManager.default.displayName(atPath: target) }

    private static func readVolume(_ path: String) -> Volume? {
        guard let values = try? URL(filePath: path).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]), let total = values.volumeTotalCapacity, let free = values.volumeAvailableCapacity, total > 0 else { return nil }
        return Volume(total: UInt64(total), free: UInt64(max(free, 0)))
    }

    // MARK: Gros fichiers

    var largeFiles: [LargeFile] {
        (scan?.large ?? []).filter { $0.bytes >= minimum && (kind == nil || $0.kind == kind) && (search.isEmpty || $0.name.localizedStandardContains(search)) }
    }

    /// Sans le préfixe interne du volume des données, et avec « ~ » pour le dossier personnel.
    static func readable(_ path: String) -> String {
        let plain = path.hasPrefix(DiskScanner.wholeDisk + "/") ? String(path.dropFirst(DiskScanner.wholeDisk.count)) : path
        return (plain as NSString).abbreviatingWithTildeInPath
    }

    static func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }
    static func copy(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path.hasPrefix(DiskScanner.wholeDisk + "/") ? String(path.dropFirst(DiskScanner.wholeDisk.count)) : path, forType: .string)
    }
    static func openAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
    }

    #if DEBUG
    func show(_ scan: DiskScan) { trail = [scan.root]; phase = .done(scan) }
    #endif
}
