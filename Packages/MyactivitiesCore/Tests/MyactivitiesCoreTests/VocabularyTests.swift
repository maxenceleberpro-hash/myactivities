import Foundation
import Testing
@testable import MyactivitiesCore

/// Une même phrase française a la même traduction anglaise dans l'app (catalogue App) et dans le paquet.
/// Le test lit le catalogue du dépôt : il échoue si les deux tables divergent.
@Suite struct VocabularyTests {
    @Test func sharedTextsHaveTheSameEnglish() throws {
        // Ce fichier est Packages/MyactivitiesCore/Tests/MyactivitiesCoreTests/VocabularyTests.swift : cinq niveaux jusqu'à la racine.
        let root = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "App/Localizable.xcstrings"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: Any])

        var app: [String: String] = [:]
        for (key, value) in strings {
            guard let entry = value as? [String: Any],
                  let localizations = entry["localizations"] as? [String: Any],
                  let english = localizations["en"] as? [String: Any],
                  let unit = english["stringUnit"] as? [String: Any],
                  let text = unit["value"] as? String else { continue }
            app[key] = text
        }

        let common = app.keys.filter { EnglishText.table[$0] != nil }.sorted()
        #expect(common.count > 40, "les deux tables doivent partager des textes")
        for key in common {
            #expect(app[key] == EnglishText.table[key], "« \(key) » : app « \(app[key] ?? "") », paquet « \(EnglishText.table[key] ?? "") »")
        }
    }
}
