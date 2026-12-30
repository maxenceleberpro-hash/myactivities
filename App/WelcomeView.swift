import AppKit
import MyactivitiesCore
import SwiftUI

/// Premier lancement : l'état réel du Mac sur un cadran, avant la visite du menu.
struct WelcomeView: View {
    static let size = CGSize(width: 760, height: 500)
    let model: AppModel
    let next: () -> Void
    @State private var selection: Resource?
    @State private var isRaised = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Lancée depuis l'image disque, l'app disparaîtrait à son éjection.
    static var isInstalled: Bool { !Bundle.main.bundlePath.hasPrefix("/Volumes/") && !Bundle.main.bundlePath.contains("/AppTranslocation/") }

    private var resource: Resource { selection ?? model.mainResource }

    var body: some View {
        let gauges = model.report.gauges, gauge = gauges.first { $0.resource == resource } ?? gauges[0]
        HStack(spacing: 0) {
            ZStack {
                Dial(share: isRaised ? gauge.share : 0)
                VStack(spacing: 0) {
                    Text(gauge.value).font(.system(size: 42, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                    Text(gauge.state).font(.system(size: 15, weight: .medium))
                }
                .lineLimit(1).minimumScaleFactor(0.6).frame(width: 220).offset(y: 160)
            }
            .frame(width: 440, height: 440).offset(y: 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(gauge.title).accessibilityValue("\(gauge.value), \(gauge.state)")

            VStack(alignment: .leading, spacing: 0) {
                Text("Voici votre Mac,\nen ce moment").font(.system(size: 32, weight: .bold)).lineSpacing(-2).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) { ForEach(gauges) { row($0) } }.padding(.top, 20)
                Text(message).font(.system(size: 15)).lineSpacing(2).lineLimit(4).padding(.top, 18).padding(.horizontal, 14)
                Spacer(minLength: 12)
                Button(action: next) {
                    Text("Commencer")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(red: 0.09, green: 0.29, blue: 0.54))
                        .frame(maxWidth: .infinity, minHeight: 44).background(.white, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain).hoverHighlight(.capsule, color: .black).keyboardShortcut(.defaultAction)
            }
            .frame(width: 280).padding(.top, 60).padding(.bottom, 44)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(LinearGradient(colors: [Color(red: 0.37, green: 0.65, blue: 0.88), Color(red: 0.09, green: 0.29, blue: 0.55)], startPoint: .top, endPoint: .bottom))
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.28), value: gauge)
        // L'aiguille part de zéro et rejoint la vraie mesure dès qu'elle est connue.
        .onChange(of: model.diagnosis.levels.isMeasured || model.isPreview, initial: true) { _, isReady in
            guard isReady else { return }
            withAnimation(reduceMotion ? nil : .spring(duration: 1.1, bounce: 0.25).delay(0.25)) { isRaised = true }
        }
    }

    private var message: AttributedString {
        guard Self.isInstalled else { return AttributedString(String(localized: "Pour conserver Myactivities, glissez-la dans le dossier Applications.")) }
        guard model.isPreview || model.diagnosis.isReady else { return AttributedString(String(localized: "Analyse des apps en cours…")) }
        guard let row = model.mainRow(for: resource) else { return AttributedString(resource == .cpu ? String(localized: "Aucune app ne sollicite particulièrement le processeur.") : String(localized: "La mesure détaillée s’affichera dans le menu.")) }
        var name = AttributedString(row.title)
        name.font = .system(size: 15, weight: .semibold)
        return AttributedString(String(localized: "En tête : ")) + name + AttributedString(String(localized: ", \(row.value)."))
    }

    private func row(_ gauge: MyactivitiesCore.Gauge) -> some View {
        let isSelected = gauge.resource == resource
        return Button { selection = gauge.resource } label: {
            HStack {
                Text(gauge.title).fontWeight(.medium)
                Spacer()
                Text(gauge.value).fontWeight(.semibold).monospacedDigit()
            }
            .font(.system(size: 15)).padding(.horizontal, 14).frame(height: 46)
            .background(.white.opacity(isSelected ? 0.2 : 0), in: .rect(cornerRadius: 14)).contentShape(.rect)
        }
        .buttonStyle(.plain).hoverHighlight(.rect(cornerRadius: 14), color: .white, strength: 0.1)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension MyactivitiesCore.Gauge {
    /// Position de l'aiguille, de 0 à 1.
    var share: Double { switch fill { case .continuous(let share): min(max(share, 0), 1); case .steps(let count): [0, 0.2, 0.6, 0.92][min(max(count, 0), 3)] } }
}

/// Cadran ouvert vers le bas, comme celui de l'icône.
private struct Dial: View, Animatable {
    var share: Double
    var animatableData: Double { get { share } set { share = newValue } }
    private nonisolated static let start = 137.0, sweep = 266.0

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func point(_ radius: Double, _ angle: Double) -> CGPoint { CGPoint(x: center.x + radius * cos(angle * .pi / 180), y: center.y + radius * sin(angle * .pi / 180)) }
            func arc(_ share: Double) -> Path { Path { $0.addArc(center: center, radius: 188, startAngle: .degrees(Self.start), endAngle: .degrees(Self.start + Self.sweep * share), clockwise: false) } }
            func disc(_ radius: Double) -> Path { Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)) }
            let round = StrokeStyle(lineWidth: 20, lineCap: .round)
            context.fill(disc(214), with: .color(.white.opacity(0.07)))
            context.stroke(arc(1), with: .color(.white.opacity(0.17)), style: round)
            // Le rebond de l'animation peut dépasser les bornes.
            let shown = min(max(share, 0), 1)
            if shown > 0.001 { context.stroke(arc(shown), with: .color(.white), style: round) }
            for index in 0...48 {
                let angle = Self.start + Self.sweep * Double(index) / 48, isMajor = index % 6 == 0
                let mark = Path { $0.move(to: point(150, angle)); $0.addLine(to: point(isMajor ? 138 : 144, angle)) }
                context.stroke(mark, with: .color(.white.opacity(isMajor ? 0.7 : 0.32)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            let angle = Self.start + Self.sweep * min(max(share, -0.03), 1.03)
            let needle = Path { $0.move(to: point(9, angle - 90)); $0.addLine(to: point(118, angle)); $0.addLine(to: point(9, angle + 90)); $0.closeSubpath() }
            context.fill(needle, with: .color(.white))
            context.stroke(needle, with: .color(.white), style: StrokeStyle(lineWidth: 5, lineJoin: .round))
            context.fill(disc(20), with: .color(.white))
            context.fill(disc(8), with: .color(Color(red: 0.17, green: 0.41, blue: 0.69)))
        }
    }
}
