import AppKit
import Carbon
import Combine
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Teleprompter: ObservableObject {
    private static let draftKey = "teleprompterDraft"
    private static let speedKey = "teleprompterSpeed"
    private static let positionKey = "teleprompterPosition"
    private static let appearanceKey = "teleprompterAppearance"

    struct Appearance: Codable {
        var opacity = 1.0
        var width = 600.0
        var height = 250.0
        var textSize = 28.0
    }

    private struct Position: Codable {
        let display: UInt32
        let left: CGFloat
        let top: CGFloat
    }
    private let defaults: UserDefaults
    private var anchor: NSPanel?
    private var panel: TeleprompterPanel?
    private var shortcut: EventHotKeyRef?
    private var shortcutHandler: EventHandlerRef?
    private var maxOffset: CGFloat?
    private var previousTick: TimeInterval?
    private var position: Position?
    private var filePicker: NSOpenPanel?

    @Published var draft: String {
        didSet { if draft != oldValue { defaults.set(draft, forKey: Self.draftKey) } }
    }
    @Published var speed: Double {
        didSet { if speed != oldValue { defaults.set(speed, forKey: Self.speedKey) } }
    }
    @Published var appearance: Appearance {
        didSet {
            if let data = try? JSONEncoder().encode(appearance) {
                defaults.set(data, forKey: Self.appearanceKey)
            }
            if oldValue.width != appearance.width || oldValue.height != appearance.height { reposition() }
        }
    }
    @Published private(set) var isReading = false
    @Published private(set) var isPlaying = false
    @Published private(set) var offset: CGFloat = 0
    @Published private(set) var shortcutActive = false
    @Published private(set) var importError: String?
    @Published private(set) var showsAppearance = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        draft = defaults.string(forKey: Self.draftKey) ?? ""
        appearance = defaults.data(forKey: Self.appearanceKey)
            .flatMap { try? JSONDecoder().decode(Appearance.self, from: $0) } ?? Appearance()
        if let data = defaults.data(forKey: Self.positionKey) {
            position = try? JSONDecoder().decode(Position.self, from: data)
        }
        let savedSpeed = defaults.object(forKey: Self.speedKey) as? Double ?? 40
        speed = savedSpeed.isFinite ? min(120, max(10, savedSpeed)) : 40
    }

    var hasDraft: Bool { draft.contains { !$0.isWhitespace } }

    func open() {
        if panel == nil { makePanel() }
        guard let anchor, let panel else { return }
        reposition()
        // Set the exclusion before placing the content-bearing child on screen.
        anchor.orderFrontRegardless()
        if panel.parent == nil { anchor.addChildWindow(panel, ordered: .above) }
        panel.orderFrontRegardless()
        if !isReading { panel.makeKey() }
    }

    func close() {
        showsAppearance = false
        filePicker?.cancel(nil)
        importError = nil
        edit()
        if let panel {
            anchor?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        anchor?.orderOut(nil)
    }

    func toggleAppearance() { showsAppearance.toggle() }

    func reposition() {
        let savedScreen = position.flatMap { saved in
            NSScreen.screens.first { displayID($0) == saved.display }
        }
        guard let screen = savedScreen ?? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.main else { return }
        let size = panelSize(on: screen)
        let bounds = screen.visibleFrame
        if savedScreen != nil, let position {
            let origin = CGPoint(x: bounds.minX + position.left * bounds.width,
                                 y: bounds.maxY - position.top * bounds.height - size.height)
            placePanel(at: origin, size: size, on: screen)
        } else {
            let x: CGFloat
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                x = (left.maxX + right.minX) / 2
            } else {
                x = screen.frame.midX
            }
            let top = min(bounds.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - 12
            placePanel(at: CGPoint(x: x - size.width / 2, y: top - size.height), size: size, on: screen)
        }
    }

    func movePanel(to origin: CGPoint, pointer: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? panel?.screen else { return }
        let size = panelSize(on: screen)
        // Move the child directly during the drag. Moving its parent also moves the child.
        let heightChange = size.height - (panel?.frame.height ?? size.height)
        placePanel(at: CGPoint(x: origin.x, y: origin.y - heightChange), size: size, on: screen,
                   moveAnchor: false)
    }

    func savePosition() {
        guard let panel, let screen = panel.screen else { return }
        let bounds = screen.visibleFrame
        let position = Position(display: displayID(screen),
                                left: (panel.frame.minX - bounds.minX) / bounds.width,
                                top: (bounds.maxY - panel.frame.maxY) / bounds.height)
        self.position = position
        if let data = try? JSONEncoder().encode(position) { defaults.set(data, forKey: Self.positionKey) }
        let frame = panel.frame
        anchor?.setFrameOrigin(frame.origin)
        panel.setFrame(frame, display: true)
    }

    private func placePanel(at origin: CGPoint, size: CGSize, on screen: NSScreen, moveAnchor: Bool = true) {
        guard let anchor, let panel else { return }
        let bounds = screen.visibleFrame
        let x = min(max(origin.x, bounds.minX), bounds.maxX - size.width)
        let y = min(max(origin.y, bounds.minY), bounds.maxY - size.height)
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        if moveAnchor { anchor.setFrameOrigin(frame.origin) }
        panel.setFrame(frame, display: panel.isVisible)
    }

    private func panelSize(on screen: NSScreen) -> CGSize {
        CGSize(width: min(appearance.width, screen.visibleFrame.width - 32),
               height: min(appearance.height + (isReading ? 0 : 85), screen.visibleFrame.height * 0.85))
    }

    private func displayID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    func chooseScript() {
        guard let panel, filePicker == nil else { return }
        let picker = NSOpenPanel()
        picker.title = "Import Script"
        picker.prompt = draft.isEmpty ? "Import" : "Replace Draft"
        if !draft.isEmpty { picker.message = "The selected .txt file will replace the current draft." }
        picker.allowedContentTypes = [.plainText]
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        filePicker = picker
        picker.beginSheetModal(for: panel) { [weak self, weak picker] response in
            guard let self else { return }
            let url = response == .OK ? picker?.url : nil
            self.filePicker = nil
            if let url { self.importScript(from: url) }
        }
    }

    @discardableResult
    func importScript(from url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "txt" else {
            importError = "Choose a .txt file."
            return false
        }
        do {
            var encoding = String.Encoding.utf8
            let text = try String(contentsOf: url, usedEncoding: &encoding)
            guard text.contains(where: { !$0.isWhitespace }) else {
                importError = "This file is empty."
                return false
            }
            draft = text
            importError = nil
            return true
        } catch {
            importError = "Couldn’t read this text file."
            return false
        }
    }

    func startReading() {
        guard hasDraft else { return }
        reset()
        maxOffset = nil
        isReading = true
        isPlaying = true
        reposition()
        panel?.resignKey()
        registerShortcut()
    }

    func edit() {
        isReading = false
        isPlaying = false
        reset()
        maxOffset = nil
        unregisterShortcut()
        reposition()
    }

    func togglePlayback() {
        guard isReading, maxOffset != 0 else { return }
        if !isPlaying, offset == maxOffset { reset() }
        isPlaying.toggle()
        previousTick = nil
    }

    func reset() {
        offset = 0
        previousTick = nil
    }

    func setScrollLimit(_ limit: CGFloat) {
        maxOffset = limit
        if offset >= limit {
            offset = limit
            if limit == 0 { isPlaying = false }
        }
    }

    func tick() {
        guard isPlaying, let maxOffset else { return }
        let now = ProcessInfo.processInfo.systemUptime
        defer { previousTick = now }
        guard let previousTick else { return }
        offset = min(maxOffset, offset + min(now - previousTick, 0.1) * speed)
        if offset >= maxOffset { isPlaying = false }
    }

    private func makePanel() {
        let anchor = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configure(anchor, level: 1)
        anchor.ignoresMouseEvents = true

        let child = TeleprompterPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        configure(child, level: 2)
        // Keep the editor and reader in the excluded child window.
        child.sharingType = .none
        child.becomesKeyOnlyIfNeeded = true
        let hosting = TeleprompterHostingView(rootView: TeleprompterView(model: self))
        hosting.sizingOptions = []
        child.contentView = hosting
        self.anchor = anchor
        panel = child
    }

    private func configure(_ panel: NSPanel, level: Int) {
        panel.title = "Sela Teleprompter"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + level)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
    }

    private func registerShortcut() {
        guard shortcut == nil, let target = GetApplicationEventTarget() else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size,
                                    nil, &id) == noErr, id.signature == 0x53454C41, id.id == 1 else {
                return OSStatus(eventNotHandledErr)
            }
            MainActor.assumeIsolated {
                Unmanaged<Teleprompter>.fromOpaque(context).takeUnretainedValue().togglePlayback()
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &shortcutHandler)
        guard installed == noErr else { return }

        let id = EventHotKeyID(signature: 0x53454C41, id: 1)
        if RegisterEventHotKey(UInt32(kVK_ANSI_P), UInt32(controlKey | shiftKey),
                               id, target, 0, &shortcut) == noErr {
            shortcutActive = true
        } else {
            unregisterShortcut()
        }
    }

    private func unregisterShortcut() {
        if let shortcut { UnregisterEventHotKey(shortcut) }
        if let shortcutHandler { RemoveEventHandler(shortcutHandler) }
        shortcut = nil
        shortcutHandler = nil
        shortcutActive = false
    }
}

private final class TeleprompterPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct TeleprompterView: View {
    @ObservedObject var model: Teleprompter
    @FocusState private var editing: Bool
    private let tint = NotchFeature.teleprompter.accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 23)
        VStack(alignment: .leading, spacing: 9) {
            TeleprompterTitleBar(move: model.movePanel, save: model.savePosition,
                                 settings: model.toggleAppearance, close: model.close,
                                 showsSettings: model.showsAppearance)
                .frame(height: 42)

            if model.showsAppearance {
                appearanceSettings
            } else if model.isReading {
                TeleprompterReader(model: model)
                readingControls
            } else {
                editor
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background(Color(white: 0.018).opacity(model.appearance.opacity), in: shape)
        .glassRim(shape, tint: tint, intensity: 0.82)
        .preferredColorScheme(.dark)
        .onAppear { editing = !model.isReading }
    }

    private var readingControls: some View {
        HStack(spacing: 7) {
            Button(action: model.togglePlayback) {
                HStack(spacing: 5) {
                    FigCraftIcon(name: model.isPlaying ? "pause" : "play", size: 10)
                    Text(model.isPlaying ? "Pause" : "Resume")
                }
                .fixedSize()
            }
            .buttonStyle(GlassAction(tint: tint, prominent: true))
            .help(model.shortcutActive ? "Control–Shift–P" : "Pause or resume")

            Button(action: model.reset) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 28, height: 28)
                    .glassControl(tint: .white, prominent: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reset scroll")
            .help("Go back to the beginning")

            Spacer(minLength: 4)
            speedControl
            Button("Edit") {
                model.edit()
                editing = true
            }
            .buttonStyle(GlassAction())
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(.white.opacity(0.04), in: Capsule())
        .glassRim(Capsule(), tint: .white, intensity: 0.48)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            let shape = RoundedRectangle(cornerRadius: 17)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.draft)
                    .font(editorialFont(15, relativeTo: .body))
                    .scrollContentBackground(.hidden)
                    .focused($editing)
                    .accessibilityLabel("Script")
                if model.draft.isEmpty {
                    Text("Paste your script")
                        .font(editorialFont(15, relativeTo: .body))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(12)
            .background(.white.opacity(0.055), in: shape)
            .glassRim(shape, tint: tint, intensity: 0.64)

            HStack(spacing: 9) {
                Button(action: model.chooseScript) {
                    HStack(spacing: 5) {
                        FigCraftIcon(name: "files", size: 12)
                        Text("Import .txt")
                    }
                }
                .buttonStyle(GlassAction())
                Text(model.importError ?? "Draft saved on this Mac")
                    .font(editorialFont(11, relativeTo: .caption))
                    .foregroundStyle(model.importError == nil ? Color.secondary : Color.red)
                Spacer(minLength: 3)
                Button("Start reading") {
                    editing = false
                    model.startReading()
                }
                .buttonStyle(GlassAction(tint: tint, prominent: true))
                .disabled(!model.hasDraft)
            }
        }
    }

    private var speedControl: some View {
        VStack(spacing: 1) {
            HStack {
                Text("Speed").foregroundStyle(.secondary)
                Spacer(minLength: 5)
                Text("\(Int(model.speed)) pt/s").monospacedDigit().foregroundStyle(tint)
            }
            .font(editorialFont(10, relativeTo: .caption2))
            .accessibilityHidden(true)
            Slider(value: $model.speed, in: 10...120) { Text("Scroll speed") }
                .labelsHidden()
                .controlSize(.mini)
                .tint(tint)
                .accessibilityValue("\(Int(model.speed)) points per second")
        }
        .frame(width: 116)
    }

    private var appearanceSettings: some View {
        let shape = RoundedRectangle(cornerRadius: 19)
        return ScrollView {
            VStack(spacing: 7) {
                appearanceSlider("Background opacity", value: $model.appearance.opacity,
                                 range: 0.15...1, display: "\(Int((model.appearance.opacity * 100).rounded()))%")
                Divider()
                appearanceSlider("Panel width", value: $model.appearance.width,
                                 range: 400...960, display: "\(Int(model.appearance.width)) pt")
                appearanceSlider("Panel height", value: $model.appearance.height,
                                 range: 220...550, display: "\(Int(model.appearance.height)) pt")
                Divider()
                appearanceSlider("Text size", value: $model.appearance.textSize,
                                 range: 18...60, display: "\(Int(model.appearance.textSize)) pt")
            }
            .padding(12)
        }
        .background(.white.opacity(0.05), in: shape)
        .glassRim(shape, tint: tint, intensity: 0.72)
    }

    private func appearanceSlider(_ title: String, value: Binding<Double>,
                                  range: ClosedRange<Double>, display: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(editorialFont(12, relativeTo: .callout))
                .frame(width: 122, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: value, in: range) { Text(title) }
                .labelsHidden()
                .controlSize(.small)
                .tint(tint)
                .accessibilityValue(display)
            Text(display)
                .font(editorialFont(11, relativeTo: .caption).monospacedDigit())
                .foregroundStyle(tint)
                .frame(width: 47, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 22)
    }
}

private final class TeleprompterHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct TeleprompterTitleBar: NSViewRepresentable {
    let move: (CGPoint, CGPoint) -> Void
    let save: () -> Void
    let settings: () -> Void
    let close: () -> Void
    let showsSettings: Bool

    func makeNSView(context: Context) -> Bar { Bar() }

    func updateNSView(_ bar: Bar, context: Context) {
        bar.move = move
        bar.save = save
        bar.settings = settings
        bar.close = close
        bar.showSettings(showsSettings)
    }

    final class Bar: NSView {
        var move: ((CGPoint, CGPoint) -> Void)?
        var save: (() -> Void)?
        var settings: (() -> Void)?
        var close: (() -> Void)?
        private var grabOffset: CGPoint?
        private var dragged = false

        let settingsButton = FirstClickButton(symbol: "slider.horizontal.3", title: "Teleprompter settings")
        private let closeButton = FirstClickButton(symbol: "xmark", title: "Close Teleprompter")
        private let titleLabel = NSTextField(labelWithString: "Teleprompter")
        private let dragIcon = NSImageView()
        private let tint = NSColor(NotchFeature.teleprompter.accent)

        init() {
            super.init(frame: .zero)
            titleLabel.font = NSFont(name: "PlusJakartaSans-Regular_Bold", size: 18)
                ?? .systemFont(ofSize: 18, weight: .semibold)
            titleLabel.textColor = .white
            titleLabel.toolTip = "Drag to move"
            let icon = FigCraftIcon.image(named: "teleprompter")?.copy() as? NSImage
            icon?.isTemplate = true
            dragIcon.image = icon ?? NSImage(systemSymbolName: "text.rectangle", accessibilityDescription: nil)
            dragIcon.imageScaling = .scaleProportionallyDown
            dragIcon.contentTintColor = tint
            dragIcon.setAccessibilityElement(false)
            settingsButton.target = self
            settingsButton.action = #selector(openSettings)
            closeButton.target = self
            closeButton.action = #selector(closePanel)
            for view in [dragIcon, titleLabel, settingsButton, closeButton] {
                addSubview(view)
                view.translatesAutoresizingMaskIntoConstraints = false
            }
            NSLayoutConstraint.activate([
                dragIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                dragIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
                dragIcon.widthAnchor.constraint(equalToConstant: 19),
                dragIcon.heightAnchor.constraint(equalToConstant: 19),
                titleLabel.leadingAnchor.constraint(equalTo: dragIcon.trailingAnchor, constant: 8),
                titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
                settingsButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6),
                settingsButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                settingsButton.widthAnchor.constraint(equalToConstant: 38),
                settingsButton.heightAnchor.constraint(equalToConstant: 38),
                closeButton.trailingAnchor.constraint(equalTo: trailingAnchor),
                closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                closeButton.widthAnchor.constraint(equalToConstant: 38),
                closeButton.heightAnchor.constraint(equalToConstant: 38)
            ])
        }

        required init?(coder: NSCoder) { fatalError("Use init()") }

        func showSettings(_ visible: Bool) {
            titleLabel.stringValue = visible ? "Appearance" : "Teleprompter"
            settingsButton.setTint(visible ? tint : .white, selected: visible)
        }

        @objc private func openSettings() { settings?() }
        @objc private func closePanel() { close?() }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let hit = super.hitTest(point) else { return nil }
            return hit === settingsButton || hit === closeButton ? hit : self
        }

        override func resetCursorRects() {
            var area = bounds
            area.size.width = max(0, settingsButton.frame.minX)
            addCursorRect(area, cursor: .openHand)
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            grabOffset = CGPoint(x: pointer.x - window.frame.minX, y: pointer.y - window.frame.maxY)
            dragged = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let grabOffset else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            let origin = CGPoint(x: pointer.x - grabOffset.x, y: pointer.y - grabOffset.y - window.frame.height)
            move?(origin, pointer)
            dragged = true
        }

        override func mouseUp(with event: NSEvent) {
            if dragged { save?() }
            grabOffset = nil
            dragged = false
        }
    }
}

private final class FirstClickButton: NSButton {
    private let rim = CAGradientLayer()

    init(symbol: String, title: String) {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        imagePosition = .imageOnly
        bezelStyle = .regularSquare
        isBordered = false
        wantsLayer = true
        rim.startPoint = CGPoint(x: 0, y: 1)
        rim.endPoint = CGPoint(x: 1, y: 0)
        rim.borderWidth = 0.75
        layer?.insertSublayer(rim, at: 0)
        setTint(.white, selected: false)
        toolTip = title
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("Use init(symbol:title:)") }

    override func layout() {
        super.layout()
        let diameter = min(33, min(bounds.width, bounds.height))
        rim.frame = CGRect(x: bounds.midX - diameter / 2, y: bounds.midY - diameter / 2,
                           width: diameter, height: diameter)
        rim.cornerRadius = diameter / 2
    }

    func setTint(_ color: NSColor, selected: Bool) {
        contentTintColor = color
        rim.colors = [color.withAlphaComponent(selected ? 0.25 : 0.095).cgColor,
                      NSColor.white.withAlphaComponent(0.035).cgColor]
        rim.borderColor = NSColor.white.withAlphaComponent(selected ? 0.32 : 0.19).cgColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct TeleprompterReader: View {
    @ObservedObject var model: Teleprompter
    private let timer = Timer.publish(every: 1.0 / 60, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { viewport in
            let viewportHeight = viewport.size.height
            Color.clear
                .overlay(alignment: .topLeading) {
                    Text(model.draft)
                        .font(editorialFont(model.appearance.textSize, relativeTo: .headline))
                        .lineSpacing(7)
                        .frame(width: viewport.size.width, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            max(0, geometry.size.height - viewportHeight + 18)
                        } action: { model.setScrollLimit($0) }
                        .offset(y: -model.offset)
                }
                .clipped()
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0),
                                           .init(color: .white, location: 0.055),
                                           .init(color: .white, location: 0.94),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .padding(.horizontal, 4)
        .onReceive(timer) { _ in model.tick() }
    }
}
