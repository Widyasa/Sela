import AppKit
import QuartzCore
import SwiftUI

@main
struct Sela {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "hook" {
            exit(ActivityBridge.forward(Array(arguments.dropFirst())))
        }
        if arguments.first == "chrome-host" || arguments.first?.hasPrefix("chrome-extension://") == true {
            ChromeMusicBridge.runHost()
            return
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = NotchDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class NotchDelegate: NSObject, NSApplicationDelegate {
    private let model = NotchModel()
    private var panel: NotchPanel?
    private var status: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let editMenu = NSMenu(title: "Edit")
        for (title, action, key) in [
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")
        ] {
            editMenu.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        let edit = mainMenu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "")
        edit.submenu = editMenu
        NSApplication.shared.mainMenu = mainMenu

        let panel = NotchPanel(model: model)
        self.panel = panel

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.status = status
        status.button?.image = NSImage(systemSymbolName: "capsule.tophalf.filled", accessibilityDescription: "Sela")
        let menu = NSMenu()
        let show = NSMenuItem(title: "Open Sela", action: #selector(openPanel), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Sela", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApplication.shared
        menu.addItem(quit)
        status.menu = menu

        NotificationCenter.default.addObserver(
            self, selector: #selector(reposition),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(woke),
            name: NSWorkspace.didWakeNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )

        panel.show()
        model.loginItem.configureOnLaunch()
        if CommandLine.arguments.contains("--show") || !UserDefaults.standard.bool(forKey: "didShowPanelV2") {
            UserDefaults.standard.set(true, forKey: "didShowPanelV2")
            panel.open()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel?.open()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.loginItem.refresh()
        if model.expanded, !model.showSettings,
           model.tab == .calendar || (model.tab == .dashboard && model.visibleWidgets.contains(.calendar)) {
            model.calendar.update()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { model.handleClockCallback(url) }
    }

    @objc private func openPanel() { panel?.open() }

    @objc private func openSettings() {
        model.showSettings = true
        panel?.open()
    }

    @objc private func reposition() { panel?.layoutPanel(animated: false) }

    func applicationWillTerminate(_ notification: Notification) {
        model.notes.save()
        model.stopCodexMonitoring()
    }

    @objc private func woke() {
        model.pomodoro.reconcile()
        model.refresh()
        panel?.layoutPanel(animated: false)
    }

    @objc private func spaceChanged() {
        model.collapse()
        if model.showInFullscreen { panel?.show() } else { panel?.layoutPanel(animated: false) }
    }
}

@MainActor
private final class HoverView<Content: View>: NSHostingView<Content> {
    var hoverChanged: ((Bool) -> Void)?
    var dragChanged: ((Bool) -> Void)?
    var dropFiles: ((NSPasteboard) -> Bool)?
    private var inside = false

    required init(rootView: Content) {
        super.init(rootView: rootView)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
            owner: self, userInfo: nil
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(rootView:)") }

    private func updateHover(_ event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        updateHover(bounds.contains(location))
    }

    private func updateHover(_ newValue: Bool) {
        guard inside != newValue else { return }
        inside = newValue
        hoverChanged?(newValue)
    }

    override func mouseEntered(with event: NSEvent) { updateHover(event) }
    override func mouseMoved(with event: NSEvent) { updateHover(event) }
    override func mouseExited(with event: NSEvent) { updateHover(false) }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dragChanged?(true)
        return sender.draggingSourceOperationMask.contains(.copy) ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dragChanged?(false) }
    override func draggingEnded(_ sender: any NSDraggingInfo) { dragChanged?(false) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { dragChanged?(false) }
        return dropFiles?(sender.draggingPasteboard) ?? false
    }
}

@MainActor
final class NotchPanel: NSPanel {
    private let model: NotchModel
    private let activityPanel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
    private var hoverTask: Task<Void, Never>?
    private var targetFrame = NSRect.zero
    private var activityTargetFrame: NSRect?

    init(model: NotchModel) {
        self.model = model
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        title = "Sela"
        isOpaque = false
        backgroundColor = .clear
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        becomesKeyOnlyIfNeeded = false
        acceptsMouseMovedEvents = true
        level = .statusBar
        hasShadow = false

        activityPanel.title = "Sela Activities"
        activityPanel.isOpaque = false
        activityPanel.backgroundColor = .clear
        activityPanel.isFloatingPanel = true
        activityPanel.hidesOnDeactivate = false
        activityPanel.isReleasedWhenClosed = false
        activityPanel.isMovable = false
        activityPanel.level = .statusBar
        activityPanel.hasShadow = false
        let activities = HoverView(rootView: ActivityButtons(model: model))
        activities.sizingOptions = []
        activities.hoverChanged = { [weak self] inside in
            if inside { self?.hoverTask?.cancel() }
            else if let self, !frame.contains(NSEvent.mouseLocation) { hoverChanged(false) }
        }
        activityPanel.contentView = activities
        applyFullscreenPreference()

        let hosting = HoverView(rootView: NotchView(model: model))
        hosting.sizingOptions = []
        hosting.registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        hosting.hoverChanged = { [weak self] inside in self?.hoverChanged(inside) }
        hosting.dragChanged = { [weak self] dragging in self?.dragChanged(dragging) }
        hosting.dropFiles = { [weak model] pasteboard in model?.shelf.accept(pasteboard) ?? false }
        contentView = hosting
        model.geometryChanged = { [weak self] in self?.layoutPanel() }
        model.fullscreenChanged = { [weak self] in self?.applyFullscreenPreference() }
    }

    override var canBecomeKey: Bool { model.expanded }
    override var canBecomeMain: Bool { false }

    func show() {
        layoutPanel(animated: false)
        orderFrontRegardless()
        if !model.alternateActivities.isEmpty { activityPanel.orderFrontRegardless() }
    }

    func open() {
        hoverTask?.cancel()
        model.expand(pinned: !frame.contains(NSEvent.mouseLocation))
        orderFrontRegardless()
    }

    private func applyFullscreenPreference() {
        if model.showInFullscreen {
            if #available(macOS 15.0, *) {
                collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .ignoresCycle]
            } else {
                collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            }
        } else {
            collectionBehavior = [.canJoinAllSpaces, .fullScreenNone, .ignoresCycle]
        }
        activityPanel.collectionBehavior = collectionBehavior
    }

    private func dragChanged(_ dragging: Bool) {
        model.draggingFiles = dragging
        if dragging {
            hoverTask?.cancel()
            model.showSettings = false
            model.choose(.files)
            model.expand()
        } else {
            hoverChanged(frame.contains(NSEvent.mouseLocation))
        }
    }

    private func hoverChanged(_ inside: Bool) {
        hoverTask?.cancel()
        if inside, model.expanded { model.unpin() }
        guard !model.draggingFiles, inside != model.expanded else { return }
        hoverTask = Task { [weak self] in
            do {
                try await Task.sleep(for: inside ? .milliseconds(35) : .milliseconds(150))
            } catch { return }
            guard let self else { return }
            let pointer = NSEvent.mouseLocation
            if inside {
                guard frame.contains(pointer) else { return }
                model.expand()
            } else if Self.shouldAutoCollapse(at: pointer, island: frame,
                                             activities: activityPanel.isVisible ? activityPanel.frame : nil,
                                             pinned: model.pinned) {
                model.collapse()
            }
        }
    }

    static func shouldAutoCollapse(at pointer: NSPoint, island: NSRect, activities: NSRect?, pinned: Bool) -> Bool {
        !pinned && !island.contains(pointer) && activities?.contains(pointer) != true
    }

    override func resignKey() {
        super.resignKey()
        if !frame.contains(NSEvent.mouseLocation) { hoverChanged(false) }
    }

    func layoutPanel(animated: Bool = true) {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.main else { return }
        let physicalWidth: CGFloat
        let midpoint: CGFloat
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            physicalWidth = max(0, right.minX - left.maxX)
            midpoint = (right.minX + left.maxX) / 2
        } else {
            physicalWidth = 0
            midpoint = screen.frame.midX
        }
        let menuHeight = screen.frame.maxY - screen.visibleFrame.maxY
        let height = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : max(24, menuHeight)
        let centerWidth = physicalWidth > 0 ? physicalWidth + 12 : 112
        // Keep the bottom tab bar under the pointer when switching tabs.
        let expandedSize = NSSize(width: min(704, screen.frame.width - 32),
                                  height: min(height + 390, screen.visibleFrame.height * 0.64))
        if model.topInset != height { model.topInset = height }
        if model.notchWidth != centerWidth { model.notchWidth = centerWidth }
        if model.expandedSize != expandedSize { model.expandedSize = expandedSize }
        let size = model.expanded ? expandedSize : NSSize(width: model.compactLayout.width, height: height)
        let rect = NSRect(x: midpoint - size.width / 2, y: screen.frame.maxY - size.height,
                          width: size.width, height: size.height)
        if !animated { activityTargetFrame = nil }
        guard targetFrame != rect || (!animated && frame != rect) else {
            layoutActivities(along: rect, height: height, animated: false)
            return
        }
        targetFrame = rect
        if animated, isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = model.expanded ? 0.18 : 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().setFrame(rect, display: true)
                layoutActivities(along: rect, height: height, animated: true)
            }
        } else {
            setFrame(rect, display: true)
            layoutActivities(along: rect, height: height, animated: false)
        }
    }

    private func layoutActivities(along island: NSRect, height: CGFloat, animated: Bool) {
        let count = model.alternateActivities.count
        guard count > 0 else {
            activityTargetFrame = nil
            if activityPanel.isVisible { activityPanel.orderOut(nil) }
            return
        }
        let rect = ActivityButtons.frame(for: count, along: island, height: height, onLeft: model.iconsOnLeft)
        if activityTargetFrame != rect {
            activityTargetFrame = rect
            if animated, activityPanel.isVisible {
                activityPanel.animator().setFrame(rect, display: true)
            } else {
                activityPanel.setFrame(rect, display: true)
            }
        }
        if isVisible, !activityPanel.isVisible { activityPanel.orderFrontRegardless() }
    }
}
