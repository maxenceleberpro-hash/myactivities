import CoreGraphics
import Darwin
import Foundation
import Synchronization
import Testing
@testable import MyactivitiesCore

struct DiskScanTests {
    /// Dossier d'essai, effacé à la fin du test.
    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "myactivities-essai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }

    private func fill(_ url: URL, _ size: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(count: size)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, size) }
        try data.write(to: url)
    }

    @Test func measuresLikeDu() async throws {
        try await withFolder { folder in
            try fill(folder.appending(path: "gros/un.bin"), 3_000_000)
            try fill(folder.appending(path: "gros/dedans/deux.bin"), 2_000_000)
            for index in 0..<20 { try fill(folder.appending(path: "petits/\(index).txt"), 5000) }
            let scan = try #require(await DiskScanner.scan(folder.path)), output = try #require(Shell.run("/usr/bin/du", ["-skx", folder.path], timeout: 20))
            #expect(scan.root.bytes / 1024 == UInt64(output.split(separator: "\t")[0]))
            #expect(scan.root.files == 22 && scan.unreadCount == 0)
            // Un dossier de petits fichiers est compté sans être nommé.
            #expect(scan.root.children.map(\.name) == ["gros"] && scan.root.smallCount == 20)
            #expect(scan.root.children[0].children.map(\.name) == ["un.bin", "dedans"])
            func isWhole(_ node: DiskNode) -> Bool { !node.isFolder || (node.children.reduce(node.small) { $0 + $1.bytes } == node.bytes && node.children.allSatisfy(isWhole)) }
            #expect(isWhole(scan.root))
        }
    }

    @Test func countsRealSpaceOnce() async throws {
        try await withFolder { folder in
            let original = folder.appending(path: "original.bin")
            try fill(original, 2_000_000)
            #expect(link(original.path, folder.appending(path: "lien.bin").path) == 0)
            #expect(symlink("/System", folder.appending(path: "raccourci").path) == 0)
            // Fichier annoncé à 200 Mo, mais presque vide.
            let hollow = open(folder.appending(path: "creux.raw").path, O_CREAT | O_WRONLY, 0o600)
            #expect(ftruncate(hollow, 200_000_000) == 0)
            close(hollow)
            let scan = try #require(await DiskScanner.scan(folder.path))
            #expect(scan.root.bytes < 2_200_000 && scan.root.children.count == 1 && scan.large.isEmpty)
        }
    }

    @Test func reportsWhatItCouldNotRead() async throws {
        try await withFolder { folder in
            try fill(folder.appending(path: "ferme/a.bin"), 2_000_000)
            try fill(folder.appending(path: "saute/b.bin"), 2_000_000)
            try fill(folder.appending(path: "ouvert/c.bin"), 2_000_000)
            let locked = folder.appending(path: "ferme").path
            chmod(locked, 0)
            defer { chmod(locked, 0o700) }
            let scan = try #require(await DiskScanner.scan(folder.path, skipping: [folder.path + "/saute"]))
            #expect(Set(scan.unread) == [locked, folder.path + "/saute"] && scan.unreadCount == 2)
            #expect(scan.root.children.map(\.name) == ["ouvert"])
        }
    }

    @Test func listsLargeFiles() async throws {
        try await withFolder { folder in
            try fill(folder.appending(path: "films/vacances.mov"), 51_000_000)
            try fill(folder.appending(path: "films/court.mov"), 1_500_000)
            let scan = try #require(await DiskScanner.scan(folder.path))
            #expect(scan.large.map(\.name) == ["vacances.mov"] && scan.large[0].kind == .video && scan.large[0].path == folder.path + "/films/vacances.mov")
        }
    }

    @Test func stopsWhenCancelled() async throws {
        let seen = Atomic(false)
        let task = Task { await DiskScanner.scan("/System/Library") { _ in seen.store(true, ordering: .relaxed) } }
        for _ in 0..<200 where !seen.load(ordering: .relaxed) { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        let start = ContinuousClock.now
        #expect(await task.value == nil)
        #expect(start.duration(to: .now) < .seconds(1))
        #expect(await DiskScanner.scan("/dossier/introuvable") == nil)
    }

    @Test func recognisesKinds() {
        let names = ["a.mp4", "b.HEIC", "c.wav", "Docker.raw", "d.zip", "e.dmg", "f.pdf", "sans extension", "g.sqlite"]
        #expect(names.map(FileKind.init(name:)) == [.video, .image, .audio, .archive, .archive, .archive, .document, .other, .other])
    }

    @Test(arguments: [CGRect(x: 10, y: 20, width: 600, height: 400), CGRect(x: 0, y: 0, width: 90, height: 700)])
    func blocksMatchSizes(area: CGRect) {
        let values: [Double] = [500, 300, 120, 80, 40, 40, 12, 5, 1], blocks = Treemap.layout(values, in: area)
        let unit = Double(area.width * area.height) / values.reduce(0, +)
        #expect(blocks.count == values.count)
        for (index, block) in blocks.enumerated() {
            #expect(abs(Double(block.width * block.height) - values[index] * unit) < 0.01)
            #expect(area.insetBy(dx: -0.01, dy: -0.01).contains(block))
            for other in blocks[(index + 1)...] {
                let shared = block.intersection(other)
                #expect(shared.isNull || shared.width * shared.height < 0.01)
            }
        }
        #expect(Treemap.layout([], in: area).isEmpty && Treemap.layout([0, 0], in: area).allSatisfy { $0.isEmpty })
    }
}
