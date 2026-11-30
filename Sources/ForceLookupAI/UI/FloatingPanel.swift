import Cocoa
import SwiftUI

final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class FloatingPanelController: NSObject, NSWindowDelegate {
    private var panel: NonActivatingPanel?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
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
        let size = panel.frame.size
        let frame = computePanelFrame(near: point, size: size)
        panel.setFrame(frame, display: true)

        if activateForTyping {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            // Show without stealing focus from Safari / Chrome / VS Code
            panel.orderFrontRegardless()
        }

        installDismissMonitors()
    }

    public func activateForInput() {
        guard let panel else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    public func close() {
        viewModel.cancelCurrent()
        removeDismissMonitors()
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> NonActivatingPanel {
        if let existing = panel {
            return existing
        }

        let initialRect = NSRect(x: 0, y: 0, width: 440, height: 390)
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
        p.minSize = NSSize(width: 340, height: 240)
        p.maxSize = NSSize(width: 780, height: 820)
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
            onOpenSettings: onOpenSettings
        )
        let hosting = NSHostingView(rootView: rootView)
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

    private func installDismissMonitors() {
        removeDismissMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                if self.viewModel.isPinned { return }
                let mouseLoc = NSEvent.mouseLocation
                if !panel.frame.contains(mouseLoc) {
                    self.close()
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                Task { @MainActor [weak self] in
                    self?.close()
                }
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let k = localKeyMonitor {
            NSEvent.removeMonitor(k)
            localKeyMonitor = nil
        }
    }
}
