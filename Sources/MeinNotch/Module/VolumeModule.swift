import AudioToolbox
import CoreAudio
import SwiftUI

/// Kein Tab. Zeigt beim Ändern der Lautstärke kurz Symbol und Balken neben der Kamera.
/// Läuft über CoreAudio-Meldungen, also ohne Abfrage im Leerlauf und ohne zusätzliche Rechte.
@MainActor
final class VolumeModule: ObservableObject, NotchModule {
    let id = "lautstaerke"
    let title = "Lautstärke"
    let icon = "speaker.wave.2"
    let showsTab = false
    var onLiveChange: (() -> Void)?
    var view: AnyView { AnyView(EmptyView()) }

    @Published private(set) var level: Float?
    @Published private(set) var muted = false
    private var hide: Task<Void, Never>?
    private var stopDevice: [() -> Void] = []

    init(watch: Bool = true) {
        guard watch else { return }
        AudioOutput.observe(AudioOutput.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.attach() }
        attach()
    }

    var live: LiveActivity? {
        guard let level else { return nil }
        return LiveActivity(
            priority: 90,
            left: AnyView(Image(systemName: Self.symbol(level: level, muted: muted)).foregroundStyle(.white).contentTransition(.symbolEffect(.replace))),
            right: AnyView(LevelBar(value: muted ? 0 : Double(level)))
        )
    }

    nonisolated static func symbol(level: Float, muted: Bool) -> String {
        if muted || level == 0 { return "speaker.slash.fill" }
        return level < 0.34 ? "speaker.wave.1.fill" : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    private func attach() {
        stopDevice.forEach { $0() }
        let device = AudioOutput.defaultDevice
        stopDevice = [
            AudioOutput.observe(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput) { [weak self] in self?.changed() },
            AudioOutput.observe(device, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput) { [weak self] in self?.changed() },
        ]
    }

    private func changed() {
        let device = AudioOutput.defaultDevice
        guard let value = AudioOutput.volume(device) else { return }
        show(level: value, muted: AudioOutput.isMuted(device))
    }

    /// Nur für Snapshots.
    func clearPreview() {
        level = nil
        onLiveChange?()
    }

    func show(level value: Float, muted: Bool) {
        let wasHidden = level == nil
        level = value
        self.muted = muted
        if wasHidden { onLiveChange?() }
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            level = nil
            onLiveChange?()
        }
    }
}

/// Schmaler Balken für Lautstärke, passt in den Flügel neben der Kamera.
struct LevelBar: View {
    let value: Double
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white).frame(width: max(4, geometry.size.width * value))
            }
        }
        .frame(width: 40, height: 5)
        .animation(.smooth(duration: 0.15), value: value)
    }
}
