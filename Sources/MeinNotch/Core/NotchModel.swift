import SwiftUI

@MainActor
final class NotchModel: ObservableObject {
    static let openSize = CGSize(width: 700, height: 236)
    static let wingWidth: CGFloat = 64

    let modules: [NotchModule]
    @Published var isOpen = false
    @Published var selectedID: String
    /// Eine Datei wird gerade über die Notch gezogen: statt der Tabs erscheinen die Ziehflächen.
    @Published var isDropping = false
    /// Nur für die Sichtprüfung (`--zeige`): Notch bleibt offen.
    var isPinned = false
    @Published private(set) var live: LiveActivity?
    /// Größe der echten Notch (oder der Pille auf Displays ohne Notch).
    @Published var notchSize = CGSize(width: 185, height: 32)

    init(modules: [NotchModule]) {
        self.modules = modules
        // Mit dem zuletzt angeklickten Tab öffnen, auch nach einem Neustart.
        let last = UserDefaults.standard.string(forKey: "letzterTab")
        selectedID = modules.first { $0.id == last && $0.showsTab }?.id ?? modules.first(where: \.showsTab)?.id ?? ""
        for module in modules {
            module.onLiveChange = { [weak self] in self?.refreshLive() }
        }
        refreshLive()
    }

    var files: FilesModule? { modules.lazy.compactMap { $0 as? FilesModule }.first }
    var selected: NotchModule? { modules.first { $0.id == selectedID } }

    var closedSize: CGSize {
        CGSize(width: notchSize.width + (live == nil ? 0 : 2 * Self.wingWidth), height: notchSize.height)
    }

    var currentSize: CGSize { isOpen ? Self.openSize : closedSize }

    private func refreshLive() {
        let next = modules.compactMap(\.live).max { $0.priority < $1.priority }
        withAnimation(.smooth(duration: 0.3)) { live = next }
    }
}
