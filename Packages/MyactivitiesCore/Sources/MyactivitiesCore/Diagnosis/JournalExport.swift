import Foundation

extension Diagnosis {
    /// Tableau de la période, pour Numbers ou Excel réglés en français : point-virgule entre les colonnes, virgule décimale.
    /// Tout ce que le journal a gardé y figure, sans la limite de lignes de l'écran.
    public func journalCSV(_ digest: JournalDigest) -> String {
        let live = Set(items.map(Journal.key)), span = max(digest.measured, 1)
        var lines = [["Élément", "Catégorie", "Constat", "Temps de calcul (s)", "Mémoire moyenne (Mo)", "Temps au premier plan (min)"]]
        let kept = digest.entries.filter { $0.value.kind == .detached || $0.value.cpu >= Journal.usefulCPU || $0.value.memory / span >= Journal.usefulMemory }
        var shown = 0.0
        for (key, entry) in kept.sorted(by: { $0.value.cpu != $1.value.cpu ? $0.value.cpu > $1.value.cpu : $0.key < $1.key }) {
            shown += entry.cpu
            let category = entry.kind == .system ? "macOS" : entry.isBackground ? "En arrière-plan" : "Utilisé"
            lines.append([Self.title(entry), category, Self.finding(entry) + (live.contains(key) ? "" : " · arrêté"),
                          Format.decimal(entry.cpu, digits: 1), Format.decimal(entry.memory / span / 1_048_576, digits: 0), Format.decimal(entry.front / 60, digits: 1)])
        }
        if digest.busy > shown { lines.append(["Non attribué", "macOS", "Noyau, petits processus et tâches brèves", Format.decimal(digest.busy - shown, digits: 1), "", ""]) }
        // La marque de début indique l'UTF-8 à Excel, sinon les accents sont illisibles.
        return "\u{feff}" + lines.map { $0.map(Self.cell).joined(separator: ";") }.joined(separator: "\r\n") + "\r\n"
    }

    static func cell(_ text: String) -> String {
        // Un nom qui commence ainsi serait pris pour une formule par le tableur.
        let safe = text.first.map { "=+-@".contains($0) } == true ? "'" + text : text
        return safe.contains { ";\"\r\n".contains($0) } ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
    }
}
