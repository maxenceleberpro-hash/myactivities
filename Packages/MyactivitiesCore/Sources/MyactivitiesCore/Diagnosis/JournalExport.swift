import Foundation

extension Diagnosis {
    /// Tableau de la période, pour un tableur.
    /// Français : point-virgule entre les colonnes et virgule décimale, comme Numbers ou Excel réglés en français.
    /// Anglais : virgule entre les colonnes et point décimal, comme Excel réglé en anglais. Dans les deux cas, UTF-8 avec la marque
    /// de début, sinon les accents sont mal lus.
    /// Tout ce que le journal a gardé y figure, sans la limite de lignes de l'écran.
    public func journalCSV(_ digest: JournalDigest) -> String {
        let live = Set(items.map(Journal.key)), span = max(digest.measured, 1)
        let separator = Localization.isFrench ? ";" : ","
        var lines = [[tr("Élément"), tr("Catégorie"), tr("Constat"), tr("Temps de calcul (s)"), tr("Mémoire moyenne (Mo)"), tr("Temps au premier plan (min)")]]
        let kept = digest.entries.filter { $0.value.kind == .detached || $0.value.cpu >= Journal.usefulCPU || $0.value.memory / span >= Journal.usefulMemory }
        var shown = 0.0
        for (key, entry) in kept.sorted(by: { $0.value.cpu != $1.value.cpu ? $0.value.cpu > $1.value.cpu : $0.key < $1.key }) {
            shown += entry.cpu
            let category = entry.kind == .system ? "macOS" : entry.isBackground ? tr("En arrière-plan") : tr("Utilisé")
            lines.append([Self.title(entry), category, Self.finding(entry) + (live.contains(key) ? "" : tr(" · arrêté")),
                          Format.decimal(entry.cpu, digits: 1), Format.decimal(entry.memory / span / 1_048_576, digits: 0), Format.decimal(entry.front / 60, digits: 1)])
        }
        if digest.busy > shown { lines.append([tr("Non attribué"), "macOS", tr("Noyau, petits processus et tâches brèves"), Format.decimal(digest.busy - shown, digits: 1), "", ""]) }
        return "\u{feff}" + lines.map { $0.map { Self.cell($0, separator: separator) }.joined(separator: separator) }.joined(separator: "\r\n") + "\r\n"
    }

    static func cell(_ text: String, separator: String) -> String {
        // Un nom qui commence ainsi serait pris pour une formule par le tableur.
        let safe = text.first.map { "=+-@".contains($0) } == true ? "'" + text : text
        return safe.contains { separator.contains($0) || "\"\r\n".contains($0) } ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
    }
}
