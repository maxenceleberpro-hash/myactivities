import Foundation
import Testing
@testable import MyactivitiesCore

/// Fixe la langue des textes pendant un test, indépendamment de la langue du Mac.
struct Language: SuiteTrait, TestTrait, TestScoping {
    let locale: Locale
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await Localization.$override.withValue(locale) { try await function() }
    }
}

extension Trait where Self == Language {
    static var french: Self { Language(locale: Locale(identifier: "fr")) }
    static var english: Self { Language(locale: Locale(identifier: "en")) }
}
