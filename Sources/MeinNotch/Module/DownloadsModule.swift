import Foundation
import SwiftUI

/// Kein Tab. Zeigt einen laufenden Safari-Download klein neben der Kamera.
/// Beobachtet den Ordner Downloads und liest den Fortschritt nur, solange eine .download-Datei da ist.
@MainActor
final class DownloadsModule: ObservableObject, NotchModule {
    let id = "downloads"
    let title = "Downloads"
    let icon = "arrow.down.circle"
    let showsTab = false
    var onLiveChange: (() -> Void)?
    var view: AnyView { AnyView(EmptyView()) }

    @Published private(set) var progress: Double?
    private var active = false
    private var source: DispatchSourceFileSystemObject?
    private var poll: Timer?
    private let folder: URL

    init(folder: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Downloads"), watch: Bool = true) {
        self.folder = folder
        guard watch else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scan() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
        scan()
    }

    var live: LiveActivity? {
        guard active else { return nil }
        return LiveActivity(
            priority: 20,
            left: AnyView(Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)),
            right: AnyView(Group {
                if let progress { Text("\(Int(progress * 100))%").font(.system(size: 11, weight: .semibold)).monospacedDigit() }
                else { ProgressView().controlSize(.mini) }
            }.foregroundStyle(.white))
        )
    }

    private func scan() {
        let running = Self.progress(in: folder)
        let isActive = running != nil
        progress = running ?? nil
        if isActive != active {
            active = isActive
            onLiveChange?()
        }
        // Während eines Downloads jede Sekunde nachsehen, sonst gar nicht.
        if isActive, poll == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.scan() } }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            poll = timer
        } else if !isActive {
            poll?.invalidate()
            poll = nil
        }
    }

    /// nil: kein Download. .some(nil): Download ohne bekannte Größe. Sonst 0…1 für den größten laufenden Download.
    nonisolated static func progress(in folder: URL) -> Double?? {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let downloads = items.filter { $0.pathExtension == "download" }
        guard !downloads.isEmpty else { return nil }
        let values = downloads.compactMap { bundle -> Double? in
            guard let info = NSDictionary(contentsOf: bundle.appending(path: "Info.plist")),
                  let done = (info["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.doubleValue,
                  let total = (info["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.doubleValue, total > 0 else { return nil }
            return min(done / total, 1)
        }
        return .some(values.min())
    }

    /// Nur für Snapshots.
    func clearPreview() {
        active = false
        onLiveChange?()
    }

    /// Nur für Snapshots.
    func preview(_ value: Double) {
        active = true
        progress = value
        onLiveChange?()
    }
}
