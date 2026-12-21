import AppKit
import EventKit
import SwiftUI

struct Meeting: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    var isAllDay = false
    var color = Color.blue
    var joinURL: URL?

    /// Findet den ersten Link zu Zoom, Meet, Teams oder Webex.
    static func joinURL(in texts: [String?]) -> URL? {
        let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com"]
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, url.scheme == "https", let host = url.host()?.lowercased() else { continue }
                if hosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) { return url }
            }
        }
        return nil
    }

    func overlaps(_ day: Date, calendar: Calendar = .current) -> Bool {
        let start = calendar.startOfDay(for: day), end = calendar.date(byAdding: .day, value: 1, to: start)!
        return self.start < end && self.end > start || (self.start == self.end && calendar.isDate(self.start, inSameDayAs: day))
    }
}

enum CalendarScope: String, CaseIterable {
    case day = "Tag", week = "Woche", month = "Monat"
    var component: Calendar.Component { self == .day ? .day : self == .week ? .weekOfYear : .month }
}

enum CalendarMath {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2
        return calendar
    }

    /// Sichtbarer Zeitraum: ein Tag, Montag bis Sonntag oder ganze Wochen rund um den Monat.
    static func range(_ scope: CalendarScope, around date: Date) -> DateInterval {
        let calendar = calendar
        switch scope {
        case .day:
            return calendar.dateInterval(of: .day, for: date)!
        case .week:
            return calendar.dateInterval(of: .weekOfYear, for: date)!
        case .month:
            let month = calendar.dateInterval(of: .month, for: date)!
            let first = calendar.dateInterval(of: .weekOfYear, for: month.start)!.start
            let last = calendar.dateInterval(of: .weekOfYear, for: month.end.addingTimeInterval(-1))!.end
            return DateInterval(start: first, end: last)
        }
    }

    static func days(in interval: DateInterval) -> [Date] {
        var days: [Date] = [], day = interval.start
        while day < interval.end {
            days.append(day)
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return days
    }
}

@MainActor
final class CalendarModule: ObservableObject, NotchModule {
    let id = "kalender"
    let title = "Kalender"
    let icon = "calendar"
    var onLiveChange: (() -> Void)?

    /// Nächste 7 Tage, für die Anzeige neben der Kamera.
    @Published private(set) var meetings: [Meeting] = []
    /// Termine im gerade angezeigten Zeitraum.
    @Published private(set) var shown: [Meeting] = []
    @Published private(set) var status = EKEventStore.authorizationStatus(for: .event)
    @Published var scope: CalendarScope = CalendarScope(rawValue: UserDefaults.standard.string(forKey: "kalenderAnsicht") ?? "") ?? .week {
        didSet {
            UserDefaults.standard.set(scope.rawValue, forKey: "kalenderAnsicht")
            loadShown()
        }
    }
    @Published var focus = Date() { didSet { loadShown() } }

    private let store = EKEventStore()
    private var timer: Timer?
    private var liveID: String?
    private var sample: [Meeting]?

    init() {
        if status == .fullAccess { start() }
    }

    var view: AnyView { AnyView(CalendarModuleView(module: self)) }

    /// Von 5 Minuten vor bis 2 Minuten nach Beginn.
    private var upcoming: Meeting? {
        meetings.first { !$0.isAllDay && $0.start.timeIntervalSinceNow < 300 && $0.start.timeIntervalSinceNow > -120 }
    }

    var live: LiveActivity? {
        guard let meeting = upcoming else { return nil }
        return LiveActivity(
            priority: 100,
            left: AnyView(Image(systemName: meeting.joinURL == nil ? "calendar" : "video.fill").foregroundStyle(.green)),
            right: AnyView(
                Text(timerInterval: Date()...max(meeting.start, Date()), countsDown: true).monospacedDigit().foregroundStyle(.green)
            )
        )
    }

    /// Prüft bei jedem Öffnen neu, falls die Freigabe in den Systemeinstellungen geändert wurde.
    func checkStatus() {
        guard sample == nil else { return }
        let next = EKEventStore.authorizationStatus(for: .event)
        if next != status { status = next }
        if status == .fullAccess { start() } else { stop() }
    }

    func requestAccess() {
        if status == .denied || status == .restricted || status == .writeOnly {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            return
        }
        // Die Abfrage von macOS erscheint nur zuverlässig, wenn die App vorne ist.
        NSApp.activate(ignoringOtherApps: true)
        Task {
            _ = try? await store.requestFullAccessToEvents()
            checkStatus()
        }
    }

    private func start() {
        guard timer == nil else { return }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.updateLive() } }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        reload()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        meetings = []
        shown = []
        updateLive()
    }

    private func updateLive() {
        if meetings.contains(where: { $0.end < Date() }) { reload() }
        guard upcoming?.id != liveID else { return }
        liveID = upcoming?.id
        onLiveChange?()
    }

    func reload() {
        guard status == .fullAccess else { return }
        meetings = events(in: DateInterval(start: Date(), duration: 7 * 86400)).filter { $0.end > Date() }
        loadShown()
        updateLive()
    }

    private func loadShown() {
        let range = CalendarMath.range(scope, around: focus)
        if let sample {
            shown = sample.filter { $0.end > range.start && $0.start < range.end }
        } else if status == .fullAccess {
            shown = events(in: range)
        }
    }

    private func events(in range: DateInterval) -> [Meeting] {
        store.events(matching: store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil))
            .filter { $0.status != .canceled }
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
            .map { event in
                Meeting(
                    id: "\(event.eventIdentifier ?? UUID().uuidString)\(event.startDate.timeIntervalSince1970)", title: event.title ?? "Ohne Titel",
                    start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                    color: Color(nsColor: event.calendar.color),
                    joinURL: Meeting.joinURL(in: [event.url?.absoluteString, event.location, event.notes])
                )
            }
    }

    func move(_ steps: Int) {
        focus = CalendarMath.calendar.date(byAdding: scope.component, value: steps, to: focus) ?? focus
    }

    func show(day: Date) {
        focus = day
        scope = .day
    }

    /// Nur für Snapshots und Tests.
    func preview(_ events: [Meeting], focus: Date) {
        sample = events
        status = .fullAccess
        meetings = events.filter { $0.end > Date() }
        self.focus = focus
        loadShown()
    }
}

private struct CalendarModuleView: View {
    @ObservedObject var module: CalendarModule
    private let german = Locale(identifier: "de_DE")

    var body: some View {
        Group {
            if module.status != .fullAccess { connect } else { calendar }
        }
        .task { module.checkStatus() }
    }

    private var connect: some View {
        VStack(spacing: 12) {
            Text(module.status == .notDetermined ? "Zeigt deinen Kalender mit Tag, Woche und Monat"
                 : "Kalender ist nicht freigegeben. Erlaube „Notch-Erweiterung für MacBook“ unter Kalender.")
                .font(.system(size: 13, weight: .medium)).multilineTextAlignment(.center)
            Button(module.status == .notDetermined ? "Kalender verbinden" : "Systemeinstellungen öffnen") { module.requestAccess() }
                .buttonStyle(PillButtonStyle())
        }
    }

    private var calendar: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            switch module.scope {
            case .day: day
            case .week: week
            case .month: month
            }
        }
    }

    // MARK: Kopfzeile

    private var header: some View {
        HStack(spacing: 8) {
            Text(periodTitle).font(.system(size: 13, weight: .semibold))
            Spacer()
            HStack(spacing: 2) {
                quiet("chevron.left") { module.move(-1) }
                Button("Heute") { module.focus = Date() }.buttonStyle(.plain)
                quiet("chevron.right") { module.move(1) }
            }
            // Bewusst klein und leise: soll nicht ins Auge fallen.
            HStack(spacing: 7) {
                ForEach(CalendarScope.allCases, id: \.self) { scope in
                    Button(scope.rawValue) { module.scope = scope }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(module.scope == scope ? 0.85 : 0.35))
                }
            }
            .padding(.leading, 6)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.white.opacity(0.45))
    }

    private func quiet(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 9, weight: .semibold)).frame(width: 16, height: 16).contentShape(.rect) }
            .buttonStyle(.plain)
    }

    private var periodTitle: String {
        let range = CalendarMath.range(module.scope, around: module.focus), calendar = CalendarMath.calendar
        switch module.scope {
        case .day:
            let name = calendar.isDateInToday(module.focus) ? "Heute, " : calendar.isDateInTomorrow(module.focus) ? "Morgen, " : ""
            return name + module.focus.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(german))
        case .week:
            let last = range.end.addingTimeInterval(-1)
            return "KW \(calendar.component(.weekOfYear, from: range.start)) · " + range.start.formatted(.dateTime.day().month().locale(german))
                + " – " + last.formatted(.dateTime.day().month().locale(german))
        case .month:
            return module.focus.formatted(.dateTime.month(.wide).year().locale(german))
        }
    }

    // MARK: Tag

    private var day: some View {
        let events = module.shown.filter { $0.overlaps(module.focus, calendar: CalendarMath.calendar) }
        return Group {
            if events.isEmpty {
                Text("Keine Termine").font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 5) { ForEach(events) { row($0) } }
                }
            }
        }
    }

    private func row(_ meeting: Meeting) -> some View {
        HStack(spacing: 10) {
            Capsule().fill(meeting.color).frame(width: 4, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(meeting.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Text(meeting.isAllDay ? "Ganztägig" : "\(time(meeting.start)) – \(time(meeting.end))")
                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
            if let url = meeting.joinURL, meeting.end > Date() {
                Button("Beitreten") { NSWorkspace.shared.open(url) }.buttonStyle(PillButtonStyle())
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 11, style: .continuous))
        .opacity(meeting.end < Date() ? 0.45 : 1)
    }

    // MARK: Woche

    private var week: some View {
        let days = CalendarMath.days(in: CalendarMath.range(.week, around: module.focus))
        return HStack(alignment: .top, spacing: 5) {
            ForEach(days, id: \.self) { day in
                let events = module.shown.filter { $0.overlaps(day, calendar: CalendarMath.calendar) }
                let isToday = CalendarMath.calendar.isDateInToday(day)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 3) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated).locale(german)))
                        Text(day.formatted(.dateTime.day())).fontWeight(.bold)
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(isToday ? .orange : .white.opacity(0.7))
                    ForEach(events.prefix(4)) { chip($0) }
                    if events.count > 4 {
                        Text("+\(events.count - 4) weitere").font(.system(size: 9)).foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer(minLength: 0)
                }
                .padding(5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(.white.opacity(isToday ? 0.14 : 0.06), in: .rect(cornerRadius: 10, style: .continuous))
                .contentShape(.rect)
                .onTapGesture { module.show(day: day) }
            }
        }
    }

    private func chip(_ meeting: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !meeting.isAllDay { Text(time(meeting.start)).font(.system(size: 8.5)).foregroundStyle(.white.opacity(0.6)) }
            Text(meeting.title).font(.system(size: 9.5, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(meeting.color.opacity(0.28), in: .rect(cornerRadius: 5, style: .continuous))
        .overlay(alignment: .leading) { Rectangle().fill(meeting.color).frame(width: 2) }
        .clipShape(.rect(cornerRadius: 5, style: .continuous))
        .opacity(meeting.end < Date() ? 0.5 : 1)
    }

    // MARK: Monat

    private var month: some View {
        let range = CalendarMath.range(.month, around: module.focus), days = CalendarMath.days(in: range)
        let calendar = CalendarMath.calendar, rows = days.count / 7
        return VStack(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(Array(days.prefix(7)), id: \.self) { day in
                    Text(day.formatted(.dateTime.weekday(.narrow).locale(german)))
                        .font(.system(size: 8.5, weight: .medium)).foregroundStyle(.white.opacity(0.4)).frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(days[(row * 7)..<(row * 7 + 7)], id: \.self) { day in
                        let events = module.shown.filter { $0.overlaps(day, calendar: calendar) }
                        let isToday = calendar.isDateInToday(day)
                        let inMonth = calendar.isDate(day, equalTo: module.focus, toGranularity: .month)
                        HStack(spacing: 3) {
                            Text(day.formatted(.dateTime.day()))
                                .font(.system(size: 9.5, weight: isToday ? .bold : .medium))
                                .foregroundStyle(isToday ? .orange : .white.opacity(inMonth ? 0.85 : 0.3))
                            HStack(spacing: 1.5) {
                                ForEach(events.prefix(3)) { Circle().fill($0.color).frame(width: 4, height: 4) }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.white.opacity(isToday ? 0.14 : 0.05), in: .rect(cornerRadius: 6, style: .continuous))
                        .contentShape(.rect)
                        .onTapGesture { module.show(day: day) }
                    }
                }
            }
        }
    }

    private func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(german))
    }
}
