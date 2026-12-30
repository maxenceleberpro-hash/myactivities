import AppKit
import MyactivitiesCore
import SwiftUI

/// L'icône de la barre des menus et le panneau qu'elle ouvre.
final class StatusItemController: NSObject {
    private let model: AppModel
    private let openSettings: () -> Void
    private let openStorage: () -> Void
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private(set) lazy var panel = MenuPanel(content: PanelView(model: model, openSettings: openSettings, openStorage: openStorage, close: { [weak self] in self?.close() }))
    private var monitors: [Any] = []
    /// Pendant la visite, le panneau reste ouvert.
    var isGuiding = false
    private var shown: (level: Level, cause: Resource?, text: String)?

    init(model: AppModel, openSettings: @escaping () -> Void, openStorage: @escaping () -> Void) {
        self.model = model
        self.openSettings = openSettings
        self.openStorage = openStorage
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.imagePosition = .imageLeading
        model.onStateChange = { [weak self] in self?.refreshIcon() }
        refreshIcon()
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseDown { showContextMenu() } else if panel.isShown { close() } else { open() }
    }

    private func showContextMenu() {
        close()
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Réglages…"), action: #selector(settings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quitter Myactivities"), action: #selector(NSApplication.terminate), keyEquivalent: "")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func settings() { openSettings() }

    func open() {
        guard !panel.isShown, let button = item.button, let anchor = iconFrame, let screen = button.window?.screen ?? NSScreen.main else { return }
        #if DEBUG
        let start = ContinuousClock.now
        defer { DispatchQueue.main.async { DebugOptions.log("ouvert en \(start.duration(to: .now)), panneau \(self.panel.frame), icône \(anchor)") } }
        #endif
        model.panel = panel
        model.willOpen()
        panel.show(below: anchor, on: screen)
        DispatchQueue.main.async { button.highlight(true) }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                #if DEBUG
                DebugOptions.log("clic extérieur en \(event.locationInWindow), processus \(event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? -1)")
                #endif
                MainActor.assumeIsolated { self?.clickedOutside() }
            },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let isEscape = event.keyCode == 53
                return MainActor.assumeIsolated { () -> Bool in
                    guard isEscape, let self, self.panel.isKeyWindow, !self.model.isAsking else { return false }
                    if self.model.screen == .menu { self.close() } else { self.model.show(.menu) }
                    return true
                } ? nil : event
            },
        ].compactMap { $0 }
    }

    /// Un clic sur l'icône arrive aussi ici : il est traité par `clicked`, sinon le panneau se fermerait puis se rouvrirait.
    /// Une confirmation affichée reste à l'écran tant qu'on n'y a pas répondu.
    private func clickedOutside() {
        if let icon = iconFrame, icon.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) { return }
        if !model.isAsking, !isGuiding { close() }
    }

    var iconFrame: NSRect? {
        guard let button = item.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    func close() {
        guard panel.isShown, !model.isAsking else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel.hide()
        item.button?.highlight(false)
        model.didClose()
    }

    private func refreshIcon() {
        let report = model.report
        let text = model.settings.showsPercentage ? report.gauges.first { $0.resource == .cpu }?.value ?? "" : ""
        guard shown?.level != report.level || shown?.cause != report.cause || shown?.text != text else { return }
        shown = (report.level, report.cause, text)
        item.button?.image = StatusIcon.image(level: report.level, cause: report.cause)
        item.button?.title = text.isEmpty ? "" : " " + text
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        item.button?.setAccessibilityLabel(String(localized: "Myactivities, \(report.title)"))
    }
}

enum StatusIcon {
    /// Image modèle : macOS choisit la couleur selon le fond de la barre des menus.
    static func image(level: Level, cause: Resource?) -> NSImage {
        let needle = ["33percent", "67percent", "100percent"][level.rawValue - 1]
        let names = ["gauge.with.dots.needle.\(needle)"] + (cause.map { [$0.symbol] } ?? [])
        let symbols = names.compactMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .regular)) }
        let gap: CGFloat = 4, height: CGFloat = 18, width = symbols.reduce(0) { $0 + $1.size.width } + gap * CGFloat(symbols.count - 1)
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for symbol in symbols {
                symbol.draw(in: NSRect(x: x, y: (height - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height))
                x += symbol.size.width + gap
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Panneau en verre, ancré sous l'icône. Il suit la hauteur de son contenu.
final class MenuPanel: NSPanel {
    private var top = NSPoint.zero
    private var height: CGFloat = 0
    private var awaitsFit = false
    /// Position horizontale de l'icône dans le panneau.
    private var origin: CGFloat = 40
    /// Faux dès que la fermeture commence, alors que la fenêtre est encore visible.
    private(set) var isShown = false

    init(content: PanelView) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // L'animation est faite ici : macOS n'en propose pas qui parte de l'icône.
        animationBehavior = .none
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        let glass = NSGlassEffectView()
        glass.cornerRadius = PanelView.cornerRadius
        let host = NSHostingView(rootView: content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] in self?.contentHeightChanged($0) })
        host.sizingOptions = [.intrinsicContentSize]
        host.translatesAutoresizingMaskIntoConstraints = false
        // Le contenu est ancré en haut et garde sa hauteur naturelle : c'est la fenêtre qui s'adapte à lui.
        let container = NSView()
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.widthAnchor.constraint(equalToConstant: PanelView.width),
        ])
        glass.contentView = container
        // Sans ce masque, macOS dessine l'ombre d'un rectangle autour des coins arrondis.
        let mask = NSView()
        mask.wantsLayer = true
        mask.layer?.cornerRadius = PanelView.cornerRadius
        mask.layer?.cornerCurve = .continuous
        mask.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]
        mask.addSubview(glass)
        contentView = mask
        #if DEBUG
        self.host = host
        #endif
    }

    override var canBecomeKey: Bool { true }

    #if DEBUG
    var trackingSummary: String {
        func areas(_ view: NSView) -> [NSTrackingArea] { view.trackingAreas + view.subviews.flatMap(areas) }
        let all = host.map(areas) ?? []
        return "\(all.count) zones, toujours actives : \(all.count { $0.options.contains(.activeAlways) }), fenêtre clé : \(all.count { $0.options.contains(.activeInKeyWindow) }), app active : \(all.count { $0.options.contains(.activeInActiveApp) }), panneau clé : \(isKeyWindow)"
    }
    /// Le contenu doit commencer en haut du panneau et avoir exactement sa hauteur.
    var layoutSummary: String {
        guard let host, let container = host.superview, let contentView else { return "pas de contenu" }
        let content = host.convert(host.bounds, to: nil)
        let isRight = contentView.frame.size == frame.size && container.frame.size == frame.size && abs(frame.height - content.maxY) < 0.5 && abs(content.height - frame.height) < 1 && abs(frame.maxY - top.y) < 0.5
        return "\(isRight ? "CORRECT" : "DÉCALÉ") fenêtre \(frame.height), haut \(frame.maxY) attendu \(top.y), mesuré \(height), contenu \(content.height) décalé de \(frame.height - content.maxY), masque \(contentView.frame), conteneur \(container.convert(container.bounds, to: nil))"
    }
    private weak var host: NSView?
    #endif

    func show(below anchor: NSRect, on screen: NSScreen) {
        let area = screen.visibleFrame, width = PanelView.width
        // Juste après le lancement, macOS n'a pas encore placé l'icône : on se cale en haut à droite.
        let isPlaced = anchor.minY > area.maxY - 60
        top = NSPoint(x: isPlaced ? min(max(anchor.minX, area.minX + 8), area.maxX - width - 8) : area.maxX - width - 8, y: (isPlaced ? min(anchor.minY, area.maxY) : area.maxY) - 5)
        contentView?.layoutSubtreeIfNeeded()
        fit(max(height, 80))
        origin = min(max(anchor.midX - top.x, PanelView.cornerRadius), PanelView.width - PanelView.cornerRadius)
        let interrupted = isVisible
        isShown = true
        if !interrupted { alphaValue = 0 }
        makeKeyAndOrderFront(nil)
        fade(to: 1, duration: 0.14)
        if !interrupted { scale(from: 0.9, to: 1, animation: spring) }
    }

    /// Disparaît vers l'icône. Si on rouvre entre-temps, la fermeture est abandonnée.
    func hide() {
        isShown = false
        scale(from: 1, to: 0.96, animation: CABasicAnimation(keyPath: "transform"))
        fade(to: 0, duration: 0.12) { [weak self] in
            guard let self, !isShown else { return }
            orderOut(nil)
            contentView?.layer?.removeAnimation(forKey: "scale")
        }
    }

    private var spring: CABasicAnimation {
        let spring = CASpringAnimation(perceptualDuration: 0.28, bounce: 0.18)
        spring.keyPath = "transform"
        return spring
    }

    private func fade(to value: CGFloat, duration: Double, completion: @escaping @MainActor @Sendable () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration * slowness
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = value
        }, completionHandler: { MainActor.assumeIsolated(completion) })
    }

    /// Le panneau grandit depuis l'icône. Avec « Réduire les animations », seul le fondu reste.
    private func scale(from start: CGFloat, to end: CGFloat, animation: CABasicAnimation) {
        guard let layer = contentView?.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let size = layer.bounds.size
        let x = origin - layer.anchorPoint.x * size.width, y = size.height * (1 - layer.anchorPoint.y)
        func transform(_ scale: CGFloat) -> CATransform3D {
            CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1), -x, -y, 0)
        }
        animation.fromValue = transform(start)
        animation.toValue = transform(end)
        animation.duration = ((animation as? CASpringAnimation)?.settlingDuration ?? 0.12) * slowness
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = end == 1
        layer.add(animation, forKey: "scale")
    }

    private var slowness: Double {
        #if DEBUG
        DebugOptions.slowness
        #else
        1
        #endif
    }

    /// Appelé pendant la mise en page de SwiftUI. Redimensionner la fenêtre à ce moment-là relance la mise en page
    /// en cours et macOS applique le changement deux fois : on attend qu'elle soit terminée.
    private func contentHeightChanged(_ height: CGFloat) {
        guard height > 0 else { return }
        self.height = height
        guard !awaitsFit else { return }
        awaitsFit = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            awaitsFit = false
            fit(self.height)
        }
    }

    private func fit(_ height: CGFloat) {
        guard abs(height - frame.height) > 0.5 || frame.maxY != top.y else { return }
        setFrame(NSRect(x: top.x, y: top.y - height, width: PanelView.width, height: height), display: true)
        invalidateShadow()
    }
}
