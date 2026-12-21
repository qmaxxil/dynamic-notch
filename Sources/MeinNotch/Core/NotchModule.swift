import SwiftUI

/// Was in der geschlossenen Notch links und rechts neben der Kamera steht.
struct LiveActivity {
    /// Höchste Priorität gewinnt, es wird immer nur eine Aktivität gezeigt.
    let priority: Int
    let left: AnyView
    let right: AnyView
}

/// Ein Modul ist ein Tab in der offenen Notch. Neue Module in `AppModules.all` eintragen.
@MainActor
protocol NotchModule: AnyObject {
    var id: String { get }
    var title: String { get }
    /// Name eines SF Symbols.
    var icon: String { get }
    var view: AnyView { get }
    /// nil = nichts in der geschlossenen Notch zeigen.
    var live: LiveActivity? { get }
    /// Aufrufen, sobald sich `live` ändert. Wird vom NotchModel gesetzt.
    var onLiveChange: (() -> Void)? { get set }
    /// false: läuft nur im Hintergrund und zeigt sich neben der Kamera (Lautstärke, AirPods, Downloads).
    var showsTab: Bool { get }
}

extension NotchModule {
    var showsTab: Bool { true }
}

@MainActor
enum AppModules {
    static func all() -> [NotchModule] {
        [MusicModule(), FilesModule(), CalendarModule(), ClipboardModule(), TimerModule(),
         LoudnessModule(), AirPodsModule(), DownloadsModule()]
    }
}
