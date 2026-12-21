import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

enum FileAction: String, CaseIterable, Identifiable {
    case shelf, airdrop, pdf, zip, documents, downloads, desktop, shrink
    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelf: "Ablage"
        case .airdrop: "AirDrop"
        case .pdf: "Als PDF"
        case .zip: "Als ZIP"
        case .shrink: "Verkleinern"
        case .documents: "Dokumente"
        case .downloads: "Downloads"
        case .desktop: "Schreibtisch"
        }
    }

    var icon: String {
        switch self {
        case .shelf: "tray.and.arrow.down.fill"
        case .airdrop: "dot.radiowaves.left.and.right"
        case .pdf: "doc.richtext.fill"
        case .zip: "doc.zipper"
        case .shrink: "arrow.down.right.and.arrow.up.left"
        case .documents: "folder.fill"
        case .downloads: "arrow.down.circle.fill"
        case .desktop: "menubar.dock.rectangle"
        }
    }

    var color: Color {
        switch self {
        case .shelf: .white
        case .airdrop: .cyan
        case .pdf: .red
        case .zip: .yellow
        case .shrink: .green
        case .documents, .downloads, .desktop: .blue
        }
    }

    var folder: URL? {
        let directory: FileManager.SearchPathDirectory
        switch self {
        case .documents: directory = .documentDirectory
        case .downloads: directory = .downloadsDirectory
        case .desktop: directory = .desktopDirectory
        default: return nil
        }
        return FileManager.default.urls(for: directory, in: .userDomainMask).first
    }
}

@MainActor
final class FilesModule: ObservableObject, NotchModule {
    static let movesFilesKey = "dateienVerschieben"

    let id = "dateien"
    let title = "Dateien"
    let icon = "tray.full.fill"
    var onLiveChange: (() -> Void)?

    struct Status: Equatable { var text: String; var isError = false }

    @Published private(set) var items: [URL]
    @Published var selection: Set<URL> = []
    @Published private(set) var status: Status?
    @Published private(set) var isBusy = false
    /// Während eine Datei aus der Ablage gezogen wird, muss die Notch offen bleiben.
    var isDraggingOut = false

    let workFolder: URL
    private let persists: Bool

    init(workFolder: URL? = nil) {
        persists = workFolder == nil
        self.workFolder = workFolder ?? URL.applicationSupportDirectory.appending(path: "MeinNotch/Ablage")
        try? FileManager.default.createDirectory(at: self.workFolder, withIntermediateDirectories: true)
        let saved = persists ? UserDefaults.standard.stringArray(forKey: "ablage") ?? [] : []
        items = saved.map { URL(filePath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    var view: AnyView { AnyView(FilesModuleView(module: self)) }

    var live: LiveActivity? {
        guard !items.isEmpty else { return nil }
        return LiveActivity(
            priority: 5,
            left: AnyView(Image(systemName: "tray.full.fill").foregroundStyle(.white.opacity(0.8))),
            right: AnyView(Text("\(items.count)").foregroundStyle(.white.opacity(0.8)))
        )
    }

    /// Auswahl in Ablage-Reihenfolge; ohne Auswahl sind alle gemeint.
    var targets: [URL] { selection.isEmpty ? items : items.filter(selection.contains) }

    func add(_ urls: [URL]) {
        items.append(contentsOf: urls.filter { !items.contains($0) })
        save()
    }

    /// Entfernt nur aus der Ablage. Selbst erzeugte Dateien wandern in den Papierkorb, Originale bleiben liegen.
    func remove(_ urls: [URL]) {
        items.removeAll(where: urls.contains)
        selection.subtract(urls)
        let own = urls.filter { isOwn($0) }
        if !own.isEmpty { NSWorkspace.shared.recycle(own) }
        save()
    }

    private func isOwn(_ url: URL) -> Bool {
        url.deletingLastPathComponent().standardizedFileURL.path == workFolder.standardizedFileURL.path
    }

    private func save() {
        if persists { UserDefaults.standard.set(items.map(\.path), forKey: "ablage") }
        onLiveChange?()
    }

    func perform(_ action: FileAction, on urls: [URL]) async {
        guard !urls.isEmpty else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            switch action {
            case .shelf:
                add(urls)
                status = nil
            case .airdrop:
                add(urls)
                guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
                    throw FileError("AirDrop ist gerade nicht verfügbar")
                }
                NSApp.activate(ignoringOtherApps: true)
                service.perform(withItems: urls)
                status = Status(text: "AirDrop geöffnet")
            case .pdf:
                show(result: try FileActions.makePDF(from: urls, in: workFolder))
            case .zip:
                let folder = workFolder
                show(result: try await Task.detached { try FileActions.zip(urls, in: folder) }.value)
            case .shrink:
                let folder = workFolder
                let results = try await Task.detached { try urls.map { try FileActions.shrinkImage($0, in: folder) } }.value
                add(results)
                selection = Set(results)
                status = Status(text: results.count == 1 ? "Verkleinert auf \(Self.size(results[0]))" : "\(results.count) Bilder verkleinert")
            case .documents, .downloads, .desktop:
                guard let folder = action.folder else { return }
                try await transfer(urls, to: folder)
            }
        } catch {
            status = Status(text: error.localizedDescription, isError: true)
        }
    }

    private func show(result: URL) {
        add([result])
        selection = [result]
        status = Status(text: "„\(result.lastPathComponent)“ erstellt (\(Self.size(result)))")
    }

    func transfer(_ urls: [URL], to folder: URL) async throws {
        let moves = UserDefaults.standard.bool(forKey: Self.movesFilesKey)
        try await Task.detached {
            for url in urls { _ = try moves ? FileActions.move(url, to: folder) : FileActions.copy(url, to: folder) }
        }.value
        if moves {
            items.removeAll(where: urls.contains)
            selection.subtract(urls)
            save()
        }
        let count = urls.count == 1 ? "„\(urls[0].lastPathComponent)“" : "\(urls.count) Dateien"
        status = Status(text: "\(count) nach \(FileManager.default.displayName(atPath: folder.path)) \(moves ? "verschoben" : "kopiert")")
    }

    func chooseFolder() {
        let urls = targets
        guard !urls.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Hierhin"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            Task { @MainActor in
                do { try await self?.transfer(urls, to: folder) } catch {
                    self?.status = Status(text: error.localizedDescription, isError: true)
                }
            }
        }
    }

    static func size(_ url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: Hereinziehen

    static let dropTypes: [UTType] = [.fileURL, .image, .pdf]

    /// Dateien kommen als Pfad; Bilder aus dem Browser nur als Daten, die werden in der Ablage gespeichert.
    func load(_ providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                if let url = await withCheckedContinuation({ continuation in
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
                }) { urls.append(url) }
            } else if let type = provider.registeredTypeIdentifiers.first(where: { id in
                UTType(id).map { $0.conforms(to: .image) || $0.conforms(to: .pdf) } ?? false
            }) {
                let folder = workFolder
                if let url: URL = await withCheckedContinuation({ continuation in
                    _ = provider.loadFileRepresentation(forTypeIdentifier: type) { file, _ in
                        // Die Datei gibt es nur während dieses Aufrufs.
                        continuation.resume(returning: file.flatMap { try? FileActions.copy($0, to: folder) })
                    }
                }) { urls.append(url) }
            }
        }
        if urls.isEmpty { status = Status(text: "Damit kann ich nichts anfangen", isError: true) }
        return urls
    }

    func drop(_ providers: [NSItemProvider], action: FileAction) {
        Task { await perform(action, on: await load(providers)) }
    }
}

/// Erscheint, solange eine Datei über die Notch gezogen wird.
struct DropZonesView: View {
    let module: FilesModule
    let onDrop: () -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(FileAction.allCases) { action in
                DropZone(action: action) { providers in
                    module.drop(providers, action: action)
                    onDrop()
                }
            }
        }
    }
}

private struct DropZone: View {
    let action: FileAction
    let onDrop: ([NSItemProvider]) -> Void
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: action.icon).font(.system(size: 22, weight: .medium)).foregroundStyle(action.color)
            Text(action.title).font(.system(size: 12, weight: .semibold))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 78)
        .background(.white.opacity(isTargeted ? 0.3 : 0.1), in: .rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(isTargeted ? 0.7 : 0.12)))
        .scaleEffect(isTargeted ? 1.04 : 1)
        .animation(.spring(duration: 0.25), value: isTargeted)
        .onDrop(of: FilesModule.dropTypes, isTargeted: $isTargeted) { providers in
            onDrop(providers)
            return true
        }
    }
}

private struct FilesModuleView: View {
    @ObservedObject var module: FilesModule

    var body: some View {
        if module.items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 30)).foregroundStyle(.white.opacity(0.7))
                Text("Zieh Dateien auf die Notch").font(.system(size: 15, weight: .semibold))
                Text(module.status?.text ?? "AirDrop, PDF, ZIP, Verkleinern oder ab in einen Ordner")
                    .font(.system(size: 12))
                    .foregroundStyle(module.status?.isError == true ? .orange : .white.opacity(0.6))
            }
        } else {
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(module.items, id: \.self) { FileTile(url: $0, module: module) }
                    }
                }
                Text(module.status?.text ?? hint)
                    .font(.system(size: 11, weight: .medium)).lineLimit(1)
                    .foregroundStyle(module.status?.isError == true ? .orange : .white.opacity(0.65))
                actions.disabled(module.isBusy).opacity(module.isBusy ? 0.5 : 1)
            }
        }
    }

    private var hint: String {
        module.selection.isEmpty ? "Aktionen gelten für alle. Antippen wählt einzelne aus." : "\(module.selection.count) ausgewählt"
    }

    private var actions: some View {
        HStack(spacing: 5) {
            ForEach(FileAction.allCases.filter { $0 != .shelf }) { action in
                iconButton(action.icon, action.title, action.color) {
                    Task { await module.perform(action, on: module.targets) }
                }
            }
            iconButton("folder.badge.plus", "Ordner …", .blue) { module.chooseFolder() }
            iconButton("xmark", "Entfernen", .white) { module.remove(module.targets) }
        }
    }

    private func iconButton(_ icon: String, _ title: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(color).frame(height: 17)
                Text(title).font(.system(size: 9.5, weight: .medium)).lineLimit(1).fixedSize()
            }
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct FileTile: View {
    let url: URL
    @ObservedObject var module: FilesModule
    @State private var thumbnail: NSImage?

    private var isSelected: Bool { module.selection.contains(url) }

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: thumbnail ?? NSWorkspace.shared.icon(forFile: url.path))
                .resizable().scaledToFit()
                .frame(width: 58, height: 50)
                .clipShape(.rect(cornerRadius: 5))
            Text(url.lastPathComponent).font(.system(size: 10)).lineLimit(1).truncationMode(.middle)
        }
        .frame(width: 80)
        .padding(.vertical, 6)
        .background(.white.opacity(isSelected ? 0.28 : 0.07), in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(isSelected ? 0.6 : 0)))
        .contentShape(.rect)
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onTapGesture {
            if isSelected { module.selection.remove(url) } else { module.selection.insert(url) }
        }
        .onDrag {
            module.isDraggingOut = true
            return NSItemProvider(object: url as NSURL)
        }
        .contextMenu {
            Button("Öffnen") { NSWorkspace.shared.open(url) }
            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Aus Ablage entfernen") { module.remove([url]) }
        }
        .help("Doppelklick öffnet, Ziehen nimmt die Datei heraus")
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: 58, height: 50), scale: 2, representationTypes: .thumbnail
            )
            thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}
