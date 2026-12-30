import AppKit
import SwiftUI

/// Visite du premier lancement : l'écran s'assombrit et chaque étape éclaire une partie du vrai menu.
@Observable final class Tour {
    enum Step: Int, CaseIterable { case icon, gauges, list }

    private(set) var step = Step.icon
    /// Zone éclairée et espace libre, depuis le coin supérieur gauche de l'écran.
    private(set) var light = CGRect.zero
    private(set) var panelFrame = CGRect.zero
    private(set) var screenSize = CGSize.zero
    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let statusItem: StatusItemController
    @ObservationIgnored private(set) var window: NSPanel?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private let completion: () -> Void

    init(model: AppModel, statusItem: StatusItemController, completion: @escaping () -> Void) {
        self.model = model
        self.statusItem = statusItem
        self.completion = completion
    }

    func start() {
        statusItem.open()
        guard statusItem.panel.isShown, let screen = statusItem.panel.screen ?? NSScreen.main else { completion(); return }
        // La mémoire montre toujours une liste, même quand tout va bien.
        model.select(.memory)
        statusItem.isGuiding = true
        let window = TourWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = NSWindow.Level(rawValue: statusItem.panel.level.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.contentView = NSHostingView(rootView: TourView(tour: self))
        window.setFrame(screen.frame, display: false)
        self.window = window
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: statusItem.panel, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.update() } })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.finish() } })
        model.onLayout = { [weak self] in self?.update() }
        update()
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; window.animator().alphaValue = 1 }
    }

    func show(_ next: Step) { step = next; update() }

    func advance() { if let next = Step(rawValue: step.rawValue + 1) { show(next) } else { finish() } }
    func goBack() { if let previous = Step(rawValue: step.rawValue - 1) { show(previous) } else { finish() } }

    func finish() {
        guard let window else { return }
        self.window = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        model.onLayout = {}
        statusItem.isGuiding = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; window.animator().alphaValue = 0 }, completionHandler: { MainActor.assumeIsolated { window.orderOut(nil) } })
        // Le menu reste ouvert, prêt à servir.
        statusItem.panel.makeKey()
        completion()
    }

    private func update() {
        guard let window else { return }
        let screen = window.frame, panel = statusItem.panel.frame
        func local(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX - screen.minX, y: screen.maxY - rect.maxY, width: rect.width, height: rect.height) }
        screenSize = screen.size
        panelFrame = local(panel)
        switch step {
        case .icon: light = local(statusItem.iconFrame ?? panel).insetBy(dx: -4, dy: 0)
        case .gauges, .list:
            let part = step == .gauges ? model.gaugesFrame : model.listFrame
            // Analyse encore en cours : on éclaire tout le menu.
            guard !part.isEmpty else { light = panelFrame; return }
            light = part.offsetBy(dx: panelFrame.minX, dy: panelFrame.minY).insetBy(dx: -5, dy: -5)
        }
    }
}

private final class TourWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private struct TourView: View {
    let tour: Tour
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let textWidth: CGFloat = 400, margin: CGFloat = 60

    var body: some View {
        let light = tour.light, isIcon = tour.step == .icon, radius: CGFloat = isIcon ? light.height / 2 : 21
        ZStack(alignment: .topLeading) {
            // Presque transparent dans la zone éclairée : un clic n'y atteint pas le vrai menu pendant la visite.
            Color.black.opacity(0.02)
            Spotlight(light: light, radius: radius).fill(Color(red: 0.024, green: 0.07, blue: 0.15).opacity(0.66), style: FillStyle(eoFill: true))
            RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.white, lineWidth: 3).frame(width: light.width, height: light.height).offset(x: light.minX, y: light.minY)
            text.frame(width: Self.textWidth, alignment: .leading).offset(x: textX, y: min(max(light.minY + (isIcon ? 70 : 0), 90), max(tour.screenSize.height - 320, 90)))
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.12), value: tour.step)
        .ignoresSafeArea()
    }

    /// À gauche du menu si la place le permet, sinon à droite.
    private var textX: CGFloat {
        let left = tour.panelFrame.minX - Self.margin - Self.textWidth
        return left >= 24 ? left : min(tour.panelFrame.maxX + Self.margin, tour.screenSize.width - Self.textWidth - 24)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 34, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 17)).lineSpacing(3).padding(.top, 12)
            HStack(spacing: 8) {
                Button(action: tour.advance) {
                    Text(tour.step == .list ? String(localized: "Terminer") : String(localized: "Continuer")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(red: 0.06, green: 0.15, blue: 0.25))
                        .padding(.horizontal, 24).frame(height: 44).background(.white, in: .capsule).contentShape(.capsule)
                }
                .hoverHighlight(.capsule, color: .black).keyboardShortcut(.defaultAction)
                Button(action: tour.goBack) {
                    Text(tour.step == .icon ? String(localized: "Passer") : String(localized: "Retour")).font(.system(size: 15, weight: .medium)).padding(.horizontal, 18).frame(height: 44).contentShape(.capsule)
                }
                .hoverHighlight(.capsule, color: .white, strength: 0.14)
                Spacer()
                Text("\(tour.step.rawValue + 1) sur \(Tour.Step.allCases.count)").font(.system(size: 14)).monospacedDigit()
            }
            .buttonStyle(.plain).padding(.top, 24)
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white)
        // Échap quitte la visite à tout moment.
        .background { Button("Passer la visite", action: tour.finish).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }

    private var title: String {
        switch tour.step {
        case .icon: String(localized: "Myactivities est ici")
        case .gauges: String(localized: "Trois mesures, un\u{a0}diagnostic")
        case .list: String(localized: "Ce qui occupe votre\u{a0}Mac")
        }
    }

    private var detail: String {
        switch tour.step {
        case .icon: String(localized: "L’aiguille monte quand le Mac est très sollicité. Un\u{a0}clic ouvre le menu.")
        case .gauges: String(localized: "La ressource qui ralentit le Mac est mise en avant. Cliquez sur une mesure pour voir ce qui l’occupe.")
        case .list: String(localized: "Un clic suffit pour arrêter un élément. Une confirmation s’affiche s’il est en cours d’utilisation.")
        }
    }
}

private nonisolated struct Spotlight: Shape {
    var light: CGRect
    var radius: CGFloat
    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(light.animatableData, radius) }
        set { light.animatableData = newValue.first; radius = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(in: light, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return path
    }
}
