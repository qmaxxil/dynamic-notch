import AppKit
import ServiceManagement

/// Dasselbe Menü wie am Menüleisten-Symbol, aufrufbar über das Zahnrad in der Notch.
@MainActor
enum AppMenu {
    static var menu: NSMenu?
    static func show() {
        menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: NotchController?
    private var statusItem: NSStatusItem?
    private let moveItem = NSMenuItem(title: "Dateien verschieben statt kopieren", action: #selector(toggleMove), keyEquivalent: "")
    private let glassItem = NSMenuItem(title: "Ganz klares Glas (ohne Unschärfe)", action: #selector(toggleGlass), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Beim Anmelden starten", action: #selector(toggleLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = NotchController(model: NotchModel(modules: AppModules.all()))
        self.controller = controller
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--zeige"), args.count > index + 1 { controller.pinOpen(args[index + 1]) }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Notch-Erweiterung für MacBook")
        let menu = NSMenu()
        menu.delegate = self
        moveItem.target = self
        menu.addItem(moveItem)
        glassItem.target = self
        menu.addItem(glassItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Notch-Erweiterung für MacBook beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        AppMenu.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        moveItem.state = UserDefaults.standard.bool(forKey: FilesModule.movesFilesKey) ? .on : .off
        glassItem.state = UserDefaults.standard.bool(forKey: NotchGlass.key) ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    /// Haken an: ganz klar ohne Unschärfe. Haken aus (Standard): dichtes Liquid Glass.
    @objc private func toggleGlass() {
        UserDefaults.standard.set(glassItem.state != .on, forKey: NotchGlass.key)
    }

    @objc private func toggleMove() {
        UserDefaults.standard.set(moveItem.state != .on, forKey: FilesModule.movesFilesKey)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let args = CommandLine.arguments
    if args.contains("--selbsttest") { exit(SelfTest.run() ? 0 : 1) }
    if let index = args.firstIndex(of: "--snapshot"), args.count > index + 1 {
        do {
            try Snapshot.writeAll(to: URL(filePath: args[index + 1]))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("Snapshot fehlgeschlagen: \(error)\n".utf8))
            exit(1)
        }
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
