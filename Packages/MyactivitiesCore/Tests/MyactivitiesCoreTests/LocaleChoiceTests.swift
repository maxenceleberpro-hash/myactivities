import Foundation
import Testing
@testable import MyactivitiesCore

/// La règle de langue est celle de macOS : la première langue de la liste que l'app connaît, sinon l'anglais.
@Suite struct LocaleChoiceTests {
    @Test(arguments: [
        (["fr"], "fr"),
        (["fr-CA"], "fr"),
        (["en"], "en"),
        (["en-GB"], "en"),
        (["de"], "en"),
        (["es", "it"], "en"),
        (["de", "fr"], "fr"),
        (["de", "en"], "en"),
        (["en", "fr"], "en"),
        ([], "en"),
    ])
    func choosesTheFirstKnownLanguage(preferred: [String], expected: String) {
        #expect(Localization.code(for: preferred) == expected)
    }

    @Test func localeFollowsTheOverride() {
        Localization.$override.withValue(Locale(identifier: "fr")) {
            #expect(Localization.isFrench)
        }
        Localization.$override.withValue(Locale(identifier: "de")) {
            #expect(!Localization.isFrench)
        }
    }
}
