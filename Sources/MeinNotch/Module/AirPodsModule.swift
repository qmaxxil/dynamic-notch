import CoreAudio
import Foundation
import SwiftUI

/// Aktueller Akkustand verbundener AirPods, für die kleine Anzeige im Musik-Tab. nil = nicht verbunden.
@MainActor
final class AirPodsBattery: ObservableObject {
    static let shared = AirPodsBattery()
    @Published var battery: AirPodsModule.Battery?
}

/// Kein Tab. Zeigt sich nur kurz, wenn bei verbundenen AirPods ein Teil (links, rechts, Case) unter 20 % fällt.
@MainActor
final class AirPodsModule: ObservableObject, NotchModule {
    let id = "airpods"
    let title = "AirPods"
    let icon = "airpodspro"
    let showsTab = false
    var onLiveChange: (() -> Void)?
    var view: AnyView { AnyView(EmptyView()) }

    struct Battery: Equatable {
        var left: Int?, right: Int?, case_: Int?, main: Int?
        var lowest: Int? { [left, right, case_, main].compactMap { $0 }.min() }
    }

    static let warnBelow = 20
    static let interval: TimeInterval = 20 * 60
    @Published private(set) var warning: Battery?
    private var warnedAt: Int?
    private var hide: Task<Void, Never>?
    private var poll: Timer?
    private var stopDeviceWatch: () -> Void = {}

    private let watching: Bool

    init(watch: Bool = true) {
        watching = watch
        guard watch else { return }
        stopDeviceWatch = AudioOutput.observe(AudioOutput.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.deviceChanged() }
        deviceChanged()
    }

    var live: LiveActivity? {
        guard let warning, let lowest = warning.lowest else { return nil }
        return LiveActivity(
            priority: 95,
            left: AnyView(Image(systemName: "airpodspro").foregroundStyle(.white)),
            right: AnyView(BatteryLabel(percent: lowest))
        )
    }

    /// Nur solange ein Bluetooth-Kopfhörer verbunden ist: einmal beim Verbinden, dann alle 20 Minuten. Sonst gar nicht.
    private func deviceChanged() {
        poll?.invalidate()
        poll = nil
        warnedAt = nil
        guard AudioOutput.isBluetooth(AudioOutput.defaultDevice) else {
            AirPodsBattery.shared.battery = nil
            return
        }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
        Task { try? await Task.sleep(for: .seconds(3)); check() }
    }

    private func check() {
        Task.detached {
            let battery = Self.read()
            await MainActor.run { self.evaluate(battery) }
        }
    }

    func evaluate(_ battery: Battery?) {
        if watching { AirPodsBattery.shared.battery = battery }
        guard let battery, let lowest = battery.lowest else { return }
        // Einmal unter 20 % und noch einmal unter 10 % melden, nicht ständig.
        let level = lowest < 10 ? 10 : lowest < Self.warnBelow ? 20 : nil
        guard let level, warnedAt != level else {
            if lowest >= Self.warnBelow { warnedAt = nil }
            return
        }
        warnedAt = level
        warning = battery
        onLiveChange?()
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            warning = nil
            onLiveChange?()
        }
    }

    nonisolated static func read() -> Battery? {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return parse(data)
    }

    /// Liest die Akkustände des verbundenen Apple-Kopfhörers aus der Ausgabe von system_profiler.
    nonisolated static func parse(_ data: Data) -> Battery? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        func percent(_ value: Any?) -> Int? { (value as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)) } }
        for section in sections {
            for device in (section["device_connected"] as? [[String: Any]]) ?? [] {
                for case let info as [String: Any] in device.values {
                    let battery = Battery(left: percent(info["device_batteryLevelLeft"]), right: percent(info["device_batteryLevelRight"]),
                                          case_: percent(info["device_batteryLevelCase"]), main: percent(info["device_batteryLevelMain"]))
                    if (info["device_minorType"] as? String) == "Headphones", battery.lowest != nil { return battery }
                }
            }
        }
        return nil
    }

    /// Nur für Snapshots.
    func clearPreview() {
        warning = nil
        onLiveChange?()
    }

    /// Nur für Snapshots.
    func preview(_ battery: Battery) {
        warning = battery
        onLiveChange?()
    }
}

private struct BatteryLabel: View {
    let percent: Int
    var body: some View {
        HStack(spacing: 3) {
            Text("\(percent)%").font(.system(size: 11, weight: .semibold)).monospacedDigit()
            Image(systemName: percent < 10 ? "battery.0percent" : "battery.25percent")
        }
        .foregroundStyle(percent < 10 ? .red : .yellow)
    }
}
