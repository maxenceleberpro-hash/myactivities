import Darwin
import Foundation
import Synchronization
import UniformTypeIdentifiers

/// Élément mesuré : un dossier, ou un fichier assez gros pour être nommé.
public final class DiskNode: Sendable, Identifiable {
    public let name: String
    /// Place réellement occupée sur le disque, comme `du`.
    public let bytes: UInt64
    public let isFolder: Bool
    /// Du plus gros au plus petit.
    public let children: [DiskNode]
    /// Contenu trop petit pour être nommé un par un.
    public let small: UInt64
    public let smallCount: Int
    public let files: Int

    public init(name: String, bytes: UInt64, isFolder: Bool, children: [DiskNode] = [], small: UInt64 = 0, smallCount: Int = 0, files: Int = 1) {
        self.name = name; self.bytes = bytes; self.isFolder = isFolder; self.children = children; self.small = small; self.smallCount = smallCount; self.files = files
    }
}

public enum FileKind: String, Sendable, CaseIterable {
    case video, image, audio, archive, document, other

    public init(name: String) {
        let ending = (name as NSString).pathExtension.lowercased()
        if ["raw", "img", "vmdk", "qcow2", "xz", "zst", "7z", "rar", "tgz", "ipa", "xip"].contains(ending) { self = .archive; return }
        guard !ending.isEmpty, let type = UTType(filenameExtension: ending) else { self = .other; return }
        self = if type.conforms(to: .audiovisualContent), !type.conforms(to: .audio) { .video } else if type.conforms(to: .audio) { .audio } else if type.conforms(to: .image) { .image } else if type.conforms(to: .archive) || type.conforms(to: .diskImage) { .archive } else if type.conforms(to: .text) || type.conforms(to: .pdf) || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet) || type.conforms(to: .compositeContent) { .document } else { .other }
    }
}

public struct LargeFile: Sendable, Equatable, Identifiable {
    public let path: String
    public let bytes: UInt64
    public let modified: Date
    public let kind: FileKind
    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public init(path: String, bytes: UInt64, modified: Date) { self.path = path; self.bytes = bytes; self.modified = modified; kind = FileKind(name: path) }
}

public struct DiskScan: Sendable {
    public let path: String
    public let root: DiskNode
    /// Du plus gros au plus petit.
    public let large: [LargeFile]
    /// Dossiers que macOS n'a pas laissé lire, ou laissés de côté. La liste est limitée, pas le compte.
    public let unread: [String]
    public let unreadCount: Int
    public let date: Date

    public init(path: String, root: DiskNode, large: [LargeFile], unread: [String], unreadCount: Int, date: Date) {
        self.path = path; self.root = root; self.large = large; self.unread = unread; self.unreadCount = unreadCount; self.date = date
    }
}

/// Parcourt un dossier sans rien modifier. Rien ici ne sait supprimer, déplacer ou écrire un fichier.
public enum DiskScanner {
    public struct Progress: Sendable, Equatable {
        public var files = 0
        public var bytes: UInt64 = 0
        public var folder = ""
        public init() {}
    }

    public static let home = NSHomeDirectory()
    /// Volume des données : « / » ne montre que le système.
    public static let wholeDisk = "/System/Volumes/Data"

    /// En dessous, un élément est compté dans le reste de son dossier : un Mac contient des millions de petits fichiers.
    public static let namedSize: UInt64 = 1_000_000
    public static let largeSize: UInt64 = 50_000_000

    /// macOS réserve cette base aux apps qui ont l'accès complet au disque. L'ouvrir n'affiche aucune demande.
    public static var hasFullAccess: Bool {
        let file = open(home + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        guard file >= 0 else { return false }
        close(file)
        return true
    }

    /// Sans l'accès complet, chacun de ces dossiers provoquerait une demande d'autorisation, parfois une par app.
    public static var protectedFolders: Set<String> {
        let folders = ["Library/Containers", "Library/Group Containers", "Library/Daemon Containers", "Library/Calendars", "Library/Reminders", "Library/Application Support/AddressBook", "Library/CloudStorage", "Library/Mobile Documents", "Pictures/Photos Library.photoslibrary", "Pictures/Photothèque.photoslibrary", "Music/Music", "Movies/TV", "Library/HomeKit", "Library/Photos"]
        return Set(folders.flatMap { ["\(home)/\($0)", "\(wholeDisk)\(home)/\($0)"] })
    }

    /// Lancée hors des mesures de l'app, qui continuent pendant ce temps. nil si elle est annulée ou si le dossier est introuvable.
    public static func scan(_ path: String, skipping skipped: Set<String> = [], progress: @escaping @Sendable (Progress) -> Void = { _ in }) async -> DiskScan? {
        let cancelled = Flag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async { continuation.resume(returning: walk(path, skipping: skipped, cancelled: cancelled, progress: progress)) }
            }
        } onCancel: { cancelled.raise() }
    }

    final class Flag: Sendable {
        private let value = Atomic(false)
        func raise() { value.store(true, ordering: .relaxed) }
        var isRaised: Bool { value.load(ordering: .relaxed) }
    }

    private struct Folder {
        let name: String, level: Int
        var bytes: UInt64 = 0, small: UInt64 = 0
        var files = 0, smallCount = 0
        var children: [DiskNode] = []

        mutating func add(_ node: DiskNode) {
            bytes += node.bytes; files += node.files
            if node.bytes >= DiskScanner.namedSize { children.append(node) } else { small += node.bytes; smallCount += node.files }
        }
        mutating func addFile(_ size: UInt64, name: () -> String) {
            bytes += size; files += 1
            if size >= DiskScanner.namedSize { children.append(DiskNode(name: name(), bytes: size, isFolder: false)) } else { small += size; smallCount += 1 }
        }
        var node: DiskNode {
            DiskNode(name: name, bytes: bytes, isFolder: true, children: children.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }, small: small, smallCount: smallCount, files: files)
        }
    }

    private static func walk(_ root: String, skipping skipped: Set<String>, cancelled: Flag, progress: (Progress) -> Void) -> DiskScan? {
        // Un fichier resté dans iCloud ne doit pas être téléchargé parce qu'on l'a mesuré.
        let policy = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { if policy >= 0 { setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, policy) } }

        guard let start = strdup(root) else { return nil }
        defer { free(start) }
        var paths: [UnsafeMutablePointer<CChar>?] = [start, nil]
        guard let stream = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return nil }
        defer { fts_close(stream) }

        var open: [Folder] = [], finished: DiskNode?
        var large: [LargeFile] = [], unread: [String] = [], unreadCount = 0
        var linked: Set<UInt64> = [], state = Progress(), step = 0, told = ContinuousClock.now

        func missed(_ path: String) { unreadCount += 1; if unread.count < 200 { unread.append(path) } }
        func close(_ level: Int) {
            guard let folder = open.last, folder.level == level else { return }
            open.removeLast()
            if open.isEmpty { finished = folder.node } else { open[open.count - 1].add(folder.node) }
        }

        while let entry = fts_read(stream) {
            step += 1
            if step % 512 == 0 {
                if cancelled.isRaised { return nil }
                if told.duration(to: .now) > .milliseconds(200) {
                    told = .now
                    state.folder = String(cString: entry.pointee.fts_path)
                    progress(state)
                }
            }
            let info = Int32(entry.pointee.fts_info), level = Int(entry.pointee.fts_level)
            var path: String { String(cString: entry.pointee.fts_path) }
            var name: String { (path as NSString).lastPathComponent }
            switch info {
            case FTS_DP: close(level); continue
            case FTS_DNR: missed(path); close(level); continue
            case FTS_ERR, FTS_NS: missed(path); continue
            case FTS_DC: continue
            default: break
            }
            guard let status = entry.pointee.fts_statp?.pointee else { continue }
            let size = UInt64(max(status.st_blocks, 0)) * 512
            state.bytes += size
            if info == FTS_D {
                var folder = Folder(name: name, level: level)
                folder.bytes = size; folder.small = size
                open.append(folder)
                if status.st_flags & UInt32(SF_DATALESS) != 0 { fts_set(stream, entry, FTS_SKIP) } else if !skipped.isEmpty, skipped.contains(path) { missed(path); fts_set(stream, entry, FTS_SKIP) }
                continue
            }
            // Un fichier à plusieurs liens ne compte qu'une fois.
            if status.st_nlink > 1, !linked.insert(status.st_ino).inserted { state.bytes -= size; continue }
            state.files += 1
            if open.isEmpty { finished = DiskNode(name: name, bytes: size, isFolder: false) } else { open[open.count - 1].addFile(size) { name } }
            if size >= largeSize { large.append(LargeFile(path: path, bytes: size, modified: Date(timeIntervalSince1970: Double(status.st_mtimespec.tv_sec)))) }
        }
        guard !cancelled.isRaised, let finished else { return nil }
        return DiskScan(path: root, root: finished, large: large.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path }, unread: unread, unreadCount: unreadCount, date: Date())
    }
}
