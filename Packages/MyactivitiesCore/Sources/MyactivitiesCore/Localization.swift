import Foundation

/// Langue des textes du diagnostic, en français ou en anglais.
///
/// Suit la langue de macOS : une langue qui n'existe pas tombe sur le français, langue de développement.
/// La ligne de commande et le JSON ne passent pas par ici : ils restent en anglais.
public enum Localization {
    /// Langue imposée à une tâche, pour les essais. nil : celle de macOS.
    @TaskLocal public static var override: Locale?

    public static var locale: Locale {
        if let override { return override }
        let code = Bundle.preferredLocalizations(from: ["fr", "en"]).first ?? "fr"
        return Locale(identifier: code)
    }

    /// Le français a ses conventions : virgule décimale, « Go », espace avant le pourcentage.
    public static var isFrench: Bool { locale.language.languageCode?.identifier == "fr" }
}

/// Texte traduisible. La clé est le texte français ; chaque interpolation devient un « %@ » dans la clé,
/// comme dans le catalogue `Localizable.xcstrings`.
///
/// Le type ne passe pas par `String(localized:)` : pour ce paquet, Foundation ne choisit pas toujours la langue
/// demandée. Le texte est lu directement dans le dossier `fr.lproj` ou `en.lproj`.
public struct L10n: ExpressibleByStringInterpolation {
    let key: String
    let arguments: [String]

    public init(stringLiteral value: String) {
        key = value
        arguments = []
    }

    public init(stringInterpolation: Interpolation) {
        key = stringInterpolation.key
        arguments = stringInterpolation.arguments
    }

    /// Clé construite à l'exécution, par exemple un nom de rôle.
    init(key: String) {
        self.key = key
        arguments = []
    }

    public struct Interpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ literal: String) {
            key += literal
        }

        public mutating func appendInterpolation<T: CustomStringConvertible>(_ value: T) {
            key += "%@"
            arguments.append(value.description)
        }
    }
}

/// Texte du catalogue du paquet, dans la langue de `Localization.locale`.
public func tr(_ text: L10n) -> String {
    let translated = Catalog.value(for: text.key)
    let parts = translated.components(separatedBy: "%@")
    var result = ""
    for (index, part) in parts.enumerated() {
        result += part
        if index < parts.count - 1, index < text.arguments.count {
            result += text.arguments[index]
        }
    }
    return result
}

/// Même chose pour un texte qui ne vient pas d'un littéral, par exemple un nom de rôle.
func tr(key: String) -> String {
    tr(L10n(key: key))
}

private enum Catalog {
    static func value(for key: String) -> String {
        let language = Localization.isFrench ? "fr" : "en"
        guard let path = Bundle.module.path(forResource: language, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}
