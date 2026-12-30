import MyactivitiesCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Toggle("Ouvrir à l’ouverture de session", isOn: Binding(get: { settings.launchesAtLogin }, set: { settings.setLaunchesAtLogin($0) }))
                if settings.loginNeedsApproval { Text("À autoriser dans Réglages Système, Général, Ouverture.").font(.callout).foregroundStyle(.secondary) }
                Toggle(isOn: $settings.showsPercentage) {
                    Text("Afficher le pourcentage dans la barre des menus")
                    Text("Utilisation du processeur, à côté de l’icône")
                }
                Picker("Demander confirmation avant d’arrêter", selection: $settings.alwaysConfirms) {
                    Text("Si l’élément est utilisé").tag(false)
                    Text("Toujours").tag(true)
                }
            }
            Section {
                if settings.ignored.isEmpty { Text("Aucun élément ignoré").foregroundStyle(.secondary) }
                ForEach(settings.ignored) { item in
                    HStack(spacing: 9) {
                        IconView(icon: item.iconPath.map(Icon.app) ?? .symbol("eye.slash", .gray))
                        VStack(alignment: .leading, spacing: 1) { Text(item.title); Text(item.kindLabel).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button("Rétablir") { settings.ignored.removeAll { $0.id == item.id } }
                    }
                }
            } header: {
                Text("Éléments ignorés")
                Text("Ils ne sont plus proposés à l’arrêt. Pour en ajouter un : clic droit sur l’élément dans le menu.")
            }
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Myactivities \(Updater.version)")
                        Text(updateState).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.updater.available != nil { Button("Installer et relancer") { model.updater.install() }.disabled(model.updater.state == .installing) }
                    Button("Quitter Myactivities") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { settings.refreshLogin(); model.updater.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in model.updater.refresh() }
        .onChange(of: settings.showsPercentage) { model.onStateChange() }
    }

    private var updateState: String {
        switch model.updater.state {
        case .installing: String(localized: "Installation en cours…")
        case .failed(let reason): reason
        case .idle: model.updater.available.map { String(localized: "Version \($0.version) disponible") } ?? String(localized: "Aucune mise à jour disponible")
        }
    }
}
