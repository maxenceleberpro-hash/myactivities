import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var model: AppModel!
    private var statusItem: StatusItemController!
    private var settingsWindow: NSWindow?
    private let storage = StorageModel()
    private var storageWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var tour: Tour?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        #if DEBUG
        model = AppModel(preview: DebugOptions.preview, actions: DebugOptions.liveActions ? GuardedActions() : DryRunActions())
        #else
        model = AppModel(preview: nil, actions: LiveActions())
        #endif
        statusItem = StatusItemController(model: model, openSettings: { [weak self] in self?.openSettings() }, openStorage: { [weak self] in self?.openStorage() })
        model.start()
        #if DEBUG
        if DebugOptions.showsWelcome { openWelcome(); DebugOptions.captureWelcome(welcomeWindow) { self.continueWelcome(); return (self.tour, self.statusItem) }; return }
        #else
        if !model.settings.hasSeenWelcome || !WelcomeView.isInstalled { openWelcome() }
        #endif
        #if DEBUG
        DebugOptions.run(model: model, statusItem: statusItem, openSettings: { self.openSettings() }, settingsWindow: { self.settingsWindow }, storage: storage, openStorage: { self.openStorage(); return self.storageWindow })
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        statusItem.open()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !model.isPreview else { return .terminateNow }
        Task { await model.saveJournal(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    private func openWelcome() {
        let content = NSHostingController(rootView: WelcomeView(model: model) { [weak self] in self?.continueWelcome() })
        // Le fond passe sous la barre de titre.
        content.safeAreaRegions = []
        let window = NSWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.title = String(localized: "Bienvenue")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.setContentSize(WelcomeView.size)
        window.center()
        welcomeWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // Vu une fois, même si la fenêtre est fermée sans suivre la visite.
        #if !DEBUG
        model.settings.hasSeenWelcome = true
        #endif
    }

    func continueWelcome() {
        welcomeWindow?.close()
        welcomeWindow = nil
        tour = Tour(model: model, statusItem: statusItem) { [weak self] in self?.tour = nil }
        tour?.start()
    }

    @objc func openSettings() {
        statusItem.close()
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.styleMask = [.titled, .closable]
            window.title = String(localized: "Réglages")
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func openStorage() {
        statusItem.close()
        if storageWindow == nil {
            let content = NSHostingController(rootView: StorageView(model: storage) { [weak self] in self?.storageWindow })
            // Les commandes de la vue vont dans la barre d'outils de la fenêtre.
            content.sceneBridgingOptions = .toolbars
            content.sizingOptions = .minSize
            let window = NSWindow(contentViewController: content)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.title = String(localized: "Stockage")
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 1040, height: 660))
            window.center()
            window.setFrameAutosaveName("Stockage")
            window.delegate = self
            storageWindow = window
        }
        NSApp.activate()
        storageWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === storageWindow else { return }
        storage.stop()
        storageWindow = nil
    }

    /// L'app n'a pas de barre des menus visible, mais ses raccourcis passent par là.
    private func makeMenu() -> NSMenu {
        let main = NSMenu(), app = NSMenu(), file = NSMenu(title: String(localized: "Fichier"))
        app.addItem(withTitle: String(localized: "Réglages…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: String(localized: "Quitter Myactivities"), action: #selector(NSApplication.terminate), keyEquivalent: "q")
        file.addItem(withTitle: String(localized: "Fermer"), action: #selector(NSWindow.performClose), keyEquivalent: "w")
        for menu in [app, file] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }
}
