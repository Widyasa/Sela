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

    @Published var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @Published var selected = Calendar.current.startOfDay(for: .now)
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var access = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var message: String?
    @Published private(set) var loading = false
    @Published private(set) var requesting = false
    private let loader = CalendarEventLoader()
    private var updateTask: Task<Void, Never>?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(calendarChanged), name: .EKEventStoreChanged, object: nil)
    }

    var canRead: Bool { access == .fullAccess }
    var headings: [String] {
        let calendar = Calendar.current
        let names = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { names[($0 + calendar.firstWeekday - 1) % 7] }
    }

    var days: [Date?] {
        let calendar = Calendar.current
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

    func update() {
        updateAuthorization()
        updateTask?.cancel()
        guard canRead, let range = Calendar.current.dateInterval(of: .month, for: month) else {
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
        guard let next = Calendar.current.date(byAdding: .month, value: offset, to: month) else { return }
        month = next
        selected = Calendar.current.isDate(.now, equalTo: month, toGranularity: .month)
            ? Calendar.current.startOfDay(for: .now) : month
        if !entries.isEmpty { entries = [] }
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
final class ClipboardHistory: ObservableObject {
    struct Item: Codable, Identifiable {
        enum Kind: String, Codable { case text, link, image }
        let id: UUID
        let created: Date
        let kind: Kind
        let text: String?
    }

    @Published private(set) var items: [Item] = []
    @Published var query = ""
    @Published var confirmClear = false
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "clipboardEnabled")
    @Published private(set) var error: String?
    private var timer: Timer?
    private var expiration: Task<Void, Never>?
    private var change = NSPasteboard.general.changeCount
    static let sampleInterval: TimeInterval = 0.125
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
        guard item.kind == .image,
              let source = CGImageSourceCreateWithURL(imageURL(item.id) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 96
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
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
        let kept = Array(items.filter { Date.now.timeIntervalSince($0.created) < 86_400 }.prefix(50))
        guard kept.count != items.count else { return }
        let ids = Set(kept.map(\.id))
        let removed = items.filter { !ids.contains($0.id) }
        items = kept
        persist()
        removeImages(removed)
    }

    private func scheduleExpiration() {
        expiration?.cancel()
        guard let oldest = items.last else { return }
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
        for item in removed where item.kind == .image { try? FileManager.default.removeItem(at: imageURL(item.id)) }
    }
}

@MainActor
final class FileShelf: ObservableObject {
    struct Item: Codable, Identifiable {
        let id: UUID
        let url: URL
        let staged: Bool
        let bookmark: Data?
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

    func url(for item: Item) -> URL {
        guard let bookmark = item.bookmark else { return item.url }
        var stale = false
        return (try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                         relativeTo: nil, bookmarkDataIsStale: &stale)) ?? item.url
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
