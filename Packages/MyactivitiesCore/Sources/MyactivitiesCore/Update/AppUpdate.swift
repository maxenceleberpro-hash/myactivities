import Foundation
import Security

/// Version prête à installer, décrite par `version.json` à côté de son archive.
public struct AppUpdate: Codable, Sendable, Equatable {
    public var version: String
    public var build: Int
    /// Nom de l'archive, dans le même dossier.
    public var archive: String

    public init(version: String, build: Int, archive: String) { self.version = version; self.build = build; self.archive = archive }

    /// Version déposée dans le dossier, seulement si elle est plus récente que celle en cours.
    public static func available(in folder: URL, current: Int) -> AppUpdate? {
        guard let data = try? Data(contentsOf: folder.appending(path: "version.json")), let update = try? JSONDecoder().decode(AppUpdate.self, from: data),
              update.build > current, !update.archive.isEmpty, !update.archive.contains("/"),
              FileManager.default.fileExists(atPath: folder.appending(path: update.archive).path) else { return nil }
        return update
    }
}

public enum AppUpdateError: Error, Equatable {
    case unreadable
    /// Autre app, autre version, signature absente, modifiée ou d'une autre équipe.
    case untrusted
    case notWritable
}

public struct AppInstaller: Sendable {
    let identifier: String
    /// Exigence de signature au format d'Apple. nil : signature valide, sans contrôle de l'auteur (essais).
    let requirement: String?

    /// L'équipe est vérifiée, pas le nom du certificat : il changera si l'app est un jour distribuée.
    public init(identifier: String, team: String) {
        self.init(identifier: identifier, requirement: "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\"")
    }
    /// Équipe Apple qui a signé l'app en cours. nil si elle est signée localement.
    public static func currentTeam() -> String? {
        var running: SecCode?, code: SecStaticCode?, details: CFDictionary?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running, SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess else { return nil }
        return (details as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    init(identifier: String, requirement: String?) { self.identifier = identifier; self.requirement = requirement }

    /// Remplace l'app par la nouvelle version. En cas d'échec, l'app en place n'est pas modifiée.
    public func install(_ update: AppUpdate, from folder: URL, replacing target: URL) throws {
        let files = FileManager.default
        guard files.isWritableFile(atPath: target.path), files.isWritableFile(atPath: target.deletingLastPathComponent().path) else { throw AppUpdateError.notWritable }
        // Sur le même volume que l'app, pour un remplacement en une seule opération.
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? files.removeItem(at: work) }
        guard Shell.run("/usr/bin/ditto", ["-x", "-k", folder.appending(path: update.archive).path, work.path], timeout: 60) != nil,
              let app = try files.contentsOfDirectory(at: work, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }) else { throw AppUpdateError.unreadable }
        guard isTrusted(app, build: update.build) else { throw AppUpdateError.untrusted }
        _ = try files.replaceItemAt(target, withItemAt: app, options: .usingNewMetadataOnly)
    }

    func isTrusted(_ app: URL, build: Int) -> Bool {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier, (info["CFBundleVersion"] as? String).flatMap(Int.init) == build else { return false }
        var code: SecStaticCode?, rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        if let requirement { guard SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, rule != nil else { return false } }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), rule) == errSecSuccess
    }
}
