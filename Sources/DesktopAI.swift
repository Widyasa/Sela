import AppKit
@preconcurrency import ApplicationServices

actor DesktopAI {
    enum Observation { case running, idle, unavailable }
    enum Connection: Equatable { case permissionRequired, appClosed, lookingForComposer, monitoring }
    static let chatGPTBundleIDs = ["com.openai.chat", "com.openai.chatgpt", "com.openai.codex"]
    private let connectionChanged: @Sendable (Connection) -> Void
    private var connection = Connection.appClosed {
        didSet { if connection != oldValue { connectionChanged(connection) } }
    }

    // A composer turning idle only establishes that it stopped generating.
    static func terminalPhase(after observation: Observation) -> AIPhase? {
        observation == .running ? nil : .unknown
    }
    private final class Source {
        let root: AXUIElement
        let observer: AXObserver
        let provider: AIProvider
        var observedWindow: AXUIElement?
        var observedComposer: AXUIElement?
        var hasComposer = false
        var running = false
        var attempts = 0

        init(root: AXUIElement, observer: AXObserver, provider: AIProvider) {
            self.root = root
            self.observer = observer
            self.provider = provider
        }
    }

    private var sources: [pid_t: Source] = [:]
    private var scans: [pid_t: Task<Void, Never>] = [:]
    private let onEvent: @Sendable (HookEvent) -> Void

    init(onEvent: @escaping @Sendable (HookEvent) -> Void,
         connectionChanged: @escaping @Sendable (Connection) -> Void) {
        self.onEvent = onEvent
        self.connectionChanged = connectionChanged
    }

    func refresh() {
        guard AXIsProcessTrusted() else {
            for pid in Array(sources.keys) { remove(pid) }
            connection = .permissionRequired
            return
        }
        let chatGPTEnabled = UserDefaults.standard.bool(forKey: "chatGPTDesktopEnabled")
        let apps = NSWorkspace.shared.runningApplications.filter {
            guard let provider = Self.provider($0) else { return false }
            return provider != .chatgpt || chatGPTEnabled
        }
        for pid in sources.keys.filter({ pid in !apps.contains { $0.processIdentifier == pid } }) { remove(pid) }
        for app in apps {
            guard let provider = Self.provider(app) else { continue }
            let pid = app.processIdentifier
            if sources[pid] == nil { install(pid, provider: provider) }
            schedule(pid, after: .milliseconds(65))
        }
        updateConnection()
    }

    static func provider(_ app: NSRunningApplication) -> AIProvider? {
        if let id = app.bundleIdentifier, chatGPTBundleIDs.contains(id) { return .chatgpt }
        switch app.bundleIdentifier {
        case "com.anthropic.claudefordesktop", "com.anthropic.claude": return .claudeDesktop
        case "com.todesktop.230313mzl4w4u92", "com.cursor.Cursor": return .cursor
        default: return nil
        }
    }

    private func updateConnection() {
        let foundApp = NSWorkspace.shared.runningApplications.contains { Self.provider($0) == .chatgpt }
        if !foundApp {
            connection = .appClosed
        } else {
            connection = sources.values.contains { $0.provider == .chatgpt && $0.hasComposer }
                ? .monitoring : .lookingForComposer
        }
    }

    private func install(_ pid: pid_t, provider: AIProvider) {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.13)
        let callback: AXObserverCallback = { observer, element, _, context in
            guard let context else { return }
            var pid: pid_t = 0
            if AXUIElementGetPid(element, &pid) != .success { return }
            let desktop = Unmanaged<DesktopAI>.fromOpaque(context).takeUnretainedValue()
            let observedPID = pid
            Task { await desktop.schedule(observedPID, after: .milliseconds(320)) }
        }
        var observer: AXObserver?
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        sources[pid] = Source(root: root, observer: observer, provider: provider)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        watch(root, observer, [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
                              kAXWindowCreatedNotification, kAXLayoutChangedNotification, kAXFocusedUIElementChangedNotification])
    }

    private func remove(_ pid: pid_t) {
        scans.removeValue(forKey: pid)?.cancel()
        guard let source = sources.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(source.observer), .commonModes)
        if source.running { report(.unknown, source: source, pid: pid) }
    }

    private func watch(_ item: AXUIElement, _ observer: AXObserver, _ notifications: [String]) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in notifications { AXObserverAddNotification(observer, item, name as CFString, context) }
    }

    private func schedule(_ pid: pid_t, after delay: Duration) {
        guard sources[pid] != nil, scans[pid] == nil else { return }
        scans[pid] = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            await self?.scan(pid)
        }
    }

    private func scan(_ pid: pid_t) {
        scans[pid] = nil
        guard let source = sources[pid] else { return }
        defer {
            if source.provider == .chatgpt { updateConnection() }
        }
        guard let window = object(source.root, kAXFocusedWindowAttribute)
                ?? object(source.root, kAXMainWindowAttribute)
                ?? (value(source.root, kAXWindowsAttribute) as? [AXUIElement])?.first,
              value(window, kAXMinimizedAttribute) as? Bool != true else {
            update(.unavailable, source: source, pid: pid)
            return
        }
        if !(source.observedWindow.map { CFEqual($0, window) } ?? false) {
            if let previous = source.observedWindow {
                for name in Self.windowNotifications {
                    AXObserverRemoveNotification(source.observer, previous, name as CFString)
                }
            }
            watchComposer(nil, source: source)
            source.observedWindow = window
            watch(window, source.observer, Self.windowNotifications)
        }

        var stack = [window]
        var visited = 0
        var exhausted = false
        var foundComposer = false
        var composer: AXUIElement?
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(115))
        while let node = stack.popLast() {
            guard visited < 300, ContinuousClock.now < deadline else { exhausted = true; break }
            visited += 1
            guard let role = value(node, kAXRoleAttribute) as? String else { continue }
            if [kAXButtonRole, kAXMenuButtonRole, kAXCheckBoxRole].contains(role) {
                let labels = [kAXIdentifierAttribute, "AXDOMIdentifier", kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                    .compactMap { value(node, $0) as? String }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                if Self.isStopControl(labels) {
                    watchComposer(object(node, kAXParentAttribute), source: source)
                    update(.running, source: source, pid: pid)
                    return
                }
                if labels.contains(where: Self.isComposerControl) {
                    foundComposer = true
                    composer = object(node, kAXParentAttribute)
                }
            } else if role == kAXTextAreaRole {
                foundComposer = true
                if composer == nil { composer = object(node, kAXParentAttribute) }
            }
            if role != kAXStaticTextRole, role != kAXTextAreaRole, role != kAXTextFieldRole {
                if let children = value(node, kAXChildrenAttribute) as? [AXUIElement] { stack.append(contentsOf: children.suffix(80)) }
            }
        }
        if let composer { watchComposer(composer, source: source) }
        update(foundComposer && (!exhausted || !source.running) ? .idle : .unavailable, source: source, pid: pid)
    }

    private static let windowNotifications = [kAXLayoutChangedNotification, kAXCreatedNotification,
        kAXUIElementDestroyedNotification, kAXTitleChangedNotification, kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification]

    private func watchComposer(_ item: AXUIElement?, source: Source) {
        let notifications = [kAXLayoutChangedNotification, kAXCreatedNotification, kAXUIElementDestroyedNotification]
        if let current = source.observedComposer {
            if let item, CFEqual(current, item) { return }
            if !(source.observedWindow.map { CFEqual($0, current) } ?? false) {
                for name in notifications {
                    AXObserverRemoveNotification(source.observer, current, name as CFString)
                }
            }
        }
        source.observedComposer = item
        if let item { watch(item, source.observer, notifications) }
    }

    nonisolated static func isStopControl(_ labels: [String]) -> Bool {
        let known = ["stop generating", "stop generation", "stop streaming", "stop responding", "stop response",
                     "stop current response", "stop current task", "stop agent", "stop execution",
                     "stop-button", "stop-generating-button", "composer-stop-button", "stopbutton", "stop response button", "stop streaming response",
                     "hentikan pembuatan", "hentikan respons", "berhenti menghasilkan"]
        return labels.contains { label in known.contains(label) || known.contains { label.hasPrefix($0 + " (") } }
            || (labels.contains("composer-submit-button") && labels.contains("stop"))
    }

    private nonisolated static func isComposerControl(_ label: String) -> Bool {
        ["send", "send message", "send prompt", "send-button", "composer-send-button", "composer-submit-button",
         "sendbutton", "kirim", "kirim pesan"].contains(label)
    }

    private func update(_ state: Observation, source: Source, pid: pid_t) {
        source.hasComposer = state != .unavailable
        switch state {
        case .running:
            if !source.running { report(.running, source: source, pid: pid) }
            source.running = true
            source.attempts = 0
            schedule(pid, after: .seconds(1.5))
        case .idle:
            if source.running, let phase = Self.terminalPhase(after: state) { report(phase, source: source, pid: pid) }
            source.running = false
            source.attempts = 0
        case .unavailable:
            if source.running, source.attempts < 2 {
                source.attempts += 1
                schedule(pid, after: .seconds(1.5))
            } else if source.running {
                if let phase = Self.terminalPhase(after: state) { report(phase, source: source, pid: pid) }
                source.running = false
            }
        }
    }

    private func report(_ phase: AIPhase, source: Source, pid: pid_t) {
        onEvent(HookEvent(provider: source.provider, phase: phase, session: "desktop-\(pid)", sentAt: .now))
    }

    private func object(_ node: AXUIElement, _ name: String) -> AXUIElement? {
        guard let result = value(node, name), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(result, to: AXUIElement.self)
    }

    private func value(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, name as CFString, &result) == .success else { return nil }
        return result
    }
}
