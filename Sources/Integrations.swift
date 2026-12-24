import AppKit
@preconcurrency import ApplicationServices
import Combine

enum NotchFeature: String, CaseIterable {
    case dashboard, music, calendar, clock, ai, clipboard, files, notes, pomodoro, todo, teleprompter

    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .music: "Music"
        case .calendar: "Calendar"
        case .clock: "Timer"
        case .ai: "AI Activity"
        case .clipboard: "Clipboard"
        case .files: "Files"
        case .notes: "Notes"
        case .pomodoro: "Pomodoro"
        case .todo: "To-do"
        case .teleprompter: "Teleprompter"
        }
    }

}

enum SelaLayout: String, CaseIterable {
    case floating, integrated

    var title: String { self == .floating ? "Floating" : "All in Notch" }

    func expandedSize(for tab: NotchFeature, topInset: CGFloat, available: CGSize) -> CGSize {
        let workspace = [NotchFeature.clipboard, .files, .todo, .notes].contains(tab)
        let width: CGFloat = self == .integrated ? 764 : workspace ? 820 : 560
        let height: CGFloat = self == .integrated ? 454 : workspace ? 526 : 300
        return CGSize(width: min(width, available.width - 72),
                      height: min(topInset + height, available.height * 0.78))
    }
}

struct ClockReading: Equatable, Sendable {
    let endsAt: Date
    let pausedSeconds: Int?
    let timerID: String?

    init(endsAt: Date, pausedSeconds: Int?, timerID: String? = nil) {
        self.endsAt = endsAt
        self.pausedSeconds = pausedSeconds
        self.timerID = timerID
    }

    func remaining(at date: Date) -> String {
        let seconds = pausedSeconds ?? max(0, Int(ceil(endsAt.timeIntervalSince(date))))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

enum ClockTimerControl {
    case pause, resume, stop
}

struct AIActivity: Identifiable {
    let id: String
    let provider: AIProvider
    let phase: AIPhase
    let sentAt: Date
    let turnID: String?
}

struct CompactNotchLayout {
    let notchWidth: CGFloat
    let primary: NotchFeature?
    let secondary: NotchFeature?

    var mainWingWidth: CGFloat {
        guard let primary else { return 0 }
        return primary == .clock || primary == .pomodoro ? 84 : 34
    }
    var leftWingWidth: CGFloat { mainWingWidth + (secondary == nil ? 0 : 28) }
    var width: CGFloat { leftWingWidth + notchWidth + mainWingWidth }
}

@MainActor
final class NotchModel: NSObject, ObservableObject {
    @Published var expanded = false
    private(set) var pinned = false
    @Published var showSettings = false {
        didSet {
            guard expanded, showSettings != oldValue else { return }
            activateTab()
            geometryChanged?()
        }
    }
    @Published var topInset: CGFloat = 0
    @Published var notchWidth: CGFloat = 0
    @Published var expandedSize = CGSize(width: 704, height: 350)
    @Published var layout = UserDefaults.standard.string(forKey: "selaLayout").flatMap(SelaLayout.init(rawValue:)) ?? .integrated {
        didSet {
            guard layout != oldValue else { return }
            UserDefaults.standard.set(layout.rawValue, forKey: "selaLayout")
            geometryChanged?()
        }
    }
    @Published var showsFloatingFiles = UserDefaults.standard.object(forKey: "floatingFiles") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsFloatingFiles, forKey: "floatingFiles") }
    }
    @Published var draggingFiles = false
    @Published var iconsOnLeft = UserDefaults.standard.object(forKey: "iconsOnLeft") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(iconsOnLeft, forKey: "iconsOnLeft")
            geometryChanged?()
        }
    }
    @Published var showInFullscreen = UserDefaults.standard.object(forKey: "showInFullscreen") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showInFullscreen, forKey: "showInFullscreen")
            fullscreenChanged?()
        }
    }
    @Published var tabOrder = NotchModel.savedTabOrder()
    @Published var enabledTabs = NotchModel.savedEnabledTabs()
    @Published private(set) var dashboardWidgets = NotchModel.savedDashboardWidgets()
    @Published private(set) var clock: ClockReading?
    @Published var timerDuration = "5:00"
    @Published private(set) var clockStarting = false
    @Published private(set) var clockMessage: String?
    @Published private(set) var clockControlPending = false
    @Published private(set) var clockControlMessage: String?
    @Published private(set) var clockIsEstimated = false
    @Published private(set) var accessibilityGranted = AXIsProcessTrusted()
    @Published private(set) var chatGPTEnabled = UserDefaults.standard.bool(forKey: "chatGPTDesktopEnabled")
    @Published private(set) var chatGPTConnection = DesktopAI.Connection.appClosed
    @Published private(set) var activities: [AIActivity] = []
    @Published var aiSection = AISection.activity
    @Published private var completedActivity: AIActivity?
    @Published private(set) var hookMessage: String?
    @Published var opensTodoComposer = false
    @Published private var chosenTab: NotchFeature?
    @Published private var compactChoice: NotchFeature?
    private var compactAutomatic: NotchFeature?
    let calendar = NotchCalendar()
    let clipboard = ClipboardHistory()
    let shelf = FileShelf()
    let notes = LocalNotes()
    let todos = LocalTodos()
    let pomodoro = PomodoroTimer()
    let music = MusicLibrary()
    let aiUsage = AIUsage()
    let loginItem = LoginItem()
    var geometryChanged: (() -> Void)?
    var fullscreenChanged: (() -> Void)?
    var openTeleprompter: (() -> Void)?
    private var clockProbe: ClockProbe?
    private var desktopAI: DesktopAI?
    private var codexDesktop: CodexDesktopMonitor?
    private var inbox: ActivityInbox?
    private var clockExpiry: Task<Void, Never>?
    private var clockRequest: (id: UUID, endsAt: Date, previous: ClockReading?)?
    private var clockRequestTimeout: Task<Void, Never>?
    private var completionExpiry: Task<Void, Never>?
    private var desktopCodexSessions: Set<String> = []

    override init() {
        super.init()
        clockProbe = ClockProbe { [weak self] result in
            Task { @MainActor in
                guard let self, self.accessibilityGranted else { return }
                self.receiveClockReading(result)
            }
        }
        desktopAI = DesktopAI(
            onEvent: { [weak self] event in Task { @MainActor in self?.receiveActivity(event) } },
            connectionChanged: { [weak self] status in Task { @MainActor in self?.chatGPTConnection = status } }
        )
        codexDesktop = CodexDesktopMonitor { [weak self] events in
            guard let self else { return }
            for event in events { receiveActivity(event, fromCodexDesktop: true) }
        }
        inbox = ActivityInbox { [weak self] event in self?.receiveActivity(event) }
        inbox?.start()
        updateCompactSelection()
        music.changed = { [weak self] in
            self?.updateCompactSelection()
            self?.geometryChanged?()
        }
        pomodoro.changed = { [weak self] in
            guard let self else { return }
            objectWillChange.send()
            updateCompactSelection()
            geometryChanged?()
        }

        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(workspaceChanged(_:)),
                                  name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        notifications.addObserver(self, selector: #selector(workspaceChanged(_:)),
                                  name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        notifications.addObserver(self, selector: #selector(applicationActivated(_:)),
                                  name: NSWorkspace.didActivateApplicationNotification, object: nil)
        refresh()
    }

    private static func savedTabOrder() -> [NotchFeature] {
        let preference = UserDefaults.standard.stringArray(forKey: "tabOrder") ?? []
        let editorial: [NotchFeature] = [.dashboard, .calendar, .music, .clock, .clipboard, .todo, .files, .notes, .ai, .pomodoro, .teleprompter]
        var result: [NotchFeature] = []
        let saved = preference.compactMap(NotchFeature.init(rawValue:))
        let current = saved.contains(.dashboard) ? saved : [.dashboard] + saved
        for item in current + editorial where !result.contains(item) {
            result.append(item)
        }
        return result
    }

    private static func savedEnabledTabs() -> Set<NotchFeature> {
        let defaults = UserDefaults.standard
        let stored = defaults.stringArray(forKey: "enabledTabs") ?? NotchFeature.allCases.map(\.rawValue)
        var enabled = Set(stored.compactMap(NotchFeature.init(rawValue:)))
        let savedOrder = defaults.stringArray(forKey: "tabOrder") ?? []
        for feature in [NotchFeature.dashboard, .notes, .pomodoro, .todo, .teleprompter] where !savedOrder.contains(feature.rawValue) {
            enabled.insert(feature)
        }
        return enabled
    }

    private func saveTabs() {
        UserDefaults.standard.set(tabOrder.map(\.rawValue), forKey: "tabOrder")
        UserDefaults.standard.set(enabledTabs.map(\.rawValue).sorted(), forKey: "enabledTabs")
    }

    static let availableWidgets: [NotchFeature] = [.music, .calendar, .clipboard, .notes, .pomodoro, .todo]

    private static func savedDashboardWidgets() -> Set<NotchFeature> {
        let defaults = UserDefaults.standard
        let stored = defaults.stringArray(forKey: "dashboardWidgets")
        var selected = Set(stored?.compactMap(NotchFeature.init(rawValue:)) ?? [.music, .calendar, .clipboard, .todo])
        if !defaults.bool(forKey: "didAddTodoWidget") {
            if stored != nil, selected.count < 4 {
                selected.insert(.todo)
                defaults.set(selected.map(\.rawValue).sorted(), forKey: "dashboardWidgets")
            }
            defaults.set(true, forKey: "didAddTodoWidget")
        }
        return Set(availableWidgets.filter { selected.contains($0) }.prefix(4))
    }

    func setDashboardWidget(_ feature: NotchFeature, enabled: Bool) {
        guard Self.availableWidgets.contains(feature) else { return }
        if enabled {
            guard dashboardWidgets.count < 4 else { return }
            dashboardWidgets.insert(feature)
        } else {
            dashboardWidgets.remove(feature)
        }
        UserDefaults.standard.set(dashboardWidgets.map(\.rawValue).sorted(), forKey: "dashboardWidgets")
    }

    var tabs: [NotchFeature] { tabOrder.filter { enabledTabs.contains($0) } }
    var visibleWidgets: [NotchFeature] { tabs.filter { dashboardWidgets.contains($0) } }

    var activeFeatures: [NotchFeature] {
        var features: [NotchFeature] = []
        if clock != nil { features.append(.clock) }
        if pomodoro.reading != nil { features.append(.pomodoro) }
        if activities.contains(where: { $0.phase == .running }) { features.append(.ai) }
        if music.playingTrack != nil { features.append(.music) }
        return features.filter { enabledTabs.contains($0) }
    }

    var compactPrimary: NotchFeature? {
        let active = activeFeatures
        if let compactChoice, active.contains(compactChoice) { return compactChoice }
        if let compactAutomatic, active.contains(compactAutomatic) { return compactAutomatic }
        return active.first ?? (completion != nil && enabledTabs.contains(.ai) ? .ai : nil)
    }

    var completion: AIProvider? { completedActivity?.provider }

    var codexStatus: AIPhase? {
        guard enabledTabs.contains(.ai) else { return nil }
        if completion == .codex { return .completed }
        return activities.contains { $0.provider == .codex && $0.phase == .running } ? .running : nil
    }

    var alternateActivities: [NotchFeature] {
        let current = expanded ? (showSettings ? nil : tab) : compactPrimary
        var alternates = activeFeatures.filter { $0 != current }
        if completion != nil, enabledTabs.contains(.ai), current != .ai, !alternates.contains(.ai) {
            alternates.append(.ai)
        }
        if !expanded {
            alternates.removeAll { $0 == compactLayout.secondary }
        } else if codexStatus != nil {
            alternates.removeAll { $0 == .ai || $0 == .music }
        }
        return alternates
    }

    var compactLayout: CompactNotchLayout {
        let primary = compactPrimary
        var secondary = activeFeatures.first { $0 != primary }
        if secondary == nil, primary != .ai, enabledTabs.contains(.ai), completion != nil { secondary = .ai }
        return CompactNotchLayout(notchWidth: notchWidth, primary: primary, secondary: secondary)
    }

    var floatingWidgets: [NotchFeature] {
        guard layout == .floating else { return [] }
        var widgets = visibleWidgets.filter { $0 == .clipboard || $0 == .todo }
        if showsFloatingFiles, enabledTabs.contains(.files) { widgets.append(.files) }
        return widgets
    }

    var shelfWidgets: [NotchFeature] {
        !showSettings && tab == .dashboard ? floatingWidgets : []
    }

    var tab: NotchFeature {
        chosenTab ?? (enabledTabs.contains(.dashboard) ? .dashboard : nil) ?? compactPrimary
            ?? tabs.first { $0 != .teleprompter } ?? .music
    }

    func expand(pinned: Bool = false) {
        if pinned { self.pinned = true }
        guard !expanded else { return }
        calendar.syncDay(resetSelection: true)
        chosenTab = tab
        expanded = true
        geometryChanged?()
        activateTab()
    }

    func collapse() {
        pinned = false
        guard expanded else { return }
        expanded = false
        showSettings = false
        chosenTab = nil
        geometryChanged?()
    }

    func unpin() { pinned = false }

    func choose(_ feature: NotchFeature) {
        if feature == .teleprompter {
            openTeleprompter?()
            return
        }
        if expanded { unpin() }
        let changed = tab != feature
        chosenTab = feature
        if activeFeatures.contains(feature) { compactChoice = feature }
        if expanded, changed { activateTab() }
        geometryChanged?()
    }

    func openCodexActivity() {
        aiSection = .activity
        showSettings = false
        choose(.ai)
        expand()
    }

    func openCompactActivity(_ feature: NotchFeature) {
        if feature == .ai {
            openCodexActivity()
        } else {
            if feature == .music, let provider = music.playingProvider, music.provider != provider {
                music.select(provider)
            }
            showSettings = false
            choose(feature)
            expand()
        }
    }

    func composeTodo() {
        opensTodoComposer = true
        choose(.todo)
    }

    func chooseAlternate(_ feature: NotchFeature) {
        guard alternateActivities.contains(feature) else { return }
        if expanded {
            showSettings = false
            choose(feature)
        } else if activeFeatures.contains(feature) {
            compactChoice = feature
            geometryChanged?()
        } else {
            choose(feature)
            expand()
        }
    }

    func setTab(_ feature: NotchFeature, enabled: Bool) {
        if enabled {
            enabledTabs.insert(feature)
        } else if feature == .teleprompter || enabledTabs.subtracting([.teleprompter]).count > 1 {
            enabledTabs.remove(feature)
            if chosenTab == feature { chosenTab = nil }
            if compactChoice == feature { compactChoice = nil }
        }
        saveTabs()
        geometryChanged?()
    }

    func moveTab(_ feature: NotchFeature, _ amount: Int) {
        guard let start = tabOrder.firstIndex(of: feature), tabOrder.indices.contains(start + amount) else { return }
        tabOrder.swapAt(start, start + amount)
        saveTabs()
    }

    func refresh() {
        updateCodexMonitoring()
        let granted = AXIsProcessTrusted()
        let newlyGranted = !accessibilityGranted && granted
        if accessibilityGranted != granted { accessibilityGranted = granted }
        if granted {
            if newlyGranted, clockIsEstimated, let clock {
                Task { await clockProbe?.preferTimer(endingNear: clock.endsAt) }
            } else {
                Task { await clockProbe?.refresh() }
            }
        } else {
            Task { await clockProbe?.stop() }
            if !clockIsEstimated { updateClock(nil) }
        }
        Task { await desktopAI?.refresh() }
        music.refresh()
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        refresh()
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    func connectChatGPT() {
        chatGPTEnabled = true
        UserDefaults.standard.set(true, forKey: "chatGPTDesktopEnabled")
        if AXIsProcessTrusted() { refresh() } else { requestAccessibility() }
    }

    func disconnectChatGPT() {
        chatGPTEnabled = false
        UserDefaults.standard.set(false, forKey: "chatGPTDesktopEnabled")
        Task { await desktopAI?.refresh() }
        activities.removeAll { $0.provider == .chatgpt }
        updateCompactSelection()
        geometryChanged?()
    }

    func openChatGPT() {
        for bundleID in DesktopAI.chatGPTBundleIDs {
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                NSWorkspace.shared.openApplication(at: app, configuration: .init())
                break
            }
        }
    }

    func openClock() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.clock") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    func openShortcuts() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    func startClockTimer(seconds: Int) {
        let requestID = UUID()
        guard !clockStarting, !clockControlPending,
              let url = ClockTimerShortcut.url(seconds: seconds, requestID: requestID) else { return }
        clockRequest = (requestID, .now.addingTimeInterval(TimeInterval(seconds)), clock)
        clockStarting = true
        clockMessage = nil
        clockControlMessage = nil
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(url, configuration: configuration) { [weak self] _, error in
            let opened = error == nil
            Task { @MainActor in
                if opened { self?.showRequestedTimer(id: requestID) } else { self?.clockRequestFailed(id: requestID) }
            }
        }
        clockRequestTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, clockStarting, clockRequest?.id == requestID else { return }
            clockStarting = false
            clockMessage = "Clock hasn’t confirmed the timer. Check Clock before starting it again."
        }
    }

    func controlClockTimer(_ control: ClockTimerControl) {
        guard !clockControlPending, !clockStarting, let clock, let clockProbe else { return }
        guard AXIsProcessTrusted() else {
            refresh()
            clockControlMessage = "Allow Accessibility to control the timer from Sela."
            return
        }
        clockControlPending = true
        clockControlMessage = nil
        Task {
            let result = await clockProbe.perform(control, on: clock)
            clockControlPending = false
            switch result {
            case .success(let reading):
                finishClockRequest()
                clockMessage = nil
                clockIsEstimated = false
                updateClock(reading)
            case .failure:
                clockControlMessage = "Couldn’t confirm the change in Clock. Open Timers in Clock and try again."
            }
            await clockProbe.refresh()
        }
    }

    func handleClockCallback(_ url: URL) {
        guard let (id, result) = ClockTimerShortcut.callback(url), clockRequest?.id == id else { return }
        guard result == "started" else { clockRequestFailed(id: id); return }
        showRequestedTimer(id: id)
        finishClockRequest()
    }

    private func showRequestedTimer(id: UUID) {
        guard let clockRequest, clockRequest.id == id, clockStarting || clockMessage != nil else { return }
        clockStarting = false
        clockMessage = nil
        guard clockRequest.endsAt > .now else { return }
        clockIsEstimated = true
        updateClock(ClockReading(endsAt: clockRequest.endsAt, pausedSeconds: nil))
        if accessibilityGranted { Task { await clockProbe?.preferTimer(endingNear: clockRequest.endsAt) } }
    }

    private func clockRequestFailed(id: UUID) {
        guard let clockRequest, clockRequest.id == id else { return }
        if clockIsEstimated, clock?.endsAt == clockRequest.endsAt {
            clockIsEstimated = false
            updateClock(clockRequest.previous)
            if accessibilityGranted { Task { await clockProbe?.clearTimerPreference() } }
        }
        finishClockRequest()
        clockMessage = "Clock couldn’t start the timer. In Shortcuts, check Mac Notch Timer and its Start Timer action."
    }

    private func finishClockRequest() {
        clockRequest = nil
        clockStarting = false
        clockRequestTimeout?.cancel()
        clockRequestTimeout = nil
    }

    func enableMusic(_ provider: MusicProvider) {
        music.enable(provider)
    }

    func installHook(_ provider: AIProvider) {
        guard let executable = Bundle.main.executableURL else { return }
        do {
            try HookSetup.install(for: provider, executable: executable)
            hookMessage = provider == .codex
                ? "Codex hooks added. Open Codex to review and trust them."
                : "\(provider.title) hooks added. Start a new agent session."
        } catch {
            hookMessage = "Could not add \(provider.title) hooks. \(error.localizedDescription)"
        }
    }

    func clearActivityMarks() {
        activities.removeAll { $0.phase != .running }
        completedActivity = nil
        completionExpiry?.cancel()
        geometryChanged?()
    }

    private func activateTab() {
        let currentTab = showSettings ? nil : tab
        switch currentTab {
        case .dashboard:
            let widgets = visibleWidgets
            if widgets.contains(.music) { music.refresh() }
            if widgets.contains(.calendar) { calendar.update() }
            if widgets.contains(.notes) { notes.load() }
            if widgets.contains(.todo) { todos.load() }
        case .music: music.refresh()
        case .calendar: calendar.update()
        case .todo: todos.load()
        case .clock where accessibilityGranted: Task { await clockProbe?.refresh() }
        case .ai: Task { await desktopAI?.refresh() }
        default: break
        }
    }

    private func receiveActivity(_ event: HookEvent, fromCodexDesktop: Bool = false) {
        if event.provider == .chatgpt, event.session.hasPrefix("desktop-"), !chatGPTEnabled { return }
        let id = event.provider.rawValue + ":" + event.session
        let previous = activities.first(where: { $0.id == id })
        let samePhase = previous?.phase == event.phase
        let changedTurn = event.turnID != nil && previous?.turnID != nil && event.turnID != previous?.turnID
        let newCodexTurn = fromCodexDesktop && event.turnID != nil && event.turnID != previous?.turnID
        let confirmsHook = samePhase && newCodexTurn && previous?.turnID == nil
            && abs(event.sentAt.timeIntervalSince(previous?.sentAt ?? event.sentAt)) < 3
        if let previous, event.sentAt < previous.sentAt, !confirmsHook { return }
        if samePhase, !newCodexTurn { return }
        if event.phase != .running {
            // A resumed chat can deliver its terminal event before Sela has seen the start.
            let confirmedTerminal = fromCodexDesktop && (event.phase == .completed || event.phase == .cancelled)
            if previous?.phase != .running, !confirmedTerminal { return }
            if previous?.phase == .running, changedTurn { return }
        }
        let isDesktop = event.session.hasPrefix("desktop-")
        if event.provider == .cursor, event.phase == .running {
            if isDesktop, activities.contains(where: { $0.provider == .cursor && $0.phase == .running && !$0.id.contains(":desktop-") }) { return }
            if !isDesktop { activities.removeAll { $0.provider == .cursor && $0.phase == .running && $0.id.contains(":desktop-") } }
        }
        if fromCodexDesktop {
            if event.phase == .running { desktopCodexSessions.insert(event.session) }
            else { desktopCodexSessions.remove(event.session) }
        }
        let activity = AIActivity(id: id, provider: event.provider, phase: event.phase,
                                  sentAt: max(event.sentAt, previous?.sentAt ?? event.sentAt), turnID: event.turnID)
        activities.removeAll { $0.id == id }
        activities.insert(activity, at: 0)
        if activities.count > 20 { activities.removeLast(activities.count - 20) }
        if event.provider == .codex, event.phase == .running, completedActivity?.id == id {
            completionExpiry?.cancel()
            completedActivity = nil
        }
        if event.phase == .completed, !confirmsHook, Date.now.timeIntervalSince(event.sentAt) < 30 {
            showCompletion(activity)
        }
        updateCompactSelection()
        geometryChanged?()
    }

    private func showCompletion(_ activity: AIActivity) {
        completedActivity = activity
        completionExpiry?.cancel()
        let duration: Duration = activity.provider == .codex ? .seconds(8) : .seconds(4.5)
        completionExpiry = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            guard let self else { return }
            completedActivity = nil
            geometryChanged?()
        }
    }

    @objc private func workspaceChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if let provider = MusicProvider.allCases.first(where: { $0.bundleID == app.bundleIdentifier }), provider != .youtube {
            music.run(.read, provider: provider)
        }
        if DesktopAI.provider(app) != nil { Task { await desktopAI?.refresh() } }
        if DesktopAI.chatGPTBundleIDs.contains(app.bundleIdentifier ?? "") { updateCodexMonitoring() }
        if ClockProbe.sourceIDs.contains(app.bundleIdentifier ?? ""), accessibilityGranted {
            Task { await clockProbe?.refresh() }
        }
    }

    @objc private func applicationActivated(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier == MusicProvider.apple.bundleID {
            music.run(.read, provider: .apple)
        }
        if AXIsProcessTrusted() != accessibilityGranted { refresh(); return }
        guard accessibilityGranted,
              let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let bundleID = app.bundleIdentifier
        Task { await clockProbe?.frontAppChanged(bundleID) }
        if DesktopAI.provider(app) != nil { Task { await desktopAI?.refresh() } }
    }

    private func updateCompactSelection() {
        let active = activeFeatures
        if let compactChoice, !active.contains(compactChoice) { self.compactChoice = nil }
        if compactAutomatic == nil || !active.contains(where: { $0 == compactAutomatic }) {
            compactAutomatic = active.first
        }
    }

    func stopCodexMonitoring() {
        codexDesktop?.stop()
        let sessions = desktopCodexSessions
        desktopCodexSessions.removeAll()
        for session in sessions {
            receiveActivity(HookEvent(provider: .codex, phase: .unknown, session: session, sentAt: .now))
        }
    }

    private func updateCodexMonitoring() {
        if NSWorkspace.shared.runningApplications.contains(where: {
            !$0.isTerminated && DesktopAI.chatGPTBundleIDs.contains($0.bundleIdentifier ?? "")
        }) {
            codexDesktop?.start()
        } else {
            stopCodexMonitoring()
        }
    }

    private func receiveClockReading(_ reading: ClockReading?) {
        guard !clockControlPending else { return }
        if clockIsEstimated {
            guard let reading, let clock, reading.pausedSeconds == nil,
                  abs(reading.endsAt.timeIntervalSince(clock.endsAt)) <= 4 else { return }
            clockIsEstimated = false
        }
        updateClock(reading)
    }

    private func updateClock(_ next: ClockReading?) {
        if next == clock { return }
        if !clockIsEstimated, let next, let clock, next.timerID == clock.timerID,
           next.pausedSeconds == nil, clock.pausedSeconds == nil,
           abs(clock.endsAt.timeIntervalSince(next.endsAt)) < 1.5 { return }
        clock = next
        if next == nil { clockIsEstimated = false }
        clockExpiry?.cancel()
        updateCompactSelection()
        geometryChanged?()
        guard let next, next.pausedSeconds == nil else { return }
        clockExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, next.endsAt.timeIntervalSinceNow))) } catch { return }
            self?.updateClock(nil)
        }
    }
}

enum ClockTimerShortcut {
    static let name = "Mac Notch Timer"
    private static let callbackScheme = "macnotch-clock"

    static func seconds(in input: String) -> Int? {
        let fields = input.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count), fields.allSatisfy({ (1...2).contains($0.count) }),
              let first = Int(fields[0]), first >= 0,
              fields.dropFirst().allSatisfy({ $0.count == 2 && (0...59).contains(Int($0) ?? -1) }),
              fields.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let seconds = fields.reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        return (1...86_399).contains(seconds) ? seconds : nil
    }

    static func url(seconds: Int, requestID: UUID) -> URL? {
        guard (1...86_399).contains(seconds) else { return nil }
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "x-callback-url"
        components.path = "/run-shortcut"
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: String(seconds)),
            URLQueryItem(name: "x-success", value: "\(callbackScheme)://started/\(requestID)"),
            URLQueryItem(name: "x-error", value: "\(callbackScheme)://failed/\(requestID)"),
            URLQueryItem(name: "x-cancel", value: "\(callbackScheme)://cancelled/\(requestID)")
        ]
        return components.url
    }

    static func callback(_ url: URL) -> (UUID, String)? {
        guard url.scheme == callbackScheme, let host = url.host,
              ["started", "failed", "cancelled"].contains(host), url.pathComponents.count == 2,
              let requestID = UUID(uuidString: url.lastPathComponent) else { return nil }
        return (requestID, host)
    }
}

enum ClockCountdown {
    private static let pattern = try? NSRegularExpression(pattern: #"^\s*([0-9]{1,3}[:.][0-5][0-9](?:[:.][0-5][0-9])?)(?![0-9:.])"#)

    static func seconds(in label: String) -> Int? {
        guard let match = pattern?.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let length = Range(match.range(at: 1), in: label) else { return nil }
        let parts = label[length].split(whereSeparator: { $0 == ":" || $0 == "." })
        let values = parts.compactMap { Int($0) }
        guard values.count == parts.count else { return nil }
        let seconds = values.reduce(0) { $0 * 60 + $1 }
        return (1...359_999).contains(seconds) ? seconds : nil
    }
}

private actor ClockProbe {
    enum ControlResult {
        case success(ClockReading?)
        case failure
    }

    private struct WindowTimer {
        let node: AXUIElement
        let id: String
        let seconds: Int
        let paused: Bool
        let toggle: AXUIElement

        var reading: ClockReading {
            ClockReading(endsAt: paused ? .distantPast : .now.addingTimeInterval(TimeInterval(seconds)),
                         pausedSeconds: paused ? seconds : nil, timerID: id)
        }
    }

    private static let clockID = "com.apple.clock"
    private static let menuProcesses = ["com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.MenuBarAgent"]
    static let sourceIDs = menuProcesses + [clockID]
    private let onReading: @Sendable (ClockReading?) -> Void
    private var observers: [pid_t: AXObserver] = [:]
    private var observedItems: [AXUIElement] = []
    private var pendingScan: Task<Void, Never>?
    private var windowPoll: Task<Void, Never>?
    private var usingClockWindow = false
    private var preferredEnd: Date?
    private var preferredWindowTimerID: String?

    init(onReading: @escaping @Sendable (ClockReading?) -> Void) {
        self.onReading = onReading
    }

    func preferTimer(endingNear date: Date) {
        preferredEnd = date
        preferredWindowTimerID = nil
        refresh()
    }

    func clearTimerPreference() {
        preferredEnd = nil
        preferredWindowTimerID = nil
        refresh()
    }

    func perform(_ control: ClockTimerControl, on expected: ClockReading) async -> ControlResult {
        guard AXIsProcessTrusted() else { return .failure }
        var openedClock = false
        var selectedTab = false
        for _ in 0..<12 {
            let windows = clockWindows()
            let matches = windows.flatMap { window in
                windowTimers(window).filter { self.matches($0, expected: expected) }.map { (window, $0) }
            }
            if matches.count > 1 { return .failure }
            if let (window, timer) = matches.first {
                return await perform(control, on: timer, in: window)
            }
            if windows.isEmpty, !openedClock,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.clockID) {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
                openedClock = true
            } else if !selectedTab,
                      let tab = windows.lazy.compactMap({ self.timersTab(in: $0) }).first(where: { !self.isTimerTabSelected($0) }) {
                selectedTab = AXUIElementPerformAction(tab, kAXPressAction as CFString) == .success
            }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return .failure }
        }
        return .failure
    }

    private func matches(_ timer: WindowTimer, expected: ClockReading) -> Bool {
        if let id = expected.timerID { return timer.id == id }
        if let seconds = expected.pausedSeconds { return timer.paused && abs(timer.seconds - seconds) <= 1 }
        return !timer.paused && abs(expected.endsAt.timeIntervalSinceNow - Double(timer.seconds)) <= 4
    }

    private func perform(_ control: ClockTimerControl, on timer: WindowTimer, in window: AXUIElement) async -> ControlResult {
        let action: AXError
        switch control {
        case .pause, .resume:
            if timer.paused == (control == .pause) { return .success(timer.reading) }
            action = AXUIElementPerformAction(timer.toggle, kAXPressAction as CFString)
        case .stop:
            guard let cancel = await cancelButton(for: timer, in: window) else { return .failure }
            action = AXUIElementPerformAction(cancel, kAXPressAction as CFString)
        }
        // Clock can update its controls asynchronously after handling the press.
        guard action == .success || action == .cannotComplete else { return .failure }
        for _ in 0..<8 {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return .failure }
            let updated = windowTimers(window).first { $0.id == timer.id }
            switch control {
            case .pause, .resume:
                guard let updated, updated.paused == (control == .pause) else { continue }
                preferredWindowTimerID = updated.id
                preferredEnd = updated.reading.endsAt
                return .success(updated.reading)
            case .stop:
                guard updated == nil, let tab = timersTab(in: window), isTimerTabSelected(tab) else { continue }
                preferredWindowTimerID = nil
                preferredEnd = nil
                return .success(nil)
            }
        }
        return .failure
    }

    private func clockWindows() -> [AXUIElement] {
        guard let clock = NSRunningApplication.runningApplications(withBundleIdentifier: Self.clockID).first else { return [] }
        let root = applicationRoot(clock.processIdentifier)
        return attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
    }

    private func timersTab(in window: AXUIElement) -> AXUIElement? {
        guard let toolbar = children(window).first(where: { attribute($0, kAXRoleAttribute) as? String == kAXToolbarRole }) else {
            return nil
        }
        return children(toolbar).first {
            attribute($0, kAXRoleAttribute) as? String == kAXRadioButtonRole &&
                ["timer", "timers", "pewaktu", "pengatur waktu"].contains(buttonLabel($0))
        }
    }

    private func isTimerTabSelected(_ tab: AXUIElement) -> Bool {
        (attribute(tab, kAXValueAttribute) as? NSNumber)?.boolValue == true
    }

    private func cancelButton(for timer: WindowTimer, in window: AXUIElement) async -> AXUIElement? {
        if !isSelected(timer.node) {
            let selected = AXUIElementSetAttributeValue(timer.node, kAXSelectedAttribute as CFString, kCFBooleanTrue)
            if selected != .success {
                let parent = element(timer.node, kAXParentAttribute)
                let parentSelection = parent.map {
                    AXUIElementSetAttributeValue($0, kAXSelectedChildrenAttribute as CFString, [timer.node] as CFArray)
                }
                if parentSelection != .success { _ = AXUIElementPerformAction(timer.node, kAXPressAction as CFString) }
            }
            for _ in 0..<4 {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return nil }
                if isSelected(timer.node) { break }
            }
        }
        // The detail pane's Cancel button acts on the selected timer.
        guard isSelected(timer.node) else { return nil }
        return windowElements(window).first {
            attribute($0, kAXRoleAttribute) as? String == kAXButtonRole &&
                attribute($0, kAXIdentifierAttribute) as? String == "CancelButton"
        }
    }

    private func isSelected(_ timer: AXUIElement) -> Bool {
        ([timer] + children(timer)).contains { (attribute($0, kAXSelectedAttribute) as? NSNumber)?.boolValue == true }
    }

    func refresh() {
        guard AXIsProcessTrusted() else { return }
        if preferredWindowTimerID == nil, let preferredEnd, preferredEnd < .now { self.preferredEnd = nil }
        let apps = NSWorkspace.shared.runningApplications.filter {
            Self.sourceIDs.contains($0.bundleIdentifier ?? "")
        }
        for pid in observers.keys.filter({ pid in !apps.contains { $0.processIdentifier == pid } }) {
            if let observer = observers.removeValue(forKey: pid) {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            observedItems.removeAll { item in
                var owner: pid_t = 0
                return AXUIElementGetPid(item, &owner) == .success && owner == pid
            }
        }

        var reading: ClockReading?
        for app in apps where app.bundleIdentifier != Self.clockID {
            let pid = app.processIdentifier
            let root = applicationRoot(pid)
            let bars = [element(root, "AXExtrasMenuBar"), element(root, kAXMenuBarAttribute)].compactMap { $0 }
            for bar in bars.isEmpty ? [root] : bars {
                watch(bar, pid: pid)
                for item in timerItems(in: bar) {
                    watch(item, pid: pid)
                    if preferredWindowTimerID == nil, let (seconds, paused) = countdown(in: item),
                       matchesPreferredEnd(seconds: seconds, paused: paused) {
                        reading = clockReading(seconds, paused: paused)
                        break
                    }
                }
                if reading != nil { break }
            }
            if reading != nil { break }
        }

        usingClockWindow = false
        if (reading == nil || preferredEnd != nil), let clock = apps.first(where: { $0.bundleIdentifier == Self.clockID }) {
            let pid = clock.processIdentifier
            let root = applicationRoot(pid)
            let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
            for window in windows {
                watch(window, pid: pid)
                if let windowTimer = windowTimers(window).first(where: {
                    if let preferredWindowTimerID { return $0.id == preferredWindowTimerID }
                    return matchesPreferredEnd(seconds: $0.seconds, paused: $0.paused)
                }) {
                    watch(windowTimer.node, pid: pid)
                    if preferredEnd != nil {
                        preferredWindowTimerID = windowTimer.id
                        if !windowTimer.paused {
                            preferredEnd = .now.addingTimeInterval(TimeInterval(windowTimer.seconds))
                        }
                    }
                    reading = windowTimer.reading
                    usingClockWindow = true
                    break
                }
            }
            if reading == nil, preferredWindowTimerID != nil {
                preferredWindowTimerID = nil
                if !windows.isEmpty { preferredEnd = nil }
            }
        }
        onReading(reading)
        updatePolling()
    }

    func frontAppChanged(_ bundleID: String?) {
        if bundleID == Self.clockID { refresh() } else { updatePolling() }
    }

    func stop() {
        windowPoll?.cancel()
        windowPoll = nil
        pendingScan?.cancel()
        pendingScan = nil
        usingClockWindow = false
        preferredEnd = nil
        preferredWindowTimerID = nil
        for observer in observers.values {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observers.removeAll()
        observedItems.removeAll()
    }

    private func applicationRoot(_ pid: pid_t) -> AXUIElement {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.12)
        if observers[pid] == nil { installObserver(pid: pid, root: root) }
        return root
    }

    private func updatePolling() {
        let shouldPoll = usingClockWindow || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.clockID
        if !shouldPoll {
            windowPoll?.cancel()
            windowPoll = nil
        } else if windowPoll == nil {
            windowPoll = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                await self?.refreshAfterPoll()
            }
        }
    }

    private func refreshAfterPoll() {
        windowPoll = nil
        if AXIsProcessTrusted() { refresh() }
    }

    private func clockReading(_ seconds: Int, paused: Bool) -> ClockReading {
        ClockReading(
            endsAt: paused ? .distantPast : .now.addingTimeInterval(TimeInterval(seconds)),
            pausedSeconds: paused ? seconds : nil
        )
    }

    private func matchesPreferredEnd(seconds: Int, paused: Bool) -> Bool {
        guard let preferredEnd else { return true }
        return !paused && abs(preferredEnd.timeIntervalSinceNow - Double(seconds)) <= 4
    }

    private func windowTimers(_ window: AXUIElement) -> [WindowTimer] {
        windowElements(window).compactMap { node in
            guard let id = attribute(node, kAXIdentifierAttribute) as? String, UUID(uuidString: id) != nil else { return nil }
            let controls = children(node).filter { attribute($0, kAXRoleAttribute) as? String == kAXButtonRole }
            let pause = ["pause", "jeda"]
            let resume = ["resume", "lanjutkan"]
            guard let toggle = controls.first(where: { (pause + resume).contains(buttonLabel($0)) }),
                  let (seconds, _) = countdown(in: node) else { return nil }
            return WindowTimer(node: node, id: id, seconds: seconds, paused: resume.contains(buttonLabel(toggle)), toggle: toggle)
        }
    }

    private func buttonLabel(_ button: AXUIElement) -> String {
        (attribute(button, kAXDescriptionAttribute) as? String
            ?? attribute(button, kAXTitleAttribute) as? String
            ?? "").lowercased()
    }

    private func windowElements(_ window: AXUIElement) -> [AXUIElement] {
        var queue = [window]
        var index = 0
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(180))
        while index < queue.count, queue.count < 80, ContinuousClock.now < deadline {
            queue += children(queue[index]).prefix(80 - queue.count)
            index += 1
        }
        return queue
    }

    private func installObserver(pid: pid_t, root: AXUIElement) {
        let callback: AXObserverCallback = { _, _, _, context in
            guard let context else { return }
            let probe = Unmanaged<ClockProbe>.fromOpaque(context).takeUnretainedValue()
            Task { await probe.scheduleScan() }
        }
        var observer: AXObserver?
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        observers[pid] = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        watch(root, pid: pid)
    }

    private func watch(_ element: AXUIElement, pid: pid_t) {
        guard let observer = observers[pid], !observedItems.contains(where: { CFEqual($0, element) }) else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXCreatedNotification, kAXUIElementDestroyedNotification, kAXLayoutChangedNotification,
                     kAXValueChangedNotification, kAXTitleChangedNotification, kAXWindowCreatedNotification] {
            AXObserverAddNotification(observer, element, name as CFString, context)
        }
        if observedItems.count >= 30 { observedItems.removeAll(keepingCapacity: true) }
        observedItems.append(element)
    }

    private func scheduleScan() {
        guard pendingScan == nil else { return }
        pendingScan = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            await self?.refreshAfterNotification()
        }
    }

    private func refreshAfterNotification() {
        pendingScan = nil
        if AXIsProcessTrusted() { refresh() }
    }

    private func timerItems(in root: AXUIElement) -> [AXUIElement] {
        var matches: [AXUIElement] = []
        var queue = [root]
        var index = 0
        while index < queue.count, index < 60 {
            let node = queue[index]
            index += 1
            let labels = [kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                .compactMap { attribute(node, $0) as? String }.joined(separator: " ").lowercased()
            if labels.range(of: #"\b(timer|timers|pewaktu|pengatur waktu)\b"#, options: .regularExpression) != nil {
                matches.append(node)
                if matches.count == 8 { break }
            }
            if queue.count < 60 {
                queue += children(node).prefix(60 - queue.count)
            }
        }
        return matches
    }

    private func countdown(in item: AXUIElement) -> (Int, Bool)? {
        for node in [item] + children(item).prefix(10) {
            for name in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
                guard let text = attribute(node, name) as? String else { continue }
                // Window labels start with the time. Menu labels can prefix the timer name.
                let value = ClockCountdown.seconds(in: text)
                    ?? text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).lazy
                        .compactMap { ClockCountdown.seconds(in: String($0)) }.first
                if let value {
                    return (value, text.localizedCaseInsensitiveContains("paused") || text.localizedCaseInsensitiveContains("dijeda"))
                }
            }
        }
        return nil
    }

    private func children(_ node: AXUIElement) -> [AXUIElement] {
        attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private func element(_ node: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(node, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
        return value
    }
}
