import AudioToolbox
import CoreAudio
import SwiftUI

/// Kein Tab. Zeigt nur eine kleine Warnung neben der Kamera, wenn über Kopfhörer lauter als 80 % gehört wird.
/// Einmal beim Überschreiten, 3 Sekunden lang. Erst wieder, wenn die Lautstärke vorher unter 80 % war.
/// Läuft über CoreAudio-Meldungen, also ohne Abfrage im Leerlauf und ohne zusätzliche Rechte.
@MainActor
final class LoudnessModule: ObservableObject, NotchModule {
    let id = "laut"
    let title = "Lautstärke-Warnung"
    let icon = "ear"
    let showsTab = false
    var onLiveChange: (() -> Void)?
    var view: AnyView { AnyView(EmptyView()) }

    static let limit: Float = 0.8
    @Published private(set) var warning: Int?
    private var warned = false
    private var hide: Task<Void, Never>?
    private var stopDevice: [() -> Void] = []

    init(watch: Bool = true) {
        guard watch else { return }
        AudioOutput.observe(AudioOutput.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.attach() }
        attach()
    }

    var live: LiveActivity? {
        guard let warning else { return nil }
        return LiveActivity(
            priority: 85,
            left: AnyView(Image(systemName: "headphones").font(.system(size: 11)).foregroundStyle(.yellow.opacity(0.85))),
            right: AnyView(Text("\(warning)%").font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(.yellow.opacity(0.85)))
        )
    }

    private func attach() {
        stopDevice.forEach { $0() }
        let device = AudioOutput.defaultDevice
        stopDevice = [
            AudioOutput.observe(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput) { [weak self] in self?.changed() },
            AudioOutput.observe(device, kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput) { [weak self] in self?.changed() },
        ]
        changed(silently: true)
    }

    private func changed(silently: Bool = false) {
        let device = AudioOutput.defaultDevice
        evaluate(volume: AudioOutput.volume(device) ?? 0, headphones: AudioOutput.isHeadphones(device), silently: silently)
    }

    /// silently: beim Start oder Gerätewechsel nur den Stand merken, nicht sofort warnen.
    func evaluate(volume: Float, headphones: Bool, silently: Bool = false) {
        let loud = headphones && volume > Self.limit
        guard loud else {
            warned = false
            return
        }
        guard !warned else { return }
        warned = true
        guard !silently else { return }
        warning = Int((volume * 100).rounded())
        onLiveChange?()
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            clearPreview()
        }
    }

    /// Auch für Snapshots.
    func clearPreview() {
        warning = nil
        onLiveChange?()
    }
}
