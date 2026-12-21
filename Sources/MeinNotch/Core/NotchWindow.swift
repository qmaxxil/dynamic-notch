import AppKit
import SwiftUI

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init(content: NSView) {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        contentView = content
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        appearance = NSAppearance(named: .darkAqua)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        // Über der Menüleiste, auf allen Spaces und über Vollbild-Apps.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        // Geschlossen gehen alle Klicks an die Menüleiste durch.
        ignoresMouseEvents = true
    }

    /// Sonst schiebt AppKit das Fenster unter die Menüleiste.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Wie schnell die Notch auf die Maus reagiert. Hier nachjustieren.
enum HoverTuning {
    /// Punkte rund um die Notch, ab denen sie aufgeht.
    static let openMargin: CGFloat = 10
    /// So weit darf die Maus neben die offene Notch, ohne dass das Schließen überhaupt beginnt.
    static let keepOpenMargin: CGFloat = 50
    /// So lange bleibt sie danach noch offen. Kommt die Maus zurück, beginnt die Zeit von vorn.
    static let closeDelay: TimeInterval = 1.5
}

/// Entscheidet, wann die offene Notch zugeht.
struct CloseCountdown {
    private var outsideSince: Date?

    mutating func shouldClose(isInside: Bool, now: Date = Date()) -> Bool {
        guard !isInside else {
            outsideSince = nil
            return false
        }
        let start = outsideSince ?? now
        outsideSince = start
        return now.timeIntervalSince(start) >= HoverTuning.closeDelay
    }
}

/// Setzt das Fenster an die Notch und öffnet/schließt es über die Mausposition.
@MainActor
final class NotchController {
    private let model: NotchModel
    private let panel: NotchPanel
    private var monitors: [Any] = []
    private var closeTimer: Timer?
    private var countdown = CloseCountdown()
    /// Stand der Zieh-Zwischenablage beim letzten Mausklick. Ändert er sich, wird etwas Neues gezogen.
    private var dragCount = NSPasteboard(name: .drag).changeCount
    private var releasedTicks = 0

    init(model: NotchModel) {
        self.model = model
        panel = NotchPanel(content: NSHostingView(rootView: NotchView(model: model)))
        place()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.place() } }

        // Mausbewegungen brauchen (anders als Tastatur) keine Berechtigung.
        // leftMouseDragged öffnet die Notch auch, wenn man eine Datei zieht.
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) { monitors.append(local) }
    }

    private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
        else { return }
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.notchSize = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        } else {
            model.notchSize = CGSize(width: 185, height: 24)
        }
        let size = NotchModel.openSize
        panel.setFrame(
            NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                   width: size.width, height: size.height),
            display: true
        )
    }

    private func isMouseInside(_ size: CGSize, margin: CGFloat) -> Bool {
        let area = NSRect(
            x: panel.frame.midX - size.width / 2 - margin,
            y: panel.frame.maxY - size.height - margin,
            width: size.width + 2 * margin,
            height: size.height + 2 * margin
        )
        return area.contains(NSEvent.mouseLocation)
    }

    private func handle(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            dragCount = NSPasteboard(name: .drag).changeCount
            // Ein Klick woanders hin heißt: fertig mit der Notch.
            if model.isOpen, !model.isPinned, !isMouseInside(NotchModel.openSize, margin: HoverTuning.keepOpenMargin) { close() }
            return
        }
        if event.type == .leftMouseDragged, isDraggingFile {
            // Großzügigerer Bereich, damit man mit einer Datei leicht trifft.
            if isMouseInside(model.closedSize, margin: 30) {
                model.isDropping = true
                if !model.isOpen { open() }
            }
            return
        }
        mouseMoved()
    }

    /// Liest nur die Typen, nicht den Inhalt.
    private var isDraggingFile: Bool {
        guard let files = model.files, !files.isDraggingOut else { return false }
        let board = NSPasteboard(name: .drag)
        guard board.changeCount != dragCount else { return false }
        return board.availableType(from: [.fileURL, .png, .tiff, .pdf]) != nil
    }

    private func mouseMoved() {
        if !model.isOpen, isMouseInside(model.closedSize, margin: HoverTuning.openMargin) { open() }
    }

    private func checkClose() {
        if NSEvent.pressedMouseButtons == 0 {
            // Zwei Takte warten, damit das Loslassen vorher bei der Ziehfläche ankommt.
            releasedTicks += 1
            if releasedTicks >= 2 {
                model.files?.isDraggingOut = false
                if model.isDropping { model.isDropping = false }
            }
        } else {
            releasedTicks = 0
        }
        let staysOpen = model.isPinned || model.files?.isDraggingOut == true
            || isMouseInside(NotchModel.openSize, margin: HoverTuning.keepOpenMargin)
        if countdown.shouldClose(isInside: staysOpen) { close() }
    }

    /// Nur für die Sichtprüfung über `--zeige`.
    func pinOpen(_ id: String) {
        model.isPinned = true
        if model.modules.contains(where: { $0.id == id }) { model.selectedID = id }
        open()
    }

    private func open() {
        releasedTicks = 0
        countdown = CloseCountdown()
        panel.ignoresMouseEvents = false
        withAnimation(.spring(duration: 0.24, bounce: 0.12)) { model.isOpen = true }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkClose()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        closeTimer = timer
    }

    private func close() {
        closeTimer?.invalidate()
        closeTimer = nil
        panel.ignoresMouseEvents = true
        model.isDropping = false
        withAnimation(.smooth(duration: 0.28)) { model.isOpen = false }
    }
}
