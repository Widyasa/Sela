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
        status.button?.image = NSImage(systemSymbolName: "capsule.tophalf.filled", accessibilityDescription: "Sela")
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
    private var floatingShelf: NSPanel?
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
        hoverTask = Task { [weak self] in
            do {
                let closeDelay: Duration = self?.floatingShelf?.isVisible == true ? .milliseconds(780) : .milliseconds(150)
                try await Task.sleep(for: inside ? .milliseconds(35) : closeDelay)
            } catch { return }
            guard let self else { return }
            let pointer = NSEvent.mouseLocation
            if inside {
                guard frame.contains(pointer) else { return }
                model.expand()
            } else if Self.shouldAutoCollapse(at: pointer, island: frame,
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
        // Keep the bottom tab bar under the pointer when switching tabs.
        let floating = model.layout == .floating
        let expandedSize = NSSize(width: min(floating ? 560 : 764, screen.frame.width - 32),
                                  height: min(height + (floating ? 295 : 442), screen.visibleFrame.height * 0.69))
        if model.topInset != height { model.topInset = height }
        if model.notchWidth != centerWidth { model.notchWidth = centerWidth }
        if model.expandedSize != expandedSize { model.expandedSize = expandedSize }
        let compactLayout = model.compactLayout
        let size = model.expanded ? expandedSize : NSSize(width: compactLayout.width, height: height)
        let leftOffset = model.expanded ? size.width / 2 : centerWidth / 2 + compactLayout.leftWingWidth
        let island = NSRect(x: midpoint - leftOffset, y: screen.frame.maxY - size.height,
                            width: size.width, height: size.height)
        let rect = island.insetBy(dx: -NotchOutline.shoulderWidth(for: size.height), dy: 0)
        layoutBackdrop(on: screen)
        layoutFloatingShelf(on: screen)
        if !animated { activityTargetFrame = nil }
        guard targetFrame != rect || (!animated && frame != rect) else {
            layoutActivities(along: island, height: height, animated: false)
            return
        }
        targetFrame = rect
        if animated, isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = model.expanded ? 0.18 : 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().setFrame(rect, display: true)
                layoutActivities(along: island, height: height, animated: true)
            }
        } else {
            setFrame(rect, display: true)
            layoutActivities(along: island, height: height, animated: false)
        }
    }

    private func layoutBackdrop(on screen: NSScreen) {
        guard model.expanded else {
            if backdrop?.isVisible == true { backdrop?.orderOut(nil) }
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
        if !backdrop.isVisible { backdrop.orderFrontRegardless() }
    }

    private func layoutFloatingShelf(on screen: NSScreen) {
        guard model.expanded, !model.shelfWidgets.isEmpty else {
            if floatingShelf?.isVisible == true { floatingShelf?.orderOut(nil) }
            return
        }
        let panel: NSPanel
        if let floatingShelf {
            panel = floatingShelf
        } else {
            panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "Sela Shelf"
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
            panel.contentView = hosting
            floatingShelf = panel
        }
        let bounds = screen.visibleFrame
        let width = bounds.width - 40
        let height = min(260, max(178, bounds.height * 0.235))
        let target = NSRect(x: bounds.midX - width / 2, y: bounds.minY + 12, width: width, height: height)
        if panel.frame != target { panel.setFrame(target, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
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
