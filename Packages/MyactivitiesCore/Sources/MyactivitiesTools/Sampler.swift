import AppKit
import MyactivitiesCore

/// Mesure le Mac pendant quelques secondes, sans rien arrêter ni enregistrer.
public enum Sampler {
    public static let shortest = 2.0, longest = 120.0, usual = 5.0
    static let storageFile = URL.applicationSupportDirectory.appending(path: "Myactivities/stockage.json")

    @MainActor static func context() -> Monitor.Context {
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
            guard let path = app.bundleURL?.path else { return nil }
            return RunningApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? path, name: app.localizedName ?? (path as NSString).lastPathComponent, path: path, regular: app.activationPolicy == .regular)
        }
        return Monitor.Context(frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, apps: apps, ignored: [], alwaysConfirm: false)
    }

    /// Un moniteur neuf à chaque fois : des mesures espacées feraient passer deux pointes pour une charge qui dure.
    public static func observe(_ seconds: Double) async throws -> Snapshot {
        let monitor = Monitor(storageFile: storageFile, readOnly: true), start = ContinuousClock.now
        let length = min(max(seconds, shortest), longest)
        var last = Diagnosis()
        // La première seconde donne un point de départ : avant, une part de calcul n'a pas de sens.
        try await Task.sleep(for: .seconds(1))
        while true {
            last = await monitor.tick(open: true, context: context())
            let elapsed = start.duration(to: .now) / .seconds(1)
            if elapsed >= length - 0.1 { return last.snapshot(observed: elapsed) }
            try await Task.sleep(for: .seconds(min(2, length - elapsed)))
        }
    }

    /// Une mesure toutes les `interval` secondes, avec un seul moniteur : les durées et les niveaux s'affinent.
    static func watch(every interval: Double, _ receive: @Sendable (Snapshot) -> Void) async throws {
        let monitor = Monitor(storageFile: storageFile, readOnly: true), start = ContinuousClock.now
        try await Task.sleep(for: .seconds(1))
        while !Task.isCancelled {
            let diagnosis = await monitor.tick(open: false, context: context())
            receive(diagnosis.snapshot(observed: start.duration(to: .now) / .seconds(1)))
            try await Task.sleep(for: .seconds(interval))
        }
    }
}

/// Contenu d'un dossier, du plus gros au plus petit.
public struct DiskUsage: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable { public var path: String; public var bytes: UInt64; public var isFolder: Bool? }
    public var schemaVersion = 1
    public var path: String
    public var totalBytes: UInt64
    public var fileCount: Int
    public var children: [Entry]
    /// Fichiers d'au moins 50 Mo, à tous les niveaux.
    public var largeFiles: [Entry]
    /// Dossiers que macOS n'a pas laissé lire, ou laissés de côté : le total est alors un minimum.
    public var unreadFolderCount: Int

    static func measure(_ path: String, limit: Int) async -> DiskUsage? {
        let path = URL(filePath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: path), let scan = await DiskScanner.scan(path, skipping: DiskScanner.hasFullAccess ? [] : DiskScanner.protectedFolders) else { return nil }
        let base = path == "/" ? "" : path
        return DiskUsage(path: path, totalBytes: scan.root.bytes, fileCount: scan.root.files,
                         children: scan.root.children.prefix(limit).map { Entry(path: base + "/" + $0.name, bytes: $0.bytes, isFolder: $0.isFolder) },
                         largeFiles: scan.large.prefix(limit).map { Entry(path: $0.path, bytes: $0.bytes) }, unreadFolderCount: scan.unreadCount)
    }
}

enum Output {
    static func json(_ value: some Encodable, pretty: Bool = true) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func write(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }
    static func warn(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
}
