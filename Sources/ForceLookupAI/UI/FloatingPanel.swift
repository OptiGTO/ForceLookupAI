import Cocoa
import SwiftUI
import Carbon

final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class FloatingPanelController: NSObject, NSWindowDelegate {
    private var panel: NonActivatingPanel?
    private var globalCloseMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private let closeShortcut = GlobalHotkey(id: 2)
    private static let sizeKey = "lookupWindowSize"
    private static let minimumSize = NSSize(width: 365, height: 320)
    private var localCloseMonitor: Any?
    private let viewModel: LookupViewModel
    private let onOpenSettings: () -> Void

    public init(viewModel: LookupViewModel, onOpenSettings: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onOpenSettings = onOpenSettings
        super.init()
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func show(nearCocoaPoint point: CGPoint, activateForTyping: Bool = false) {
        let panel = ensurePanel()
        let frame = computePanelFrame(near: point, size: panel.frame.size)
        panel.setFrame(frame, display: true)

        if activateForTyping {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            // Show without stealing focus from Safari / Chrome / VS Code
            panel.orderFrontRegardless()
        }

        installCloseMonitors(captureShortcut: !activateForTyping && !panel.isKeyWindow)
    }

    public func activateForInput() {
        guard let panel else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    public func close() {
        viewModel.cancelCurrent()
        removeCloseMonitors()
        panel?.orderOut(nil)
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        saveSize()
    }

    private func saveSize() {
        guard let panel else { return }
        UserDefaults.standard.set(NSStringFromSize(panel.frame.size), forKey: Self.sizeKey)
    }

    private func resize(to size: NSSize) {
        guard let panel else { return }
        let screen = panel.screen?.visibleFrame ?? panel.frame
        let fitted = Self.fittedSize(size, in: screen)
        let old = panel.frame
        let x = max(screen.minX, min(old.minX, screen.maxX - fitted.width))
        let y = max(screen.minY, min(old.maxY - fitted.height, screen.maxY - fitted.height))
        panel.setFrame(NSRect(origin: CGPoint(x: x, y: y), size: fitted), display: true)
        saveSize()
    }

    static func fittedSize(_ requested: NSSize, in screen: NSRect) -> NSSize {
        NSSize(width: max(minimumSize.width, min(requested.width, screen.width - 28)),
               height: max(minimumSize.height, min(requested.height, screen.height - 28)))
    }

    private func ensurePanel() -> NonActivatingPanel {
        if let existing = panel {
            return existing
        }

        let size = UserDefaults.standard.string(forKey: Self.sizeKey).map(NSSizeFromString)
            ?? NSSize(width: 480, height: 440)
        let initialRect = NSRect(origin: .zero, size: size)
        let style: NSWindow.StyleMask = [.nonactivatingPanel, .titled, .resizable, .fullSizeContentView]
        let p = NonActivatingPanel(
            contentRect: initialRect,
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.minSize = Self.minimumSize
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        p.delegate = self

        let visualEffect = NSVisualEffectView(frame: initialRect)
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true
        visualEffect.autoresizingMask = [.width, .height]

        let rootView = PopoverView(
            viewModel: viewModel,
            onRequestFocus: { [weak self] in self?.activateForInput() },
            onClose: { [weak self] in self?.close() },
            onOpenSettings: onOpenSettings,
            onResize: { [weak self] in self?.resize(to: $0) }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.safeAreaRegions = []
        hosting.frame = visualEffect.bounds
        hosting.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hosting)

        p.contentView = visualEffect
        self.panel = p
        return p
    }

    private func computePanelFrame(near cursor: CGPoint, size: NSSize) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let size = Self.fittedSize(size, in: visible)
        let margin: CGFloat = 14
        var x = cursor.x - size.width * 0.25
        // Prefer below cursor; flip above if not enough space below
        var y = cursor.y - size.height - 20
        if y < visible.minY + margin {
            y = cursor.y + 24
        }

        // Clamp within screen visible bounds
        x = max(visible.minX + margin, min(x, visible.maxX - size.width - margin))
        y = max(visible.minY + margin, min(y, visible.maxY - size.height - margin))

        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    static func isCloseShortcut(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        return event.type == .keyDown && modifiers == .command &&
            (event.keyCode == kVK_ANSI_W || event.charactersIgnoringModifiers?.lowercased() == "w")
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        // Once key, the panel handles its own shortcuts locally.
        closeShortcut.unregister()
    }

    private func installCloseMonitors(captureShortcut: Bool) {
        removeCloseMonitors()
        if captureShortcut {
            // Immediately after Force Click the browser is still key. Reserve just
            // Cmd-W so closing the lookup cannot also close the browser tab.
            closeShortcut.onTrigger = { [weak self] in self?.close() }
            if !closeShortcut.register(keyCode: UInt32(kVK_ANSI_W), modifiers: UInt32(cmdKey)) {
                panel?.makeKeyAndOrderFront(nil)
            }
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.closeShortcut.unregister() }
            }
        }

        let events: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalCloseMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            if event.type != .keyDown {
                self?.close()
            } else if event.keyCode == kVK_Escape,
                      event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) {
                self?.close()
            } else {
                self?.closeShortcut.unregister()
            }
        }
        localCloseMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.type != .keyDown {
                // Menus and child windows belong to the lookup. Other local
                // clicks (including Settings) dismiss it without eating the click.
                if let window = event.window, window !== panel, window.parent !== panel,
                   window.sheetParent !== panel, window.level < .popUpMenu {
                    self.close()
                }
                return event
            }
            guard event.window === panel, panel.isKeyWindow else {
                self.closeShortcut.unregister()
                return event
            }
            if !Self.isCloseShortcut(event) {
                guard event.keyCode == kVK_Escape else { return event }
                if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
            }
            self.close()
            return nil
        }
    }

    private func removeCloseMonitors() {
        closeShortcut.unregister()
        if let observer = activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        if let monitor = globalCloseMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localCloseMonitor { NSEvent.removeMonitor(monitor) }
        activationObserver = nil
        globalCloseMonitor = nil
        localCloseMonitor = nil
    }
}
