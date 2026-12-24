import AppKit
@preconcurrency import EventKit
import Combine
import ImageIO

@MainActor
final class NotchCalendar: NSObject, ObservableObject {
    struct Entry: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let starts: Date
        let ends: Date
        let allDay: Bool
    }

    @Published private(set) var today: Date
    @Published private(set) var selected: Date
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var access = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var message: String?
    @Published private(set) var loading = false
    @Published private(set) var requesting = false
    private let loader = CalendarEventLoader()
    private var updateTask: Task<Void, Never>?

    init(now: Date = .now) {
        let day = Calendar.current.startOfDay(for: now)
        today = day
        selected = day
        super.init()
        let changes: [Notification.Name] = [.EKEventStoreChanged, .NSCalendarDayChanged,
                                            .NSSystemTimeZoneDidChange, .NSSystemClockDidChange]
        for name in changes {
            NotificationCenter.default.addObserver(self, selector: #selector(calendarChanged), name: name, object: nil)
        }
    }

    var canRead: Bool { access == .fullAccess }
    private var monthInterval: DateInterval? { Calendar.current.dateInterval(of: .month, for: selected) }
    var month: Date { monthInterval?.start ?? selected }

    var headings: [String] {
        let calendar = Calendar.current
        let names = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { names[($0 + calendar.firstWeekday - 1) % 7] }
    }

    var days: [Date?] {
        let calendar = Calendar.current
        let month = self.month
        guard let interval = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let first = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: first) + interval.map {
            calendar.date(byAdding: .day, value: $0 - 1, to: month)
        }
    }

    var selectedEntries: [Entry] { events(on: selected) }

    func request() {
        guard !requesting else { return }
        updateAuthorization()
        guard access == .notDetermined || access == .writeOnly else {
            update()
            return
        }
        requesting = true
        message = nil
        NSApp.activate()
        Task { [weak self] in
            guard let self else { return }
            defer {
                requesting = false
                update()
            }
            do {
                try await requestCalendarAccess()
            } catch {
                message = "macOS couldn’t connect to Calendar. Try again or check Calendar access in System Settings."
            }
        }
    }

    private func requestCalendarAccess() async throws {
        let store = EKEventStore()
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            updateAuthorization()
            guard access == .notDetermined || access == .writeOnly else { return }
            try await Task.sleep(for: .milliseconds(350))
            let retryStore = EKEventStore()
            _ = try await retryStore.requestFullAccessToEvents()
        }
    }

    func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else { return }
        NSWorkspace.shared.open(url)
    }

    private func updateAuthorization() {
        let authorization = EKEventStore.authorizationStatus(for: .event)
        if access != authorization {
            access = authorization
            message = nil
        }
    }

    func syncDay(at now: Date = .now, resetSelection: Bool = false) {
        let day = Calendar.current.startOfDay(for: now)
        guard day != today || resetSelection else { return }
        if today != day { today = day }
        select(day)
    }

    func select(_ day: Date) {
        guard selected != day else { return }
        if !Calendar.current.isDate(day, equalTo: selected, toGranularity: .month) {
            updateTask?.cancel()
            if !entries.isEmpty { entries = [] }
            if loading { loading = false }
        }
        selected = day
    }

    func update() {
        syncDay()
        updateAuthorization()
        updateTask?.cancel()
        guard canRead, let range = monthInterval else {
            if !entries.isEmpty { entries = [] }
            if loading { loading = false }
            return
        }
        if !loading { loading = true }
        updateTask = Task { [weak self, loader] in
            let result = await loader.events(in: range)
            guard let self, !Task.isCancelled else { return }
            if entries != result { entries = result }
            loading = false
        }
    }

    func changeMonth(_ offset: Int) {
        let calendar = Calendar.current
        guard let next = calendar.date(byAdding: .month, value: offset, to: month) else { return }
        select(calendar.isDate(today, equalTo: next, toGranularity: .month) ? today : next)
        update()
    }

    func events(on day: Date) -> [Entry] {
        guard let range = Calendar.current.dateInterval(of: .day, for: day) else { return [] }
        return Self.events(from: entries, during: range)
    }

    private static func events(from entries: [Entry], during range: DateInterval) -> [Entry] {
        entries.filter { $0.starts < range.end && ($0.ends > range.start || $0.starts >= range.start) }
    }

    @objc nonisolated private func calendarChanged() {
        Task { @MainActor [weak self] in self?.update() }
    }
}

private actor CalendarEventLoader {
    private lazy var store = EKEventStore()

    func events(in range: DateInterval) -> [NotchCalendar.Entry] {
        guard !Task.isCancelled else { return [] }
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        return store.events(matching: predicate).map {
            NotchCalendar.Entry(id: ($0.eventIdentifier ?? $0.calendarItemIdentifier) + String($0.startDate.timeIntervalSinceReferenceDate),
                                title: $0.title ?? "Untitled event", starts: $0.startDate, ends: $0.endDate, allDay: $0.isAllDay)
        }.sorted(by: { $0.starts < $1.starts })
    }
}

@MainActor
private enum NotchStorage {
    static let directory = URL.applicationSupportDirectory.appending(path: "Mac Notch", directoryHint: .isDirectory)

    static func folder(_ name: String) throws -> URL {
        let url = directory.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }
}

@MainActor
final class LocalTodos: ObservableObject {
    struct Item: Identifiable, Codable, Equatable, Sendable {
        enum Change: String, Codable { case new, title, due, done, deleted }

        var id: UUID
        var title: String
        var due: Date?
        var done = false
        var reminderID: String?
        var changes: Set<Change>?

        static func snapshot(_ reminder: EKReminder, id: UUID = UUID()) -> Item {
            let due = reminder.dueDateComponents.flatMap { Calendar(identifier: .gregorian).date(from: $0) }
            return Item(id: id, title: reminder.title ?? "", due: due,
                        done: reminder.isCompleted, reminderID: reminder.calendarItemIdentifier)
        }

        var isToday: Bool {
            guard let due else { return true }
            let today = Calendar.current
            return today.startOfDay(for: due) <= today.startOfDay(for: .now)
        }

        var deleted: Bool { changes?.contains(.deleted) == true }

        mutating func mark(_ change: Change) {
            guard reminderID != nil else { return }
            changes = (changes ?? []).union([change])
        }

        // Local edits win only for fields changed here since the last successful sync.
        func merged(with remote: Item?) -> Item? {
            guard !deleted else { return nil }
            guard let remote else { return reminderID == nil || changes != nil ? self : nil }
            let fields = changes ?? []
            return Item(id: id, title: fields.contains(.title) ? title : remote.title,
                        due: fields.contains(.due) ? due : remote.due,
                        done: fields.contains(.done) ? done : remote.done, reminderID: remote.reminderID)
        }

        func dueComponents(preserving previous: DateComponents?) -> DateComponents? {
            guard let due else { return nil }
            let calendar = Calendar(identifier: .gregorian)
            var components = calendar.dateComponents([.calendar, .year, .month, .day], from: due)
            components.timeZone = previous?.timeZone
            components.hour = previous?.hour
            components.minute = previous?.minute
            components.second = previous?.second
            return components
        }
    }

    private struct SyncedList: Codable {
        let listID: String
        let items: [Item]
    }

    @Published private var records: [Item] = []
    @Published private(set) var error: String?
    @Published private(set) var reminderError: String?
    @Published private(set) var requesting = false
    @Published private(set) var needsAccess = false
    @Published private(set) var listID: String?
    @Published private(set) var missingList = false
    private lazy var reminders = EKEventStore()
    private var observer: AnyCancellable?
    private var syncTask: Task<Void, Never>?
    @Published private(set) var loaded = false
    private let url = NotchStorage.directory.appending(path: "Todos/items.json")

    var items: [Item] { records.filter { !$0.deleted } }
    var preview: [Item] { Array(records.lazy.filter { !$0.deleted && $0.isToday && !$0.done }.prefix(3)) }

    func load() {
        if loaded {
            refreshReminders()
            return
        }
        do {
            let data = try Data(contentsOf: url)
            if let list = try? JSONDecoder().decode(SyncedList.self, from: data) {
                records = list.items
                listID = list.listID
            } else {
                records = try JSONDecoder().decode([Item].self, from: data)
            }
        } catch CocoaError.fileReadNoSuchFile {
            records = []
        } catch {
            self.error = "Couldn’t read your tasks."
            return
        }
        loaded = true
        error = nil
        refreshReminders()
    }

    func save(id: UUID?, title: String, due: Date?) -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        var updated = records
        if let id {
            guard let index = records.firstIndex(where: { $0.id == id && !$0.deleted }) else { return false }
            if updated[index].title != title { updated[index].mark(.title) }
            if updated[index].due != due { updated[index].mark(.due) }
            updated[index].title = title
            updated[index].due = due
        } else {
            updated.insert(Item(id: UUID(), title: title, due: due), at: 0)
        }
        return persist(updated)
    }

    func toggle(_ id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id && !$0.deleted }) else { return }
        var updated = records
        updated[index].done.toggle()
        updated[index].mark(.done)
        _ = persist(updated)
    }

    func remove(_ id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        var updated = records
        if updated[index].reminderID == nil { updated.remove(at: index) }
        else { updated[index].changes = [.deleted] }
        _ = persist(updated)
    }

    private func persist(_ updated: [Item], sync: Bool = true) -> Bool {
        guard loaded else { return false }
        do {
            _ = try NotchStorage.folder("Todos")
            let encoder = JSONEncoder()
            let data = try listID.map { try encoder.encode(SyncedList(listID: $0, items: updated)) }
                ?? encoder.encode(updated)
            try data.write(to: url, options: .atomic)
            records = updated
            error = nil
            if sync { refreshReminders() }
            return true
        } catch {
            self.error = "Couldn’t save your tasks."
            return false
        }
    }

    func connectReminders(newList: Bool = false) {
        guard loaded, !requesting else { return }
        let access = EKEventStore.authorizationStatus(for: .reminder)
        if access == .denied || access == .restricted {
            needsAccess = true
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        requesting = true
        reminderError = nil
        Task {
            defer { requesting = false }
            do {
                if access != .fullAccess {
                    NSApp.activate()
                    guard try await reminders.requestFullAccessToReminders() else {
                        needsAccess = true
                        return
                    }
                }
                needsAccess = EKEventStore.authorizationStatus(for: .reminder) != .fullAccess
                guard !needsAccess else { return }
                if listID == nil || (missingList && newList) {
                    guard let source = reminders.defaultCalendarForNewReminders()?.source else {
                        reminderError = "Set up a default list in Reminders, then try again."
                        return
                    }
                    let list = EKCalendar(for: .reminder, eventStore: reminders)
                    list.title = "Sela"
                    list.source = source
                    try reminders.saveCalendar(list, commit: true)
                    let previousID = listID
                    listID = list.calendarIdentifier
                    let local = items.map { Item(id: $0.id, title: $0.title, due: $0.due, done: $0.done) }
                    guard persist(local, sync: false) else {
                        listID = previousID
                        return
                    }
                    missingList = false
                }
                refreshReminders()
            } catch {
                reminderError = "Couldn’t connect to Reminders. Your tasks are saved locally."
            }
        }
    }

    private func refreshReminders() {
        guard let listID else { return }
        if observer == nil {
            observer = NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: reminders)
                .receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshReminders() }
        }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let self else { return }
            let blocked = EKEventStore.authorizationStatus(for: .reminder) != .fullAccess
            if needsAccess != blocked { needsAccess = blocked }
            guard !needsAccess else { return }
            guard let list = reminders.calendar(withIdentifier: listID) else {
                missingList = true
                reminderError = "The previous list is unavailable. Your tasks are saved locally."
                return
            }
            if missingList { missingList = false }
            guard list.allowedEntityTypes.contains(.reminder), list.allowsContentModifications else {
                reminderError = "The Sela list is read-only. Your tasks are saved locally."
                return
            }
            let predicate = reminders.predicateForReminders(in: [list])
            let result: [Item]? = await withCheckedContinuation { continuation in
                reminders.fetchReminders(matching: predicate) { @Sendable values in
                    continuation.resume(returning: values?.map { Item.snapshot($0) })
                }
            }
            guard !Task.isCancelled else { return }
            guard let result, EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
                  let currentList = reminders.calendar(withIdentifier: listID), currentList.allowsContentModifications else {
                reminderError = "Couldn’t read Reminders. Your tasks are saved locally."
                return
            }
            do {
                try reconcile(result, in: currentList)
                if reminderError != nil { reminderError = nil }
            } catch {
                reminders.reset()
                reminderError = "Couldn’t sync Reminders. Your changes are saved locally."
            }
        }
    }

    private func reconcile(_ fetched: [Item], in list: EKCalendar) throws {
        enum SyncError: Error { case staleReminder }
        var remaining: [String: Item] = [:]
        for task in fetched {
            if let id = task.reminderID { remaining[id] = task }
        }
        var pending = records
        var merged: [Item] = []
        var saved: [Int: EKReminder] = [:]
        var wrote = false
        for (index, item) in records.enumerated() {
            var remote = item.reminderID.flatMap { remaining.removeValue(forKey: $0) }
            remote?.id = item.id
            let change = item.merged(with: remote)
            if change == remote {
                if let remote { merged.append(remote) }
                continue
            }
            let reminder: EKReminder
            if let id = remote?.reminderID {
                guard let existing = reminders.calendarItem(withIdentifier: id) as? EKReminder,
                      existing.calendar?.calendarIdentifier == list.calendarIdentifier else {
                    throw SyncError.staleReminder
                }
                reminder = existing
            } else {
                reminder = EKReminder(eventStore: reminders)
                reminder.calendar = list
            }
            wrote = true
            guard let task = change else {
                try reminders.remove(reminder, commit: false)
                continue
            }
            if remote?.title != task.title { reminder.title = task.title }
            if remote?.due != task.due {
                reminder.dueDateComponents = task.dueComponents(preserving: reminder.dueDateComponents)
            }
            if remote?.done != task.done, reminder.isCompleted != task.done {
                reminder.isCompleted = task.done
            }
            try reminders.save(reminder, commit: false)
            if remote == nil {
                pending[index].reminderID = reminder.calendarItemIdentifier
                pending[index].changes = [.new]
            }
            saved[merged.count] = reminder
            merged.append(task)
        }
        // Journal the assigned IDs before commit so retrying an interrupted import doesn't add duplicates.
        if pending != records, !persist(pending, sync: false) {
            reminders.reset()
            return
        }
        if wrote { try reminders.commit() }
        for (index, reminder) in saved { merged[index] = Item.snapshot(reminder, id: merged[index].id) }
        let imported = fetched.reversed().compactMap { task in
            task.reminderID.flatMap { remaining.removeValue(forKey: $0) }
        }
        let updated = imported + merged
        if updated != records { _ = persist(updated, sync: false) }
    }
}

@MainActor
final class LocalNotes: ObservableObject {
    struct Note: Identifiable, Codable {
        let id: UUID
        var text: String

        var title: String {
            let title = text.drop(while: \.isWhitespace).prefix { !$0.isNewline }.prefix(80)
            return title.isEmpty ? "Untitled note" : String(title)
        }
    }

    @Published private(set) var notes: [Note] = []
    @Published private(set) var error: String?
    private var loaded = false
    private var dirty = false
    private var saveTask: Task<Void, Never>?

    func load() {
        guard !loaded else { return }
        let url = NotchStorage.directory.appending(path: "Notes/notes.json")
        do {
            notes = try JSONDecoder().decode([Note].self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            notes = []
        } catch {
            self.error = "Couldn’t read your saved notes."
            return
        }
        loaded = true
        error = nil
    }

    func create() -> UUID? {
        guard loaded else { return nil }
        let note = Note(id: UUID(), text: "")
        notes.insert(note, at: 0)
        dirty = true
        save()
        return note.id
    }

    func update(_ id: UUID, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].text != text else { return }
        var updated = notes
        updated.remove(at: index)
        updated.insert(Note(id: id, text: text), at: 0)
        notes = updated
        dirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            self?.save()
        }
    }

    func remove(_ id: UUID) {
        notes.removeAll { $0.id == id }
        dirty = true
        save()
    }

    func save() {
        saveTask?.cancel()
        saveTask = nil
        guard loaded, dirty else { return }
        do {
            let url = try NotchStorage.folder("Notes").appending(path: "notes.json")
            try JSONEncoder().encode(notes).write(to: url, options: .atomic)
            dirty = false
            error = nil
        } catch {
            self.error = "Couldn’t save your notes."
        }
    }
}

@MainActor
final class PomodoroTimer: ObservableObject {
    enum Mode: String, CaseIterable, Codable {
        case focus = "Focus"
        case rest = "Break"

        var defaultMinutes: Int { self == .focus ? 25 : 5 }
    }

    struct Session: Codable {
        let mode: Mode
        let endsAt: Date
        var pausedSeconds: Int?
    }

    @Published private(set) var session: Session?
    @Published private(set) var finished: Mode?
    var changed: (() -> Void)?
    private var completion: Task<Void, Never>?
    private static let key = "pomodoroSession"

    var reading: ClockReading? {
        session.map { ClockReading(endsAt: $0.endsAt, pausedSeconds: $0.pausedSeconds) }
    }

    init() {
        if let saved = UserDefaults.standard.data(forKey: Self.key) {
            session = try? JSONDecoder().decode(Session.self, from: saved)
        }
        reconcile()
    }

    func start(_ mode: Mode, minutes: Int) {
        guard (1...480).contains(minutes) else { return }
        finished = nil
        update(Session(mode: mode, endsAt: .now.addingTimeInterval(Double(minutes * 60))))
    }

    func togglePause() {
        guard var session else { return }
        if let seconds = session.pausedSeconds {
            update(Session(mode: session.mode, endsAt: .now.addingTimeInterval(Double(seconds))))
        } else {
            let seconds = Int(ceil(session.endsAt.timeIntervalSinceNow))
            guard seconds > 0 else { reconcile(); return }
            session.pausedSeconds = seconds
            update(session)
        }
    }

    func stop() { update(nil) }

    func reconcile() {
        completion?.cancel()
        completion = nil
        guard let session, session.pausedSeconds == nil else { return }
        let remaining = session.endsAt.timeIntervalSinceNow
        guard remaining > 0 else {
            finished = session.mode
            update(nil)
            return
        }
        completion = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            self?.reconcile()
        }
    }

    private func update(_ session: Session?) {
        self.session = session
        UserDefaults.standard.set(session.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key)
        reconcile()
        changed?()
    }
}

@MainActor
final class ClipboardHistory: ObservableObject {
    struct Item: Codable, Identifiable {
        enum Kind: String, Codable { case text, link, image }
        let id: UUID
        let created: Date
        let kind: Kind
        let text: String?
        var pinned: Bool? = nil

        func matches(_ query: String) -> Bool {
            query.isEmpty || (text ?? "Screenshot").localizedStandardContains(query)
        }
    }

    @Published private(set) var items: [Item] = []
    @Published var query = ""
    @Published var confirmClear = false
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "clipboardEnabled")
    @Published private(set) var error: String?
    private var timer: Timer?
    private var expiration: Task<Void, Never>?
    private var thumbnails: [UUID: NSImage] = [:]
    private var change = NSPasteboard.general.changeCount
    static let sampleInterval: TimeInterval = 0.125
    static let maxPins = 20
    private let index = NotchStorage.directory.appending(path: "Clipboard/index.json")
    private var folder: URL { index.deletingLastPathComponent() }

    init() {
        if let data = try? Data(contentsOf: index), let records = try? JSONDecoder().decode([Item].self, from: data) {
            items = records
            purge()
        }
        scheduleExpiration()
        if enabled { startMonitoring() }
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        UserDefaults.standard.set(enabled, forKey: "clipboardEnabled")
        if enabled { startMonitoring() } else { timer?.invalidate(); timer = nil }
    }

    func copy(_ item: Item) {
        let pasteboard = NSPasteboard.general
        if item.kind == .image, let data = try? Data(contentsOf: imageURL(item.id)) {
            pasteboard.clearContents()
            pasteboard.setData(data, forType: .png)
        } else if let text = item.text {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            if item.kind == .link { pasteboard.setString(text, forType: .URL) }
        }
        change = pasteboard.changeCount
    }

    func thumbnail(_ item: Item) -> NSImage? {
        if let image = thumbnails[item.id] { return image }
        guard item.kind == .image,
              let source = CGImageSourceCreateWithURL(imageURL(item.id) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 320
              ] as CFDictionary) else { return nil }
        let thumbnail = NSImage(cgImage: image, size: .zero)
        thumbnails[item.id] = thumbnail
        return thumbnail
    }

    var orderedItems: [Item] {
        items.filter { $0.pinned == true } + items.filter { $0.pinned != true }
    }

    func togglePin(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if items[index].pinned != true && items.filter({ $0.pinned == true }).count >= Self.maxPins {
            error = "You can pin up to \(Self.maxPins) items."
            return
        }
        items[index].pinned = items[index].pinned == true ? nil : true
        purge()
        persist()
        scheduleExpiration()
    }

    func remove(_ id: UUID) {
        let removed = items.filter { $0.id == id }
        items.removeAll { $0.id == id }
        persist()
        removeImages(removed)
        scheduleExpiration()
    }

    func clear() {
        let removed = items
        items = []
        persist()
        removeImages(removed)
        scheduleExpiration()
    }

    private func startMonitoring() {
        guard timer == nil else { return }
        change = NSPasteboard.general.changeCount
        let clock = Timer(timeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.capture() }
        }
        clock.tolerance = 0.02
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }

    private func capture() {
        let board = NSPasteboard.general
        let revision = board.changeCount
        guard revision != change else { return }
        let excluded = Set(["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"])
        let types = board.types ?? []
        guard types.allSatisfy({ !excluded.contains($0.rawValue) }), !types.contains(.fileURL) else {
            change = revision
            return
        }

        let id = UUID()
        if let image = board.data(forType: .png), image.count <= 16_000_000 {
            guard board.changeCount == revision else { return }
            change = revision
            appendImage(image, id: id)
        } else if let tiff = board.data(forType: .tiff), tiff.count <= 24_000_000,
                  let representation = NSBitmapImageRep(data: tiff),
                  let png = representation.representation(using: .png, properties: [:]), png.count <= 16_000_000 {
            guard board.changeCount == revision else { return }
            change = revision
            appendImage(png, id: id)
        } else if let text = board.string(forType: .URL) ?? board.string(forType: .string),
                  !text.isEmpty, text.utf8.count <= 500_000 {
            guard board.changeCount == revision else { return }
            change = revision
            guard items.first?.text != text else { return }
            let scheme = URL(string: text)?.scheme?.lowercased()
            let kind: Item.Kind = scheme == "https" || scheme == "http" ? .link : .text
            items.insert(Item(id: id, created: .now, kind: kind, text: text), at: 0)
        } else {
            if board.changeCount == revision { change = revision }
            return
        }

        purge()
        persist()
        scheduleExpiration()
    }

    private func appendImage(_ data: Data, id: UUID) {
        do {
            _ = try NotchStorage.folder("Clipboard")
            try data.write(to: imageURL(id), options: .atomic)
            items.insert(Item(id: id, created: .now, kind: .image, text: nil), at: 0)
        } catch { self.error = "Could not save clipboard image." }
    }

    private func purge() {
        let cutoff = Date.now.addingTimeInterval(-86_400)
        let recent = Set(items.lazy.filter { $0.pinned != true && $0.created > cutoff }.prefix(50).map(\.id))
        let kept = items.filter { $0.pinned == true || recent.contains($0.id) }
        guard kept.count != items.count else { return }
        let ids = Set(kept.map(\.id))
        let removed = items.filter { !ids.contains($0.id) }
        items = kept
        persist()
        removeImages(removed)
    }

    private func scheduleExpiration() {
        expiration?.cancel()
        guard let oldest = items.last(where: { $0.pinned != true }) else { return }
        expiration = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0.2, oldest.created.addingTimeInterval(86_400).timeIntervalSinceNow))) }
            catch { return }
            self?.purge()
            self?.scheduleExpiration()
        }
    }

    private func imageURL(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".png") }

    private func persist() {
        do {
            _ = try NotchStorage.folder("Clipboard")
            try JSONEncoder().encode(items).write(to: index, options: .atomic)
            error = nil
        } catch { self.error = "Could not save clipboard history." }
    }

    private func removeImages(_ removed: [Item]) {
        for item in removed where item.kind == .image {
            thumbnails[item.id] = nil
            try? FileManager.default.removeItem(at: imageURL(item.id))
        }
    }
}

@MainActor
final class FileShelf: ObservableObject {
    struct Item: Codable, Identifiable {
        let id: UUID
        let url: URL
        let staged: Bool
        let bookmark: Data?

        var resolvedURL: URL {
            guard let bookmark else { return url }
            var stale = false
            return (try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                             relativeTo: nil, bookmarkDataIsStale: &stale)) ?? url
        }

        func matches(_ query: String) -> Bool {
            query.isEmpty || resolvedURL.lastPathComponent.localizedStandardContains(query)
        }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var error: String?
    private let index = NotchStorage.directory.appending(path: "Shelf/index.json")
    private let staging = OperationQueue()

    init() {
        staging.maxConcurrentOperationCount = 2
        staging.qualityOfService = .utility
        if let bytes = try? Data(contentsOf: index) {
            items = (try? JSONDecoder().decode([Item].self, from: bytes)) ?? []
        }
    }

    func accept(_ board: NSPasteboard) -> Bool {
        let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        if !promises.isEmpty {
            do {
                let destination = try NotchStorage.folder("Shelf").appending(path: UUID().uuidString, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                for promise in promises {
                    promise.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: staging) { [weak self] url, failure in
                        Task { @MainActor in
                            if failure == nil {
                                self?.add(url, staged: true)
                            } else {
                                self?.error = "The source app could not deliver a file."
                            }
                        }
                    }
                }
                return true
            } catch {
                self.error = "Could not stage the dropped files."
                return false
            }
        }
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        for url in urls { add(url, staged: false) }
        return !urls.isEmpty
    }

    func reveal(_ item: Item) {
        let url = item.resolvedURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            error = "This file is no longer available."
            return
        }
        error = nil
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
        persist()
        if item.staged, item.url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == index.deletingLastPathComponent() {
            try? FileManager.default.removeItem(at: item.url)
        }
    }

    private func add(_ url: URL, staged: Bool) {
        guard !items.contains(where: { $0.url == url }) else { return }
        let bookmark = staged ? nil : try? url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
        items.insert(Item(id: UUID(), url: url, staged: staged, bookmark: bookmark), at: 0)
        persist()
    }

    private func persist() {
        do {
            _ = try NotchStorage.folder("Shelf")
            try JSONEncoder().encode(items).write(to: index, options: .atomic)
            error = nil
        } catch { self.error = "Could not save the file shelf." }
    }
}
