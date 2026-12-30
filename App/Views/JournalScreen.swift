import MyactivitiesCore
import ServiceManagement
import SwiftUI

extension JournalPeriod {
    var title: String { switch self { case .hour: String(localized: "Cette heure"); case .today: String(localized: "Aujourd’hui"); case .week: String(localized: "7 jours") } }
}

/// Ce qui a vraiment consommé sur la période. L'ordre ne change pas pendant la lecture : il est recalculé à l'ouverture et à chaque choix.
struct JournalScreen: View {
    let model: AppModel
    let close: () -> Void

    var body: some View {
        @Bindable var model = model
        DetailHeader(title: String(localized: "Journal"), subtitle: subtitle) { model.show(.menu) }
        VStack(spacing: 6) {
            Picker("Période", selection: $model.journalPeriod) { ForEach(JournalPeriod.allCases, id: \.self) { Text($0.title).tag($0) } }
            Picker("Ressource", selection: $model.journalByMemory) { Text("Processeur").tag(false); Text("Mémoire").tag(true) }
        }
        .pickerStyle(.segmented).buttonSizing(.flexible).labelsHidden()

        FittingScroll(limit: PanelView.listLimit - 110) {
            VStack(spacing: 10) {
                if let journal = model.journal {
                    if journal.sections.isEmpty {
                        Text("Aucune consommation notable pour l’instant").font(.system(size: 13)).foregroundStyle(.soft).frame(maxWidth: .infinity, minHeight: 60).card()
                    }
                    ForEach(journal.sections) { JournalCard(section: $0, unit: model.journalByMemory ? String(localized: "Mémoire moyenne") : String(localized: "Temps de calcul"), model: model) }
                } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 60) }
            }
        }

        HStack(spacing: 0) {
            FooterLink(title: "Ouverture et extensions…") { SMAppService.openSystemSettingsLoginItems() }.help("Réglages Système : apps et services lancés automatiquement")
            Spacer()
            // Le menu se ferme : la fenêtre d'enregistrement passerait derrière lui.
            FooterLink(title: "Exporter…") { close(); model.exportJournal() }.help("Enregistrer la période affichée dans un tableau CSV").disabled(model.journal?.sections.isEmpty ?? true)
        }
    }

    private var subtitle: String {
        guard let journal = model.journal else { return String(localized: "Lecture en cours") }
        if journal.measured < 60 { return String(localized: "La mesure vient de commencer") }
        // En peu de temps, presque tout semble inutilisé.
        let measured = Format.time(journal.measured)
        return journal.measured < 3600 ? String(localized: "\(measured) de mesure, résultats partiels") : String(localized: "\(measured) de mesure, veille exclue")
    }
}

private struct JournalCard: View {
    let section: JournalSection
    let unit: String
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(section.title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(unit)
            }
            .font(.system(size: 11)).foregroundStyle(.soft).padding(.bottom, 3)
            ForEach(section.rows) { JournalLine(line: $0, model: model) }
        }
        .padding(EdgeInsets(top: 9, leading: 11, bottom: 5, trailing: 11))
        .card()
    }
}

/// Une ligne, et au clic les processus qui la composent.
private struct JournalLine: View {
    let line: JournalRow
    let model: AppModel

    var body: some View {
        let isOpen = model.journalExpanded.contains(line.id)
        VStack(spacing: 0) {
            RowView(row: line.row, model: model, disclosure: line.parts.isEmpty ? nil : isOpen)
                .onTapGesture { if !line.parts.isEmpty { model.toggleJournal(line.id) } }
                .accessibilityAction(named: isOpen ? "Masquer les processus" : "Afficher les processus") { model.toggleJournal(line.id) }
            if isOpen {
                VStack(spacing: 3) {
                    ForEach(line.parts) { part in
                        HStack {
                            Text(part.name).lineLimit(1).truncationMode(.middle).help(part.name).frame(maxWidth: .infinity, alignment: .leading)
                            Text(part.value).monospacedDigit().fixedSize()
                        }
                    }
                }
                .font(.system(size: 11)).foregroundStyle(.soft).padding(EdgeInsets(top: 0, leading: 35, bottom: 7, trailing: 0))
            }
        }
    }
}
