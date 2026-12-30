import Foundation
import Testing
@testable import MyactivitiesCore

@Suite struct AppUpdateTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "maj-\(UUID().uuidString)")
    private let id = "com.exemple.essai"

    /// Petite app signée sans certificat.
    private func makeApp(_ folder: String, build: Int, id: String? = nil) throws -> URL {
        let app = root.appending(path: "\(folder)/Essai.app"), macOS = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id ?? self.id, "CFBundleVersion": "\(build)", "CFBundleExecutable": "Essai", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: macOS.appending(path: "Essai").path)
        #expect(Shell.run("/usr/bin/codesign", ["-f", "-s", "-", app.path], timeout: 20) != nil)
        return app
    }
    private func publish(_ app: URL, build: Int) throws -> (AppUpdate, URL) {
        let folder = root.appending(path: "depot"), update = AppUpdate(version: "2.0", build: build, archive: "Essai.zip")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, folder.appending(path: update.archive).path], timeout: 20) != nil)
        try JSONEncoder().encode(update).write(to: folder.appending(path: "version.json"))
        return (update, folder)
    }
    private func build(of app: URL) -> String? { NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleVersion"] as? String }

    @Test func seulementUneVersionPlusRecente() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(AppUpdate.available(in: root, current: 1) == nil)
        let (update, folder) = try publish(makeApp("neuve", build: 5), build: 5)
        #expect(AppUpdate.available(in: folder, current: 4) == update)
        #expect(AppUpdate.available(in: folder, current: 5) == nil)
        #expect(AppUpdate.available(in: folder, current: 6) == nil)
        try JSONEncoder().encode(AppUpdate(version: "2", build: 9, archive: "../Essai.zip")).write(to: folder.appending(path: "version.json"))
        #expect(AppUpdate.available(in: folder, current: 1) == nil)
    }

    @Test func remplaceLApp() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let target = try makeApp("installee", build: 1), (update, folder) = try publish(makeApp("neuve", build: 2), build: 2)
        try AppInstaller(identifier: id, requirement: nil).install(update, from: folder, replacing: target)
        #expect(build(of: target) == "2")
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path) == ["Essai.app"])
    }

    @Test func refuseSansToucherALAppEnPlace() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let target = try makeApp("installee", build: 1), installer = AppInstaller(identifier: id, requirement: nil)
        // Modifiée après signature.
        let altered = try makeApp("alteree", build: 2)
        try FileManager.default.removeItem(at: altered.appending(path: "Contents/MacOS/Essai"))
        try FileManager.default.copyItem(atPath: "/usr/bin/false", toPath: altered.appending(path: "Contents/MacOS/Essai").path)
        // Autre app, puis version différente de celle annoncée.
        for (app, build) in [(altered, 2), (try makeApp("autre", build: 2, id: "com.exemple.autre"), 2), (try makeApp("menteuse", build: 1), 2)] {
            let (update, folder) = try publish(app, build: build)
            #expect(throws: AppUpdateError.untrusted) { try installer.install(update, from: folder, replacing: target) }
        }
        // Bonne app, mais signée par quelqu'un d'autre.
        let (update, folder) = try publish(makeApp("neuve", build: 2), build: 2)
        #expect(throws: AppUpdateError.untrusted) { try AppInstaller(identifier: id, team: "ABCDE12345").install(update, from: folder, replacing: target) }
        // Archive abîmée.
        try Data("rien".utf8).write(to: folder.appending(path: update.archive))
        #expect(throws: AppUpdateError.unreadable) { try installer.install(update, from: folder, replacing: target) }
        #expect(build(of: target) == "1")
        #expect(installer.isTrusted(target, build: 1))
    }
}
