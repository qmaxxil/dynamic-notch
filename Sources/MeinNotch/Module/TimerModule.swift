import AppKit
import SwiftUI

/// Kurzer Timer oder Lerntimer (25 Min lernen, 5 Min Pause, nach 4 Runden 15 Min).
/// Läuft er, steht er immer neben der Kamera.
@MainActor
final class TimerModule: ObservableObject, NotchModule {
    let id = "timer"
    let title = "Timer"
    let icon = "timer"
    var onLiveChange: (() -> Void)?

    enum Phase: Equatable {
        case simple, focus(round: Int), pause(round: Int)
        var isPause: Bool { if case .pause = self { true } else { false } }
        var color: Color { isPause ? .green : .orange }
        var symbol: String {
            switch self {
            case .simple: "timer"
            case .focus: "book.fill"
            case .pause: "cup.and.saucer.fill"
            }
        }
        var label: String {
            switch self {
            case .simple: "Timer"
            case .focus(let round): "Lernen · Runde \(round)"
            case .pause(let round): round % 4 == 0 ? "Lange Pause" : "Pause"
            }
        }
    }

    static let focusMinutes = 25, pauseMinutes = 5, longPauseMinutes = 15

    @Published private(set) var range: ClosedRange<Date>?
    @Published private(set) var phase: Phase = .simple
    private var finish: Timer?

    var view: AnyView { AnyView(TimerModuleView(module: self)) }

    var live: LiveActivity? {
        guard let range else { return nil }
        return LiveActivity(
            priority: 50,
            left: AnyView(Image(systemName: phase.symbol).foregroundStyle(phase.color)),
            right: AnyView(Text(timerInterval: range, countsDown: true).monospacedDigit().foregroundStyle(phase.color))
        )
    }

    func start(minutes: Int) { run(.simple, minutes: Double(minutes)) }

    func startStudy() { run(.focus(round: 1), minutes: Double(Self.focusMinutes)) }

    /// Nächste Phase des Lerntimers, aufgerufen am Ende oder über „Überspringen“.
    nonisolated static func next(after phase: Phase) -> (Phase, Int)? {
        switch phase {
        case .simple: nil
        case .focus(let round): (.pause(round: round), round % 4 == 0 ? longPauseMinutes : pauseMinutes)
        case .pause(let round): (.focus(round: round + 1), focusMinutes)
        }
    }

    func skip() {
        guard let (phase, minutes) = Self.next(after: phase) else { return stop() }
        run(phase, minutes: Double(minutes))
    }

    private func run(_ phase: Phase, minutes: Double) {
        finish?.invalidate()
        let now = Date()
        let end = now.addingTimeInterval(minutes * 60)
        self.phase = phase
        range = now...end
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                NSSound(named: self.phase.isPause || self.phase == .simple ? "Glass" : "Hero")?.play()
                self.phase == .simple ? self.stop() : self.skip()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        finish = timer
        onLiveChange?()
    }

    func stop() {
        finish?.invalidate()
        finish = nil
        range = nil
        phase = .simple
        onLiveChange?()
    }

    /// Nur für Snapshots.
    func preview(_ phase: Phase, remaining: TimeInterval) {
        self.phase = phase
        range = Date().addingTimeInterval(remaining - Double(Self.focusMinutes * 60))...Date().addingTimeInterval(remaining)
        onLiveChange?()
    }
}

private struct TimerModuleView: View {
    @ObservedObject var module: TimerModule

    var body: some View {
        if let range = module.range { running(range) } else { choose }
    }

    private func running(_ range: ClosedRange<Date>) -> some View {
        VStack(spacing: 6) {
            Label(module.phase.label, systemImage: module.phase.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(module.phase.color)
            Text(timerInterval: range, countsDown: true)
                .font(.system(size: 46, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                if module.phase != .simple {
                    Button(module.phase.isPause ? "Weiterlernen" : "Pause machen") { module.skip() }.buttonStyle(PillButtonStyle())
                }
                Button("Stoppen") { module.stop() }.buttonStyle(PillButtonStyle())
            }
        }
    }

    private var choose: some View {
        HStack(spacing: 12) {
            Button { module.startStudy() } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Lerntimer", systemImage: "book.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.orange)
                    Text("\(TimerModule.focusMinutes) Min lernen, \(TimerModule.pauseMinutes) Min Pause,\nnach 4 Runden \(TimerModule.longPauseMinutes) Min")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.leading)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(.white.opacity(0.1), in: .rect(cornerRadius: 16, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 8) {
                Text("Kurzer Timer").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach([5, 15, 25, 50], id: \.self) { minutes in
                        Button("\(minutes) Min") { module.start(minutes: minutes) }.buttonStyle(PillButtonStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: 120)
    }
}

struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.white.opacity(configuration.isPressed ? 0.3 : 0.15), in: .capsule)
            .contentShape(.capsule)
    }
}
