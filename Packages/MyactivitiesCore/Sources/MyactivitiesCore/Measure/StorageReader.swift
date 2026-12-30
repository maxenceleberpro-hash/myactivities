import Darwin
import Foundation

public struct StorageReport: Sendable, Equatable, Codable {
    public struct Size: Sendable, Equatable, Codable { public var bytes: UInt64; public var date: Date; public init(bytes: UInt64, date: Date) { self.bytes = bytes; self.date = date } }
    public struct Folder: Sendable, Equatable, Codable, Identifiable { public var path: String; public var bytes: UInt64; public var id: String { path }; public init(path: String, bytes: UInt64) { self.path = path; self.bytes = bytes } }

    public var temporary: Size?
    public var folders: [Folder] = []
    /// Archives Xcode du dossier temporaire dont aucune copie n'a été trouvée.
    public var unsavedArchives: [String] = []
    /// Archives du dossier temporaire, copiées ou non.
    public var archives: [String] = []
    public var simulators: Size?
    public var simulatorCount = 0
    public var derivedData: Size?
    public init() {}

    public static let temporaryFolder = "/private/tmp"
    public static let simulatorFolder = NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices"
    public static let derivedDataFolder = NSHomeDirectory() + "/Library/Developer/Xcode/DerivedData"
}

public enum StorageReader {
    public struct Walk: Sendable { public var bytes: UInt64 = 0; public var folders: [String: UInt64] = [:]; public var archives: [String] = [] }

    /// Taille réelle d'un dossier, comme `du`. Peut durer plus d'une minute : à lancer en arrière-plan.
    public static func walk(_ root: String, depth: Int = 0) -> Walk {
        var result = Walk()
        guard let path = strdup(root) else { return result }
        defer { free(path) }
        var paths: [UnsafeMutablePointer<CChar>?] = [path, nil]
        guard let stream = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return result }
        defer { fts_close(stream) }
        var linked: Set<UInt64> = []
        var current: [(level: Int, path: String)] = []
        while let entry = fts_read(stream) {
            let info = Int32(entry.pointee.fts_info), level = Int(entry.pointee.fts_level)
            if info == FTS_DP || info == FTS_ERR || info == FTS_NS { continue }
            guard let status = entry.pointee.fts_statp?.pointee else { continue }
            if info == FTS_D || info == FTS_DNR {
                while let last = current.last, last.level >= level { current.removeLast() }
                if info == FTS_D, level > 0 {
                    let isArchive = entry.pointee.fts_namelen > 10 && String(cString: entry.pointee.fts_path).hasSuffix(".xcarchive")
                    if level <= depth || isArchive {
                        let name = String(cString: entry.pointee.fts_path)
                        if isArchive { result.archives.append(name) }
                        if level <= depth { current.append((level, name)) }
                    }
                }
            } else {
                while let last = current.last, last.level >= level { current.removeLast() }
            }
            // Un fichier à plusieurs liens ne compte qu'une fois.
            if status.st_nlink > 1, info != FTS_D, !linked.insert(status.st_ino).inserted { continue }
            let bytes = UInt64(max(status.st_blocks, 0)) * 512
            result.bytes += bytes
            for folder in current { result.folders[folder.path, default: 0] += bytes }
        }
        return result
    }

    /// Descend tant qu'un seul dossier contient presque tout, pour nommer le vrai responsable.
    static func biggest(_ folders: [String: UInt64], in root: String, count: Int = 3) -> [StorageReport.Folder] {
        func children(_ path: String) -> [StorageReport.Folder] {
            folders.filter { ($0.key as NSString).deletingLastPathComponent == path }.map { StorageReport.Folder(path: $0.key, bytes: $0.value) }.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path }
        }
        var list = children(root)
        while let first = list.first, first.bytes >= list.reduce(0, { $0 + $1.bytes }) / 10 * 9 {
            let next = children(first.path)
            if next.isEmpty { break }
            list = next
        }
        return Array(list.prefix(count))
    }

    /// `known` évite de recalculer ce qui est récent.
    public static func read(previous: StorageReport, maximumAge: Double, slowMaximumAge: Double, now: Date = Date()) -> StorageReport {
        var report = previous
        func isOld(_ size: StorageReport.Size?, _ age: Double) -> Bool { size.map { now.timeIntervalSince($0.date) > age } ?? true }
        if isOld(report.temporary, maximumAge) {
            let walk = walk(StorageReport.temporaryFolder, depth: 5)
            report.temporary = .init(bytes: walk.bytes, date: Date())
            report.folders = biggest(walk.folders, in: StorageReport.temporaryFolder)
            report.archives = walk.archives
            report.unsavedArchives = unsaved(walk.archives)
        }
        if isOld(report.derivedData, slowMaximumAge) { report.derivedData = .init(bytes: walk(StorageReport.derivedDataFolder).bytes, date: Date()) }
        if isOld(report.simulators, slowMaximumAge) {
            report.simulators = .init(bytes: walk(StorageReport.simulatorFolder).bytes, date: Date())
            report.simulatorCount = (try? FileManager.default.contentsOfDirectory(atPath: StorageReport.simulatorFolder).filter { $0.count == 36 }.count) ?? 0
        }
        return report
    }

    /// Cherche une copie ailleurs avec Spotlight : même nom et même date de modification.
    static func unsaved(_ archives: [String]) -> [String] {
        guard !archives.isEmpty else { return [] }
        guard let output = Shell.run("/usr/bin/mdfind", ["-0", "kMDItemFSName == '*.xcarchive'"], timeout: 15) else { return archives }
        let copies = output.split(separator: "\0").map(String.init).filter { !$0.hasPrefix("/private/tmp/") && !$0.hasPrefix("/tmp/") }
        var known: Set<String> = []
        for copy in copies {
            guard let item = MDItemCreate(nil, copy as CFString), let date = MDItemCopyAttribute(item, kMDItemFSContentChangeDate) as? Date else { continue }
            known.insert(signature(copy, date))
        }
        return archives.filter { archive in
            var status = stat()
            guard stat(archive, &status) == 0 else { return false }
            return !known.contains(signature(archive, Date(timeIntervalSince1970: Double(status.st_mtimespec.tv_sec))))
        }
    }

    private static func signature(_ path: String, _ date: Date) -> String { "\((path as NSString).lastPathComponent)|\(Int(date.timeIntervalSince1970))" }

    /// Mise à jour de macOS déjà repérée par le système. Aucun accès réseau.
    public static func pendingUpdate(file: String = "/Library/Preferences/com.apple.SoftwareUpdate.plist") -> String? {
        guard let data = FileManager.default.contents(atPath: file), let list = (try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?["RecommendedUpdates"] as? [[String: Any]] else { return nil }
        // Apple sépare le nom et le numéro par une espace insécable.
        let names = list.compactMap { ($0["Display Name"] as? String)?.replacingOccurrences(of: "\u{a0}", with: " ") }.filter { $0.hasPrefix("macOS") }
        let current = ProcessInfo.processInfo.operatingSystemVersion
        return names.first { name in
            let version = name.split(separator: " ").last.map { $0.split(separator: ".").compactMap { Int($0) } } ?? []
            return version.isEmpty || [current.majorVersion, current.minorVersion, current.patchVersion].lexicographicallyPrecedes(version + Array(repeating: 0, count: max(0, 3 - version.count)))
        }
    }
}
