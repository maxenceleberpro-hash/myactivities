import AppKit
import MyactivitiesCore
import SwiftUI

struct PanelView: View {
    static let width: CGFloat = 372
    static let cornerRadius: CGFloat = 28
    let model: AppModel
    let openSettings: () -> Void
    let openStorage: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.screen {
            case .menu: MenuScreen(model: model, openSettings: openSettings, openStorage: openStorage, close: close)
            case .sessions, .simulators: ChoiceScreen(model: model)
            case .restart: RestartScreen(model: model)
            case .journal: JournalScreen(model: model, close: close)
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .overlay { if model.isAsking { Color.black.opacity(0.26).transition(.opacity) } }
        .animation(.easeOut(duration: 0.15), value: model.isAsking)
    }

    /// Place disponible pour les listes, sous la barre des menus.
    static var listLimit: CGFloat { max((NSScreen.main?.visibleFrame.height ?? 800) - 200, 300) }
}

private struct MenuScreen: View {
    let model: AppModel
    let openSettings: () -> Void
    let openStorage: () -> Void
    let close: () -> Void

    var body: some View {
        let report = model.report
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(report.title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(report.detail).font(.system(size: 12)).foregroundStyle(.soft).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RoundButton(symbol: "gearshape", label: "Réglages", action: openSettings)
        }
        .padding(EdgeInsets(top: 3, leading: 6, bottom: 0, trailing: 2))

        HStack(spacing: 8) {
            ForEach(report.gauges) { gauge in GaugeTile(gauge: gauge, selected: report.selection == gauge.resource) { model.select(gauge.resource) } }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.gaugesFrame = $0 }

        FittingScroll(limit: PanelView.listLimit - 90) {
            VStack(spacing: 10) {
                if let restart = report.restart, restart.urgent { RestartCard(notice: restart) { model.show(.restart) } }
                ForEach(report.sections) { section in
                    SectionCard(section: section, model: model)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if section.id == model.report.sections.first?.id { model.listFrame = $0 } }
                }
                if let update = model.updater.available { UpdateCard(update: update, updater: model.updater) }
                if let restart = report.restart, !restart.urgent { RestartCard(notice: restart) { model.show(.restart) } }
            }
        }

        if model.report.sections.isEmpty, !model.diagnosis.isReady { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }

        HStack(spacing: 0) {
            FooterLink(title: "Journal…") { model.show(.journal) }.help("Ce qui a consommé le plus dans la durée")
            FooterLink(title: "Stockage…", action: openStorage).help("Ce qui occupe le disque")
            Spacer()
            FooterLink(title: "Moniteur d’activité…") {
                close()
                NSWorkspace.shared.openApplication(at: URL(filePath: "/System/Applications/Utilities/Activity Monitor.app"), configuration: .init())
            }
        }
    }
}

struct GaugeTile: View {
    let gauge: MyactivitiesCore.Gauge
    let selected: Bool
    let action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Label { Text(gauge.title) } icon: { Image(systemName: gauge.resource.symbol) }
                    .labelStyle(CompactLabel()).font(.system(size: 11, weight: .medium)).foregroundStyle(.soft)
                Text(gauge.value).font(.system(size: 19, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                Text(gauge.state).font(.system(size: 11, weight: .medium)).foregroundStyle(gauge.level == .normal ? AnyShapeStyle(.soft) : AnyShapeStyle(gauge.level.fill.mix(with: .primary, by: 0.25)))
                bar.padding(.top, 3)
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            .padding(EdgeInsets(top: 10, leading: 11, bottom: 11, trailing: 11))
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(highlighted: selected)
            .overlay { if contrast == .increased { RoundedRectangle(cornerRadius: 17).strokeBorder(.secondary) } }
            .contentShape(.rect(cornerRadius: 17))
        }
        .buttonStyle(.plain)
        .hoverHighlight(.rect(cornerRadius: 17))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(gauge.title).accessibilityValue("\(gauge.value), \(gauge.state)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var bar: some View {
        HStack(spacing: 3) {
            switch gauge.fill {
            case .continuous(let share):
                Capsule().fill(.quaternary).overlay(alignment: .leading) {
                    GeometryReader { area in Capsule().fill(gauge.level.fill).frame(width: max(area.size.width * min(max(share, 0), 1), 5)) }
                }
            case .steps(let count):
                ForEach(1..<4) { step in Capsule().fill(step <= count ? AnyShapeStyle(gauge.level.fill) : AnyShapeStyle(.quaternary)) }
            }
        }
        .frame(height: 5)
    }
}

private struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 5) { configuration.icon; configuration.title } }
}

struct SectionCard: View {
    let section: ReportSection
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(section.title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(section.unit)
            }
            .font(.system(size: 11)).foregroundStyle(.soft).padding(.bottom, 3)
            ForEach(section.rows) { row in RowView(row: row, model: model) }
        }
        .padding(EdgeInsets(top: 9, leading: 11, bottom: 5, trailing: 11))
        .card()
    }
}

struct RowView: View {
    let row: Row
    let model: AppModel
    /// Flèche de détail : nil sans détail, vrai si déplié.
    var disclosure: Bool?
    @State private var buttonFrame = CGRect.zero

    var body: some View {
        HStack(spacing: 9) {
            IconView(icon: row.icon)
            TwoLines(title: row.title, subtitle: model.awaitingAnswer.contains(row.id) ? String(localized: "N’a pas encore quitté") : row.subtitle).frame(maxWidth: .infinity, alignment: .leading)
            Text(row.value).monospacedDigit().font(.system(size: 13)).foregroundStyle(.soft).fixedSize()
            if let disclosure { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.soft).rotationEffect(.degrees(disclosure ? 90 : 0)).accessibilityHidden(true) }
            if let title = row.buttonTitle {
                PanelButton(title: title, prominent: row.recommended, busy: model.pending.contains(row.id)) { model.trigger(row) }
                    .fixedSize()
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        buttonFrame = $0
                        #if DEBUG
                        if DebugOptions.logsState { DebugOptions.log("bouton \(row.title) \($0)") }
                        #endif
                    }
                    .onHover { model.hoveredButton = $0 ? buttonFrame : nil }.accessibilityLabel("\(title) \(row.title)")
            }
        }
        .frame(minHeight: 40)
        .contentShape(.rect)
        .hoverHighlight(.rect(cornerRadius: 10), strength: row.action == nil && disclosure == nil ? 0 : 0.05, inset: 6)
        .contextMenu {
            if row.ignorable { Button("Ignorer cet élément") { model.settings.ignore(row) } }
            if let path = row.path { Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) } }
        }
    }
}

struct RestartCard: View {
    let notice: RestartNotice
    let action: () -> Void
    var body: some View {
        HStack(spacing: 9) {
            IconView(icon: .symbol("arrow.clockwise", notice.urgent ? .orange : .gray))
            TwoLines(title: String(localized: "Redémarrage conseillé"), subtitle: notice.detail).frame(maxWidth: .infinity, alignment: .leading)
            PanelButton(title: String(localized: "Détails…"), prominent: notice.urgent, action: action).fixedSize()
        }
        .padding(EdgeInsets(top: 8, leading: 11, bottom: 8, trailing: 11))
        .card(highlighted: notice.urgent)
    }
}

struct UpdateCard: View {
    let update: AppUpdate
    let updater: Updater
    var body: some View {
        HStack(spacing: 9) {
            IconView(icon: .symbol("arrow.down", .gray))
            TwoLines(title: String(localized: "Mise à jour disponible"), subtitle: detail).frame(maxWidth: .infinity, alignment: .leading)
            PanelButton(title: String(localized: "Installer"), busy: updater.state == .installing) { updater.install() }.fixedSize()
        }
        .padding(EdgeInsets(top: 8, leading: 11, bottom: 8, trailing: 11))
        .card(highlighted: false)
    }
    private var detail: String { if case .failed(let reason) = updater.state { reason } else { String(localized: "Myactivities \(update.version)") } }
}
