import AppKit
import CoreText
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

        if let font = Bundle.main.url(forResource: "PlusJakartaSans", withExtension: "ttf", subdirectory: "Fonts") {
            CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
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
    private let teleprompter = Teleprompter()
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

        model.openTeleprompter = { [weak self] in self?.openTeleprompter() }
        let panel = NotchPanel(model: model)
        self.panel = panel

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.status = status
        let icon = LucideIcon.image(named: "sela")?.copy() as? NSImage
        icon?.isTemplate = true
        icon?.size = NSSize(width: 18, height: 18)
        icon?.accessibilityDescription = "Sela"
        status.button?.image = icon
        let menu = NSMenu()
        let show = NSMenuItem(title: "Open Sela", action: #selector(openPanel), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        let read = NSMenuItem(title: "Teleprompter…", action: #selector(openTeleprompter), keyEquivalent: "")
        read.target = self
        menu.addItem(read)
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

    @objc private func openTeleprompter() {
        model.collapse()
        teleprompter.open()
    }

    @objc private func openSettings() {
        model.showSettings = true
        panel?.open()
    }

    @objc private func reposition() {
        panel?.layoutPanel(animated: false)
        teleprompter.reposition()
    }

    func applicationWillTerminate(_ notification: Notification) {
        teleprompter.close()
        model.notes.save()
        model.stopCodexMonitoring()
    }

    @objc private func woke() {
        model.calendar.update()
        model.pomodoro.reconcile()
        model.refresh()
        reposition()
    }

    @objc private func spaceChanged() {
        model.collapse()
        if model.showInFullscreen { panel?.show() } else { panel?.layoutPanel(animated: false) }
    }
}

@MainActor
private final class HoverView<Content: View>: NSHostingView<Content> {
    var hoverChanged: ((Bool) -> Void)?
    var hoverRegion: (() -> NSRect?)?
    var dragChanged: ((Bool) -> Void)?
    var dropFiles: ((NSPasteboard) -> Bool)? {
        didSet {
            registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        }
    }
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
        if let region = hoverRegion?(), let window {
            updateHover(region.contains(window.convertPoint(toScreen: event.locationInWindow)))
        } else {
            updateHover(bounds.contains(convert(event.locationInWindow, from: nil)))
        }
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

private final class ShelfPanel: NSPanel {
    var onResignKey: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

@MainActor
final class NotchPanel: NSPanel {
    private let model: NotchModel
    private let activityPanel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
    private var hoverTask: Task<Void, Never>?
    private var targetFrame = NSRect.zero
    private var shrinkTask: Task<Void, Never>?
    private var activityTargetFrame: NSRect?
    private var floatingShelf: ShelfPanel?
    private var backdrop: NSPanel?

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
        // During a collapse the transparent canvas is larger than the active notch.
        hosting.hoverRegion = { [weak self] in self?.targetFrame }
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
        floatingShelf?.collectionBehavior = collectionBehavior
        backdrop?.collectionBehavior = collectionBehavior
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
        let moving = floatingShelf?.isVisible == true || shrinkTask != nil
        let closeDelay: Duration = moving ? .milliseconds(780) : .milliseconds(150)
        hoverTask = Task { [weak self] in
            do {
                try await Task.sleep(for: inside ? .milliseconds(35) : closeDelay)
            } catch { return }
            guard let self else { return }
            let pointer = NSEvent.mouseLocation
            if inside {
                guard targetFrame.contains(pointer) else { return }
                model.expand()
            } else if (isKeyWindow && firstResponder is NSTextView) ||
                        (floatingShelf?.isKeyWindow == true && floatingShelf?.firstResponder is NSTextView) {
                return
            } else if Self.shouldAutoCollapse(at: pointer, island: targetFrame,
                                             activities: activityPanel.isVisible ? activityPanel.frame : nil,
                                             shelf: floatingShelf?.isVisible == true ? floatingShelf?.frame : nil,
                                             pinned: model.pinned) {
                model.collapse()
            }
        }
    }

    static func shouldAutoCollapse(at pointer: NSPoint, island: NSRect, activities: NSRect?,
                                   shelf: NSRect? = nil, pinned: Bool) -> Bool {
        !pinned && !island.contains(pointer) && activities?.contains(pointer) != true && shelf?.contains(pointer) != true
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
        let expandedSize = model.layout.expandedSize(for: model.showSettings ? .dashboard : model.tab,
                                                      topInset: height, available: screen.visibleFrame.size)
        if model.topInset != height { model.topInset = height }
        if model.notchWidth != centerWidth { model.notchWidth = centerWidth }
        if model.expandedSize != expandedSize { model.expandedSize = expandedSize }
        let compactLayout = model.compactLayout
        let size = model.expanded ? expandedSize : NSSize(width: compactLayout.width, height: height)
        let leftOffset = model.expanded ? size.width / 2 : centerWidth / 2 + compactLayout.leftWingWidth
        let island = NSRect(x: midpoint - leftOffset, y: screen.frame.maxY - size.height,
                            width: size.width, height: size.height)
        let rect = island.insetBy(dx: -NotchOutline.shoulderWidth(for: size.height), dy: 0)
        let animate = animated && isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if model.opensTodoComposer, model.expanded { makeKey() }
        layoutBackdrop(on: screen, animated: animate)
        layoutFloatingShelf(on: screen, animated: animate)
        if !animated { activityTargetFrame = nil }
        guard targetFrame != rect || (!animated && frame != rect) else {
            layoutActivities(along: island, height: height, animated: false)
            return
        }
        targetFrame = rect
        let duration = NotchOutline.duration(expanded: model.expanded)
        shrinkTask?.cancel()
        shrinkTask = nil
        // Keep one stable canvas while SwiftUI animates the silhouette, then release the unused hit area.
        if animate, frame.contains(rect), frame != rect {
            shrinkTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(duration + 0.04)) } catch { return }
                guard let self else { return }
                setFrame(rect, display: true)
                shrinkTask = nil
            }
        } else {
            setFrame(rect, display: false)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = model.expanded ? CAMediaTimingFunction(controlPoints: 0.24, 0.68, 0.32, 1)
                                                    : CAMediaTimingFunction(name: .easeInEaseOut)
            layoutActivities(along: island, height: height, animated: animate)
        }
    }

    private func show(_ panel: NSPanel?, visible: Bool, animated: Bool) {
        guard let panel else { return }
        let opacity: CGFloat = visible ? 1 : 0
        guard panel.isVisible != visible || panel.alphaValue != opacity else { return }
        if visible, !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.16 : 0
            panel.animator().alphaValue = opacity
        } completionHandler: {
            Task { @MainActor in
                if !visible, panel.alphaValue == 0 { panel.orderOut(nil) }
            }
        }
    }

    private func layoutBackdrop(on screen: NSScreen, animated: Bool) {
        guard model.expanded else {
            show(backdrop, visible: false, animated: animated)
            return
        }
        if backdrop == nil {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = "Sela Backdrop"
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
            panel.isOpaque = false
            panel.backgroundColor = NSColor.black.withAlphaComponent(0.34)
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = collectionBehavior
            backdrop = panel
        }
        guard let backdrop else { return }
        if backdrop.frame != screen.frame { backdrop.setFrame(screen.frame, display: true) }
        show(backdrop, visible: true, animated: animated)
    }

    private func layoutFloatingShelf(on screen: NSScreen, animated: Bool) {
        guard model.expanded, !model.shelfWidgets.isEmpty else {
            show(floatingShelf, visible: false, animated: animated)
            return
        }
        let panel: ShelfPanel
        if let floatingShelf {
            panel = floatingShelf
        } else {
            panel = ShelfPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "Sela Shelf"
            panel.onResignKey = { [weak self] in
                guard let self, !model.shelfWidgets.isEmpty else { return }
                hoverChanged(false)
            }
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.isMovable = false
            panel.hasShadow = false
            panel.level = .statusBar
            panel.collectionBehavior = collectionBehavior
            let hosting = HoverView(rootView: FloatingShelfView(model: model))
            hosting.sizingOptions = []
            hosting.hoverChanged = { [weak self] inside in self?.hoverChanged(inside) }
            hosting.dragChanged = { [weak self, weak panel] dragging in
                guard let self else { return }
                model.draggingFiles = dragging
                hoverChanged(dragging || panel?.frame.contains(NSEvent.mouseLocation) == true)
            }
            hosting.dropFiles = { [weak model] pasteboard in
                guard let model, model.shelfWidgets.contains(.files) else { return false }
                return model.shelf.accept(pasteboard)
            }
            panel.contentView = hosting
            floatingShelf = panel
        }
        let bounds = screen.visibleFrame
        let width = bounds.width - 40
        let height = min(260, max(178, bounds.height * 0.235))
        let target = NSRect(x: bounds.midX - width / 2, y: bounds.minY + 12, width: width, height: height)
        if panel.frame != target { panel.setFrame(target, display: true) }
        show(panel, visible: true, animated: animated)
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
