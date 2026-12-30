import AppKit
import MyactivitiesCore
import SwiftUI

extension StorageModel.Page {
    var title: String { switch self { case .explorer: String(localized: "Explorateur"); case .large: String(localized: "Gros fichiers") } }
}

extension FileKind {
    var title: String { switch self { case .video: String(localized: "Vidéos"); case .image: String(localized: "Images"); case .audio: String(localized: "Audio"); case .archive: String(localized: "Archives et disques"); case .document: String(localized: "Documents"); case .other: String(localized: "Autres") } }
    var symbol: String { switch self { case .video: "film"; case .image: "photo"; case .audio: "waveform"; case .archive: "archivebox"; case .document: "doc.text"; case .other: "doc" } }
}

struct StorageView: View {
    @Bindable var model: StorageModel
    let window: () -> NSWindow?

    var body: some View {
        Group {
            switch model.phase {
            case .idle: StartView(model: model, window: window)
            case .scanning(let progress): ScanningView(model: model, progress: progress)
            case .failed:
                ContentUnavailableView {
                    Label("Analyse impossible", systemImage: "exclamationmark.triangle")
                } description: { Text("« \(StorageModel.name(of: model.target)) » est introuvable ou n’a pas pu être lu.") } actions: { Button("Choisir un autre emplacement") { model.stop() }.buttonStyle(.glass) }
            case .done(let scan):
                VStack(spacing: 0) {
                    if model.page == .explorer { ExplorerView(model: model) } else { LargeFilesView(model: model) }
                    Divider()
                    StatusBar(model: model, scan: scan)
                }
            }
        }
        .frame(minWidth: 780, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .toolbar {
            if model.scan != nil {
                ToolbarItem(placement: .navigation) {
                    Button("Dossier précédent", systemImage: "chevron.left") { model.goBack() }.disabled(model.page != .explorer || model.trail.count < 2)
                }
                ToolbarItem(placement: .principal) {
                    Picker("Affichage", selection: $model.page) { ForEach(StorageModel.Page.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                }
                ToolbarItem(placement: .primaryAction) { LocationMenu(title: String(localized: "Nouvelle analyse"), model: model, window: window) }
            }
        }
    }
}

/// Choix de ce qu'il faut mesurer.
private struct LocationMenu: View {
    let title: String
    let model: StorageModel
    let window: () -> NSWindow?
    var body: some View {
        Menu(title, systemImage: "arrow.clockwise") {
            if model.scan != nil { Button("Actualiser « \(StorageModel.name(of: model.target)) »") { model.start() }; Divider() }
            Button("Dossier personnel") { model.start(DiskScanner.home) }
            Button("Tout le disque") { model.start(DiskScanner.wholeDisk) }
            Button("Choisir un dossier…") { model.chooseFolder(from: window()) }
        }
        .help("Analyser à nouveau, ou un autre emplacement")
    }
}

private struct StartView: View {
    let model: StorageModel
    let window: () -> NSWindow?
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "internaldrive").font(.system(size: 30, weight: .medium)).foregroundStyle(.white).frame(width: 68, height: 68).background(Tint.blue.color.gradient, in: .rect(cornerRadius: 18, style: .continuous)).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Analyser le stockage").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("L’analyse mesure la place occupée par chaque dossier, sans rien modifier. Elle dure en général une à deux minutes.").foregroundStyle(.secondary)
            }
            if let volume = model.volume { VolumeBar(volume: volume).frame(width: 320).padding(.vertical, 6) }
            HStack(spacing: 10) {
                Button("Analyser le dossier personnel") { model.start(DiskScanner.home) }.buttonStyle(.glassProminent)
                Menu("Autre emplacement") {
                    Button("Tout le disque") { model.start(DiskScanner.wholeDisk) }
                    Button("Choisir un dossier…") { model.chooseFolder(from: window()) }
                }
                .menuStyle(.button).buttonStyle(.glass).fixedSize()
            }
            .controlSize(.large)
            if !model.hasFullAccess {
                VStack(spacing: 8) {
                    Text("Sans l’accès complet au disque, les données protégées ne sont pas mesurées, et macOS peut demander l’accès au Bureau, aux Documents, aux Téléchargements ou aux données d’autres apps.").font(.callout).foregroundStyle(.secondary)
                    Button("Autoriser dans Réglages Système…") { StorageModel.openAccessSettings() }.buttonStyle(.link)
                }
                .padding(.top, 10)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ScanningView: View {
    let model: StorageModel
    let progress: DiskScanner.Progress
    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("Analyse de « \(StorageModel.name(of: model.target)) »").font(.headline)
            Text("\(progress.files.formatted(.number.locale(Localization.locale))) fichiers, \(Format.disk(progress.bytes))").monospacedDigit().foregroundStyle(.secondary)
            Text(StorageModel.readable(progress.folder)).font(.callout).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle).frame(width: 480)
            Button("Annuler") { model.stop() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StatusBar: View {
    let model: StorageModel
    let scan: DiskScan
    @State private var showsUnread = false
    var body: some View {
        HStack(spacing: 14) {
            Text("« \(StorageModel.name(of: scan.path)) » : \(Format.disk(scan.root.bytes)), mesurés à \(scan.date.formatted(date: .omitted, time: .shortened))").monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            if scan.unreadCount > 0 {
                Button(Format.count(scan.unreadCount, "dossier non mesuré", "dossiers non mesurés")) { showsUnread = true }
                    .buttonStyle(.link)
                    .popover(isPresented: $showsUnread, arrowEdge: .top) { UnreadView(model: model, scan: scan) }
            }
        }
        .font(.callout).padding(.horizontal, 20).frame(height: 34)
    }
}

private struct UnreadView: View {
    let model: StorageModel
    let scan: DiskScan
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dossiers non mesurés").font(.headline)
            Text(model.hasFullAccess ? "macOS n’a pas autorisé la lecture de ces dossiers. Leur taille manque dans les totaux." : "Leur taille manque dans les totaux. Pour les mesurer, autorisez l’accès complet au disque, puis relancez Myactivities.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) { ForEach(scan.unread, id: \.self) { Text(StorageModel.readable($0)).lineLimit(1).truncationMode(.middle).help($0) } }.font(.callout)
            }
            .frame(height: 150)
            if scan.unreadCount > scan.unread.count { Text("et \(scan.unreadCount - scan.unread.count) autres").font(.callout).foregroundStyle(.secondary) }
            if !model.hasFullAccess { Button("Autoriser dans Réglages Système…") { StorageModel.openAccessSettings() } }
        }
        .padding(16).frame(width: 380)
    }
}

// MARK: Explorateur

/// Couleurs des cinq plus gros éléments d'un dossier, dans un ordre fixe. Le reste est neutre.
/// Écarts vérifiés en clair et en sombre, y compris pour le daltonisme ; le nom accompagne toujours la couleur.
private enum Hue {
    private static let light: [UInt32] = [0x257DE0, 0x00B894, 0x6A4CE2, 0xEE7FAC, 0x008A17]
    private static let dark: [UInt32] = [0x338CED, 0x00A888, 0x9887EF, 0xE24D8B, 0x0AAC23]
    static func color(_ index: Int, _ scheme: ColorScheme) -> Color {
        let list = scheme == .dark ? dark : light
        guard list.indices.contains(index) else { return Color(red: 0.5, green: 0.54, blue: 0.6) }
        return Color(red: Double(list[index] >> 16 & 255) / 255, green: Double(list[index] >> 8 & 255) / 255, blue: Double(list[index] & 255) / 255)
    }
}

private struct ExplorerView: View {
    let model: StorageModel
    /// Élément survolé, montré à la fois dans les blocs et dans la liste.
    @State private var hovered: ObjectIdentifier?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let folder = model.folder {
            VStack(spacing: 0) {
                ExplorerHeader(model: model, folder: folder)
                HStack(spacing: 0) {
                    BlocksView(model: model, folder: folder, hovered: $hovered).padding(EdgeInsets(top: 0, leading: 18, bottom: 18, trailing: 6))
                    ContentList(model: model, folder: folder, hovered: $hovered).frame(width: 318)
                }
                .id(ObjectIdentifier(folder))
                .transition(.opacity)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: ObjectIdentifier(folder))
        }
    }
}

private struct ExplorerHeader: View {
    let model: StorageModel
    let folder: DiskNode
    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    ForEach(model.trail.indices, id: \.self) { index in
                        if index > 0 { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
                        let isLast = index == model.trail.count - 1
                        Button(model.title(at: index)) { model.goBack(to: index) }
                            .buttonStyle(.plain).lineLimit(1).foregroundStyle(isLast ? .primary : .secondary).allowsHitTesting(!isLast)
                            .layoutPriority(isLast ? 1 : 0)
                    }
                }
                .font(.system(size: 17, weight: .semibold))
                Text("\(Format.disk(folder.bytes)), \(folder.files.formatted(.number.locale(Localization.locale))) \(Format.noun(folder.files, "fichier", "fichiers"))").monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let volume = model.volume { VolumeBar(volume: volume, analysed: model.scan?.root.bytes ?? 0).frame(width: 282) }
        }
        .padding(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 18))
    }
}

/// Place du disque : ce qui est analysé, le reste occupé, puis le disponible.
private struct VolumeBar: View {
    let volume: StorageModel.Volume
    var analysed: UInt64 = 0
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let used = volume.total - min(volume.free, volume.total), part = min(analysed, used)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(Format.disk(volume.free)) disponibles").fontWeight(.medium)
                Spacer()
                Text("sur \(Format.disk(volume.total))").foregroundStyle(.secondary)
            }
            .font(.callout).monospacedDigit()
            GeometryReader { area in
                let unit = area.size.width / Double(max(volume.total, 1))
                HStack(spacing: 2) {
                    if part > 0 { Rectangle().fill(Hue.color(0, scheme)).frame(width: max(unit * Double(part), 3)) }
                    Rectangle().fill(.primary.opacity(0.3)).frame(width: max(unit * Double(used - part), 0))
                    Rectangle().fill(.primary.opacity(0.08))
                }
                .clipShape(.capsule)
            }
            .frame(height: 8)
        }
        .help(part > 0 ? String(localized: "En bleu, l’emplacement analysé : \(Format.disk(part))\nEn gris, le reste de l’espace occupé : \(Format.disk(used - part))") : String(localized: "\(Format.disk(used)) occupés"))
        .accessibilityElement(children: .combine)
    }
}

private struct BlocksView: View {
    let model: StorageModel
    let folder: DiskNode
    @Binding var hovered: ObjectIdentifier?

    /// Au-delà, les blocs deviennent illisibles : le reste est regroupé.
    private static let limit = 24

    var body: some View {
        let shown = folder.children.prefix(Self.limit).filter { Double($0.bytes) >= Double(folder.bytes) * 0.006 }
        let rest = folder.bytes - shown.reduce(0) { $0 + $1.bytes }
        GeometryReader { area in
            // Le reste est placé à la fin, même s'il est grand : l'ordre des éléments nommés ne change pas.
            let blocks = Treemap.layout(shown.map { Double($0.bytes) } + (rest > 0 ? [Double(rest)] : []), in: CGRect(origin: .zero, size: area.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, node in
                    Block(model: model, node: node, title: model.title(of: node), size: node.bytes, share: Double(node.bytes) / Double(max(folder.bytes, 1)), rank: index, frame: blocks[index], hovered: hovered == node.id) { model.open(node) }
                        .onHover { hovered = $0 ? node.id : hovered == node.id ? nil : hovered }
                        .contextMenu { FileCommands(path: model.path(of: node)) }
                }
                if rest > 0, let frame = blocks.last { Block(model: model, node: nil, title: shown.isEmpty ? String(localized: "Petits éléments") : String(localized: "Autres"), size: rest, share: Double(rest) / Double(max(folder.bytes, 1)), rank: .max, frame: frame, hovered: false, action: nil) }
            }
        }
        .overlay { if folder.bytes == 0 { Text("Dossier vide").foregroundStyle(.secondary) } }
    }
}

private struct Block: View {
    let model: StorageModel
    let node: DiskNode?
    let title: String
    let size: UInt64
    let share: Double
    let rank: Int
    let frame: CGRect
    let hovered: Bool
    let action: (() -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let width = max(frame.width - 4, 1), height = max(frame.height - 4, 1), color = Hue.color(rank, scheme)
        let shape = RoundedRectangle(cornerRadius: min(12, min(width, height) / 4), style: .continuous)
        Button { action?() } label: {
            shape.fill(color.opacity(scheme == .dark ? 0.3 : 0.2))
                .overlay(alignment: .topLeading) { if let node, node.isFolder, width > 130, height > 110 { inside(node, CGRect(x: 8, y: 46, width: width - 16, height: height - 54), color) } }
                .overlay(alignment: .topLeading) { label(width, height) }
                .overlay { shape.strokeBorder(color, lineWidth: 2).opacity(hovered ? 1 : 0) }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(action != nil)
        .frame(width: width, height: height)
        .offset(x: frame.minX, y: frame.minY)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .help("\(title)\n\(Format.disk(size)), \(Format.percent(share)) du dossier")
        .accessibilityLabel(title).accessibilityValue(Format.disk(size))
    }

    /// Un nom réduit à deux lettres n'aide pas : dans les plus petits blocs, il s'affiche entier ou pas du tout.
    @ViewBuilder private func label(_ width: CGFloat, _ height: CGFloat) -> some View {
        if width > 130, height > 44 {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(Format.disk(size)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.soft).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 8).frame(width: width, alignment: .leading)
        } else if width > 34, height > 20 {
            ViewThatFits(in: [.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Text(Format.disk(size)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.soft)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                Text(title).font(.system(size: 11, weight: .medium)).padding(.horizontal, 7).padding(.vertical, 4)
                Text(title).font(.system(size: 10, weight: .medium)).padding(.horizontal, 5).padding(.vertical, 3)
                Text(width > 50 ? title : "").font(.system(size: 11, weight: .medium)).padding(.horizontal, 7).padding(.vertical, 4)
            }
            .fixedSize(horizontal: false, vertical: false).lineLimit(1)
            .frame(width: width, height: height, alignment: .topLeading)
        }
    }

    /// Aperçu du contenu d'un grand dossier. Le clic ouvre le dossier entier.
    private func inside(_ node: DiskNode, _ area: CGRect, _ color: Color) -> some View {
        let children = node.children.prefix(10).filter { Double($0.bytes) >= Double(node.bytes) * 0.015 }
        let rest = node.bytes - children.reduce(0) { $0 + $1.bytes }, parent = model.path(of: node)
        let blocks = Treemap.layout(children.map { Double($0.bytes) } + (rest > 0 ? [Double(rest)] : []), in: area)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, frame in
                let isRest = index >= children.count
                RoundedRectangle(cornerRadius: min(7, min(frame.width, frame.height) / 4), style: .continuous)
                    .fill(color.opacity(isRest ? 0.1 : scheme == .dark ? 0.34 : 0.24))
                    .overlay(alignment: .topLeading) {
                        if !isRest {
                            ViewThatFits(in: [.horizontal, .vertical]) {
                                Text(model.title(of: children[index], in: parent)).font(.system(size: 11)).foregroundStyle(.soft).padding(.horizontal, 7).padding(.vertical, 5)
                                Color.clear.frame(width: 1, height: 1)
                            }
                            .lineLimit(1)
                        }
                    }
                    .frame(width: max(frame.width - 3, 1), height: max(frame.height - 3, 1))
                    .offset(x: frame.minX + 1.5, y: frame.minY)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ContentList: View {
    let model: StorageModel
    let folder: DiskNode
    @Binding var hovered: ObjectIdentifier?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(Array(folder.children.enumerated()), id: \.element.id) { index, node in
                    let path = model.path(of: node)
                    Button { model.open(node) } label: { line(icon: Image(nsImage: NSWorkspace.shared.icon(forFile: path)), title: model.title(of: node), size: node.bytes, color: Hue.color(index, scheme), opens: node.isFolder) }
                        .buttonStyle(.plain)
                        .background(.primary.opacity(hovered == node.id ? 0.07 : 0), in: .rect(cornerRadius: 10))
                        .onHover { hovered = $0 ? node.id : hovered == node.id ? nil : hovered }
                        .contextMenu { FileCommands(path: path) }
                        .help(node.isFolder ? String(localized: "\(node.files.formatted(.number.locale(Localization.locale))) \(Format.noun(node.files, "fichier", "fichiers"))") : node.name)
                }
                if folder.small > 0 { line(icon: Image(systemName: "square.stack.3d.up"), title: String(localized: "Petits éléments"), size: folder.small, color: Hue.color(.max, scheme), opens: false).foregroundStyle(.secondary).help("Moins de 1 Mo chacun") }
            }
            .padding(EdgeInsets(top: 0, leading: 6, bottom: 12, trailing: 10))
        }
    }

    private func line(icon: Image, title: String, size: UInt64, color: Color, opens: Bool) -> some View {
        HStack(spacing: 10) {
            icon.resizable().scaledToFit().frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(Format.disk(size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.soft).fixedSize()
                }
                Capsule().fill(.primary.opacity(0.07)).frame(height: 4)
                    .overlay(alignment: .leading) { GeometryReader { area in Capsule().fill(color).frame(width: max(area.size.width * Double(size) / Double(max(folder.bytes, 1)), 4)) } }
            }
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.soft).opacity(opens ? 1 : 0).accessibilityHidden(true)
        }
        .padding(.horizontal, 10).frame(minHeight: 46).contentShape(.rect)
    }
}

/// Seules commandes proposées sur un fichier : aucune ne le modifie.
private struct FileCommands: View {
    let path: String
    var body: some View {
        Button("Afficher dans le Finder") { StorageModel.reveal(path) }
        Button("Copier le chemin") { StorageModel.copy(path) }
    }
}

// MARK: Gros fichiers

private struct LargeFilesView: View {
    @Bindable var model: StorageModel
    @State private var selection: String?
    @State private var order = [KeyPathComparator(\LargeFile.bytes, order: .reverse)]

    var body: some View {
        let files = model.largeFiles.sorted(using: order)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Taille", selection: $model.minimum) {
                    ForEach([50_000_000, 100_000_000, 500_000_000, 1_000_000_000, 5_000_000_000] as [UInt64], id: \.self) { Text("Plus de \(Format.disk($0))").tag($0) }
                }
                .fixedSize()
                Picker("Type", selection: $model.kind) {
                    Text("Tous").tag(FileKind?.none)
                    Divider()
                    ForEach(FileKind.allCases, id: \.self) { Text($0.title).tag(FileKind?.some($0)) }
                }
                .fixedSize()
                TextField("Nom", text: $model.search, prompt: Text("Rechercher un nom")).labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                Spacer(minLength: 0)
                Text("\(Format.count(files.count, "fichier", "fichiers")), \(Format.disk(files.reduce(0) { $0 + $1.bytes }))").monospacedDigit().foregroundStyle(.secondary).fixedSize()
            }
            .padding(.horizontal, 16).frame(height: 46)
            Table(files, selection: $selection, sortOrder: $order) {
                TableColumn("Nom", value: \.name) { file in
                    HStack(spacing: 9) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
                        TwoLines(title: file.name, subtitle: StorageModel.readable((file.path as NSString).deletingLastPathComponent)).truncationMode(.middle)
                    }
                    .frame(minHeight: 36)
                }
                .width(min: 260, ideal: 440)
                TableColumn("Type") { file in Label(file.kind.title, systemImage: file.kind.symbol).foregroundStyle(.secondary) }.width(min: 90, ideal: 130)
                TableColumn("Modifié", value: \.modified) { Text($0.modified.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary) }.width(min: 80, ideal: 110)
                TableColumn("Taille", value: \.bytes) { Text(Format.disk($0.bytes)).monospacedDigit() }.width(min: 70, ideal: 80).alignment(.trailing)
            }
            .contextMenu(forSelectionType: String.self) { if let path = $0.first { FileCommands(path: path) } } primaryAction: { if let path = $0.first { StorageModel.reveal(path) } }
            .overlay { if files.isEmpty { ContentUnavailableView("Aucun fichier", systemImage: "doc", description: Text("Aucun fichier ne correspond à ces critères.")) } }
        }
    }
}
