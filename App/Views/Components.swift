import AppKit
import MyactivitiesCore
import SwiftUI

extension Resource {
    var symbol: String { switch self { case .cpu: "cpu"; case .memory: "memorychip"; case .storage: "internaldrive" } }
}

extension Tint {
    /// Couleurs fixes : sur le verre sombre, les couleurs système deviennent fluorescentes.
    var color: Color {
        let (red, green, blue): (Double, Double, Double) = switch self {
        case .blue: (0.18, 0.48, 0.93)
        case .indigo: (0.36, 0.43, 0.88)
        case .orange: (0.79, 0.42, 0)
        case .green: (0.16, 0.57, 0.3)
        case .gray: (0.42, 0.45, 0.5)
        case .dark: (0.19, 0.2, 0.24)
        }
        return Color(red: red, green: green, blue: blue)
    }
}

extension ShapeStyle where Self == Color {
    /// Texte secondaire assez contrasté sur le verre, en clair comme en sombre.
    static var soft: Color { .primary.opacity(0.68) }
}

extension Level {
    /// Gris quand tout va bien : la couleur signale seulement un problème.
    var fill: Color { switch self { case .normal: .primary.opacity(0.45); case .sustained: .orange; case .critical: .red } }
}

/// Bloc de contenu posé sur le verre. Le verre lui-même est réservé au panneau et aux commandes.
struct Card: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var highlighted = false
    func body(content: Content) -> some View {
        content.background(.white.opacity(scheme == .dark ? (highlighted ? 0.19 : 0.08) : (highlighted ? 0.92 : 0.5)), in: .rect(cornerRadius: 17))
    }
}

extension View {
    func card(highlighted: Bool = false) -> some View { modifier(Card(highlighted: highlighted)) }
}

/// Réponse au survol : l'élément s'éclaircit ou se fonce légèrement, sans changer de taille.
private struct HoverHighlight<S: Shape>: ViewModifier {
    let shape: S
    let color: Color
    let strength: Double
    let inset: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content
            .overlay {
                shape.fill(color.opacity(isEnabled && (hovering || forced) ? strength : 0)).padding(.horizontal, -inset).allowsHitTesting(false)
            }
            .animation(.easeOut(duration: hovering ? 0.08 : 0.18), value: hovering)
            .onHover { hovering = $0 }
    }
    private var forced: Bool {
        #if DEBUG
        DebugOptions.forcesHover
        #else
        false
        #endif
    }
}

extension View {
    func hoverHighlight(_ shape: some Shape, color: Color = .primary, strength: Double = 0.08, inset: CGFloat = 0) -> some View {
        modifier(HoverHighlight(shape: shape, color: color, strength: strength, inset: inset))
    }
}

struct IconView: View {
    let icon: Icon
    var body: some View {
        switch icon {
        case .app(let path):
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 26, height: 26).accessibilityHidden(true)
        case .symbol(let name, let tint):
            Image(systemName: name)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(tint.color, in: .rect(cornerRadius: 6)).padding(2)
                .accessibilityHidden(true)
        }
    }
}

/// Bouton du panneau. Bleu si l'action soulage la ressource en cause.
struct PanelButton: View {
    let title: String
    var prominent = false
    var busy = false
    let action: () -> Void
    var body: some View {
        Group {
            if prominent { Button(action: action) { label }.buttonStyle(.borderedProminent) } else { Button(action: action) { label }.buttonStyle(.bordered) }
        }
        .buttonBorderShape(.capsule)
        .hoverHighlight(.capsule, color: prominent ? .white : .primary, strength: prominent ? 0.2 : 0.12)
        .disabled(busy)
    }
    private var label: some View {
        Text(title).font(.system(size: 12, weight: .medium)).opacity(busy ? 0 : 1).overlay { if busy { ProgressView().controlSize(.mini) } }
    }
}

/// Commande en texte, au bas du panneau.
struct FooterLink: View {
    let title: LocalizedStringKey
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).padding(.horizontal, 9).frame(minHeight: 26).contentShape(.rect) }
            .buttonStyle(.plain).font(.system(size: 13)).hoverHighlight(.rect(cornerRadius: 13))
    }
}

struct RoundButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 18, height: 18) }
            .buttonStyle(.bordered).buttonBorderShape(.circle).hoverHighlight(.circle, strength: 0.12).help(label).accessibilityLabel(label)
    }
}

struct TwoLines: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Text(subtitle).font(.system(size: 11)).foregroundStyle(.soft).lineLimit(1)
        }
        .help(title + "\n" + subtitle)
    }
}

/// Liste qui défile seulement si elle dépasse la hauteur disponible.
struct FittingScroll<Content: View>: View {
    let limit: CGFloat
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0
    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(height > limit ? .automatic : .never)
        .frame(height: min(height, limit))
    }
}
