import AppKit
import MyactivitiesCore
import SwiftUI

struct DetailHeader: View {
    let title: String
    let subtitle: String
    let back: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            RoundButton(symbol: "chevron.left", label: "Retour", action: back)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.soft)
            }
        }
        .padding(EdgeInsets(top: 1, leading: 2, bottom: 0, trailing: 2))
    }
}

/// Choix des sessions Claude Code ou des simulateurs à arrêter.
struct ChoiceScreen: View {
    let model: AppModel

    var body: some View {
        let choices = model.choices, selected = model.selectedChoices, ids = Set(selected.map(\.id)), simulators = model.screen == .simulators
        DetailHeader(title: simulators ? "Simulateurs" : "Sessions Claude Code", subtitle: summary(choices, selected)) { model.show(.menu) }
        FittingScroll(limit: PanelView.listLimit) {
            VStack(spacing: 0) {
                ForEach(choices) { choice in
                    Toggle(isOn: Binding(get: { ids.contains(choice.id) }, set: { _ in model.toggle(choice) })) {
                        HStack {
                            TwoLines(title: choice.title, subtitle: choice.subtitle).frame(maxWidth: .infinity, alignment: .leading)
                            Text(choice.value).monospacedDigit().foregroundStyle(.soft)
                        }
                        .padding(.leading, 5).frame(minHeight: 40).contentShape(.rect)
                    }
                    .toggleStyle(.checkbox)
                    .hoverHighlight(.rect(cornerRadius: 10), strength: 0.06, inset: 6)
                }
            }
            .font(.system(size: 13))
            .padding(EdgeInsets(top: 4, leading: 11, bottom: 4, trailing: 11))
            .card()
        }
        HStack {
            if choices.contains(where: { $0.inactive }) { PanelButton(title: simulators ? "Sélectionner les inactifs" : "Sélectionner les inactives") { model.selectInactive() } }
            Spacer()
            PanelButton(title: (simulators ? "Éteindre" : "Arrêter") + (selected.isEmpty ? "…" : " (\(selected.count))…"), prominent: !selected.isEmpty) { model.stopSelection() }.disabled(selected.isEmpty)
        }
        .padding(EdgeInsets(top: 0, leading: 2, bottom: 2, trailing: 2))
    }

    private func summary(_ choices: [Choice], _ selected: [Choice]) -> String {
        guard !selected.isEmpty else {
            let inactive = choices.count { $0.inactive }
            return model.screen == .simulators ? Format.count(choices.count, "allumé", "allumés") : "\(Format.count(choices.count, "ouverte", "ouvertes")), \(Format.count(inactive, "inactive", "inactives"))"
        }
        let gain = selected.reduce(0) { $0 + $1.gain }
        return "Sélection : " + (model.countsMemory ? Format.memory(UInt64(gain)) + " de mémoire" : Format.percent(gain) + " du processeur")
    }
}

struct RestartScreen: View {
    let model: AppModel

    var body: some View {
        let storage = model.diagnosis.storage, archives = storage.unsavedArchives
        DetailHeader(title: "Redémarrage conseillé", subtitle: SystemReader.bootDate().map { "Dernier démarrage \($0.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "fr"))))" } ?? "") { model.show(.menu) }
        VStack(spacing: 0) {
            if let update = model.diagnosis.pendingUpdate { line("Mise à jour en attente", update) }
            if let temporary = storage.temporary {
                line("Fichiers temporaires", "jusqu’à \(Format.disk(temporary.bytes))")
                line("Mesuré", measured(temporary.date))
            } else { line("Fichiers temporaires", "calcul en cours") }
        }
        .padding(EdgeInsets(top: 4, leading: 11, bottom: 4, trailing: 11))
        .card()

        if !storage.folders.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Dossiers les plus volumineux").font(.system(size: 11, weight: .semibold)).foregroundStyle(.soft).padding(.bottom, 2)
                ForEach(storage.folders) { folder in
                    HStack {
                        Text(folder.path).lineLimit(1).truncationMode(.middle).help(folder.path).frame(maxWidth: .infinity, alignment: .leading)
                        Text(Format.disk(folder.bytes)).monospacedDigit().foregroundStyle(.soft).fixedSize()
                    }
                    .font(.system(size: 12)).frame(minHeight: 28)
                }
            }
            .padding(EdgeInsets(top: 9, leading: 11, bottom: 5, trailing: 11))
            .card()
        }

        if !archives.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18)).foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Format.count(archives.count, "archive Xcode sera supprimée", "archives Xcode seront supprimées"))").font(.system(size: 13, weight: .semibold))
                    Text(archiveDetail(archives)).font(.system(size: 12)).foregroundStyle(.soft).fixedSize(horizontal: false, vertical: true)
                    PanelButton(title: "Afficher dans le Finder", prominent: true) { NSWorkspace.shared.activateFileViewerSelecting(archives.map { URL(filePath: $0) }) }.padding(.top, 7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(11)
            .card()
        }

        HStack(spacing: 8) {
            Spacer()
            PanelButton(title: "Plus tard") { model.show(.menu) }
            PanelButton(title: "Redémarrer…", busy: model.pending.contains("restart")) { model.requestRestart() }
        }
        .padding(EdgeInsets(top: 0, leading: 2, bottom: 2, trailing: 2))
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack { Text(title); Spacer(); Text(value).foregroundStyle(.soft) }.font(.system(size: 13)).frame(minHeight: 34)
    }

    private func measured(_ date: Date) -> String {
        let hour = date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "fr")))
        return Calendar.current.isDateInToday(date) ? "aujourd’hui à \(hour)" : "\(date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "fr")))) à \(hour)"
    }

    private func archiveDetail(_ archives: [String]) -> String {
        let names = Dictionary(grouping: archives) { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension.split(separator: "-").first.map(String.init) ?? "" }
        let list = names.sorted { $0.value.count > $1.value.count }.prefix(3).map { "\($0.key) (\($0.value.count))" }.joined(separator: ", ")
        return "\(list). \(archives.count > 1 ? "Elles se trouvent" : "Elle se trouve") dans le dossier temporaire et aucune autre copie n’a été trouvée."
    }
}
