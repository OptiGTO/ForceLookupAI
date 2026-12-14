import Cocoa
import ApplicationServices

public struct ForceClickConfig: Sendable {
    public var enabled: Bool
    public var triggerMode: TriggerMode
    public var suppressNativeLookUp: Bool
    public var allowStage1PressureTrigger: Bool
    public var pressureThreshold: Float
    public var excludedBundleIDs: Set<String>

    public init(
        enabled: Bool = true,
        triggerMode: TriggerMode = .forceClick,
        suppressNativeLookUp: Bool = true,
        allowStage1PressureTrigger: Bool = true,
        pressureThreshold: Float = 0.70,
        excludedBundleIDs: Set<String> = []
    ) {
        self.enabled = enabled
        self.triggerMode = triggerMode
        self.suppressNativeLookUp = suppressNativeLookUp
        self.allowStage1PressureTrigger = allowStage1PressureTrigger
        self.pressureThreshold = pressureThreshold
        self.excludedBundleIDs = excludedBundleIDs
    }
}

public struct ForceClickTriggerEvent: Sendable {
    public let cocoaLocation: CGPoint
    public let source: String
    public let timestamp: Date
    public let selectionOnlyPID: pid_t?
}

public struct ForceClickDiagnosticEvent: Sendable {
    public let rawType: UInt32
    public let description: String
    public let location: CGPoint
    public let suppressed: Bool
    public let triggered: Bool
}

public final class ForceClickTap {
    // Undocumented / AppKit-aligned CGEventType raw values on macOS
    private static let kCGEventGestureRaw: UInt32 = 29
    private static let kCGEventQuickLookRaw: UInt32 = 33
    private static let kCGEventPressureRaw: UInt32 = 34

    // Private CoreGraphics gesture HID fields
    private static let kCGEventGestureHIDTypeField = CGEventField(rawValue: 110)

    private let lock = NSLock()
    private var config: ForceClickConfig
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var globalPressureMonitor: Any?

    private var mouseDownLocation: CGPoint?
    private var didDragDuringPress: Bool = false
    private var lastPressureStage: Int = 0
    private var selectionOnlyPID: pid_t?
    private var lastTriggerTime: TimeInterval = 0
    private var triggeredDuringCurrentPress: Bool = false

    public var onTrigger: ((ForceClickTriggerEvent) -> Void)?
    public var onDiagnostic: ((ForceClickDiagnosticEvent) -> Void)?

    public init(config: ForceClickConfig = ForceClickConfig()) {
        self.config = config
    }

    deinit {
        stop()
    }

    public func updateConfig(_ newConfig: ForceClickConfig) {
        lock.lock()
        let modeChanged = config.suppressNativeLookUp != newConfig.suppressNativeLookUp
        self.config = newConfig
        lock.unlock()
        // Quartz tap options cannot be changed in place.
        if modeChanged { stop() }
    }

    public var isRunning: Bool {
        lock.lock()
        let tap = eventTap
        lock.unlock()
        guard let tap else { return false }
        return CFMachPortIsValid(tap) && CGEvent.tapIsEnabled(tap: tap)
    }

    static func options(for config: ForceClickConfig) -> CGEventTapOptions {
        config.suppressNativeLookUp ? .defaultTap : .listenOnly
    }

    static var eventMask: CGEventMask {
        // Must include bit 29 (kCGEventGesture) because macOS delivers Force Touch / pressure / quickLook
        // through Quartz Gesture events in addition to (or instead of) raw types 33 and 34.
        return (CGEventMask(1) << CGEventType.leftMouseDown.rawValue) |
            (CGEventMask(1) << CGEventType.leftMouseUp.rawValue) |
            (CGEventMask(1) << CGEventType.leftMouseDragged.rawValue) |
            (CGEventMask(1) << Self.kCGEventGestureRaw) |
            (CGEventMask(1) << Self.kCGEventQuickLookRaw) |
            (CGEventMask(1) << Self.kCGEventPressureRaw)
    }

    @discardableResult
    public func start() -> Bool {
        if isRunning { return true }
        stop()

        lock.lock()
        let options = Self.options(for: config)
        lock.unlock()
        guard AXTextReader.isAccessibilityTrusted() else { return false }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: options,
            eventsOfInterest: Self.eventMask,
            callback: { _, type, event, userInfo in
                guard let userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let instance = Unmanaged<ForceClickTap>.fromOpaque(userInfo).takeUnretainedValue()
                return instance.handleCGEvent(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        lock.lock()
        self.eventTap = tap
        self.runLoopSource = source
        lock.unlock()

        installGlobalNSEventFallback()
        return true
    }

    public func stop() {
        lock.lock()
        let tap = eventTap
        let source = runLoopSource
        let monitor = globalPressureMonitor
        eventTap = nil
        runLoopSource = nil
        globalPressureMonitor = nil
        mouseDownLocation = nil
        selectionOnlyPID = nil
        didDragDuringPress = false
        lastPressureStage = 0
        triggeredDuringCurrentPress = false
        lock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    /// Parallel AppKit global monitor for .pressure and .quickLook as a backup channel.
    private func installGlobalNSEventFallback() {
        let mask = NSEvent.EventTypeMask(rawValue: NSEvent.EventTypeMask.pressure.rawValue | (UInt64(1) << 33))
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] nsEvent in
            guard let self else { return }
            self.handleGlobalNSEvent(nsEvent)
        }
        lock.lock()
        self.globalPressureMonitor = monitor
        lock.unlock()
    }

    private func handleGlobalNSEvent(_ nsEvent: NSEvent) {
        guard isRunning else { return }
        lock.lock()
        let cfg = config
        lock.unlock()

        guard cfg.enabled else { return }
        let stage1Hit: Bool
        if nsEvent.type == .pressure {
            stage1Hit = cfg.allowStage1PressureTrigger && nsEvent.stage == 1 && nsEvent.pressure >= cfg.pressureThreshold
            guard stage1Hit || nsEvent.stage >= 2 else { return }
        } else {
            guard nsEvent.type == .quickLook else { return }
            stage1Hit = false
        }
        guard modifiersMatch(nsEvent.modifierFlags, mode: cfg.triggerMode),
              !isExcludedFrontApp(cfg.excludedBundleIDs) else { return }

        let isPressure = nsEvent.type == .pressure
        dispatchCandidate(rawType: isPressure ? 34 : 33, trigger: true, haptic: stage1Hit, suppress: false) {
            isPressure
                ? String(format: "NSEvent.pressure(stage=%d, p=%.2f)", nsEvent.stage, nsEvent.pressure)
                : "NSEvent.quickLook"
        }
    }

    func handleCGEvent(
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Never re-enable inside the callback. The app will re-check
            // permissions and the foreground app before recreating this tap.
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue < 64, Self.eventMask & (CGEventMask(1) << type.rawValue) != 0 else {
            return Unmanaged.passUnretained(event)
        }

        if type == .leftMouseDown {
            lock.lock()
            mouseDownLocation = event.location
            selectionOnlyPID = nil
            didDragDuringPress = false
            triggeredDuringCurrentPress = false
            lastPressureStage = 1
            lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        if type == .leftMouseDragged {
            lock.lock()
            if !didDragDuringPress, let down = mouseDownLocation {
                let location = event.location
                let dx = location.x - down.x
                let dy = location.y - down.y
                if (dx * dx + dy * dy) > 64.0 { // > 8pt drag threshold
                    didDragDuringPress = true
                }
            }
            lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        if type == .leftMouseUp {
            lock.lock()
            let target = selectionOnlyPID
            selectionOnlyPID = nil
            mouseDownLocation = nil
            didDragDuringPress = false
            lastPressureStage = 0
            triggeredDuringCurrentPress = false
            lock.unlock()
            if let target, NSWorkspace.shared.frontmostApplication?.processIdentifier == target {
                dispatchCandidate(rawType: Self.kCGEventPressureRaw, trigger: true, haptic: false,
                                  suppress: false, selectionOnlyPID: target) { "drag + Force Click" }
            }
            return Unmanaged.passUnretained(event)
        }

        // Only pressure, Quick Look and gesture events remain in the tap mask.
        let rawType = type.rawValue
        let nsEvent = NSEvent(cgEvent: event)
        lock.lock()
        let cfg = config
        let wasDrag = didDragDuringPress
        let previousStage = lastPressureStage
        if let nsEvent, nsEvent.type == .pressure {
            lastPressureStage = nsEvent.stage
        }
        lock.unlock()

        // A deliberate stage-2 press at the end of a text drag is delivered
        // after mouse-up, when the browser/PDF viewer has finalized the selection.
        if wasDrag, cfg.enabled, previousStage < 2, let nsEvent, nsEvent.type == .pressure,
           nsEvent.stage >= 2, modifiersMatch(event.flags, mode: cfg.triggerMode),
           let app = NSWorkspace.shared.frontmostApplication,
           AXTextReader.isDocumentApp(app.bundleIdentifier),
           !cfg.excludedBundleIDs.contains(app.bundleIdentifier ?? "") {
            lock.lock()
            if !triggeredDuringCurrentPress { selectionOnlyPID = app.processIdentifier }
            lock.unlock()
            return cfg.suppressNativeLookUp ? nil : Unmanaged.passUnretained(event)
        }
        guard cfg.enabled, !wasDrag, modifiersMatch(event.flags, mode: cfg.triggerMode) else {
            return Unmanaged.passUnretained(event)
        }

        // Only query the front app and format diagnostics for a real candidate.
        let trigger: Bool
        let haptic: Bool
        let describe: () -> String
        if let nsEvent, nsEvent.type == .pressure {
            let stage = nsEvent.stage
            let pressure = nsEvent.pressure
            let deepPress = cfg.allowStage1PressureTrigger && stage == 1 && pressure >= cfg.pressureThreshold
            guard stage >= 2 || deepPress else { return Unmanaged.passUnretained(event) }
            trigger = deepPress || previousStage < 2
            haptic = deepPress
            describe = { String(format: "pressure(stage=%d, p=%.2f, trans=%.2f)", stage, pressure, nsEvent.stageTransition) }
        } else if rawType == Self.kCGEventQuickLookRaw || nsEvent?.type == .quickLook {
            trigger = true
            haptic = false
            describe = { "quickLook(cg=\(rawType))" }
        } else if rawType == Self.kCGEventGestureRaw,
                  let field = Self.kCGEventGestureHIDTypeField,
                  event.getIntegerValueField(field) == 32,
                  event.getDoubleValueField(.mouseEventPressure) >= Double(cfg.pressureThreshold) {
            trigger = true
            haptic = true
            describe = { String(format: "gesture(hid=32, p=%.2f)", event.getDoubleValueField(.mouseEventPressure)) }
        } else {
            return Unmanaged.passUnretained(event)
        }

        guard !isExcludedFrontApp(cfg.excludedBundleIDs) else { return Unmanaged.passUnretained(event) }
        dispatchCandidate(rawType: rawType, trigger: trigger, haptic: haptic,
                          suppress: cfg.suppressNativeLookUp, describe: describe)
        return cfg.suppressNativeLookUp ? nil : Unmanaged.passUnretained(event)
    }

    private func dispatchCandidate(rawType: UInt32, trigger: Bool, haptic: Bool, suppress: Bool,
                                   selectionOnlyPID: pid_t? = nil, describe: () -> String) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let canFire = trigger && !didDragDuringPress && !triggeredDuringCurrentPress && (now - lastTriggerTime) > 0.45
        if canFire {
            lastTriggerTime = now
            triggeredDuringCurrentPress = true
        }
        lock.unlock()

        guard canFire || onDiagnostic != nil else { return }
        let cocoaPoint = NSEvent.mouseLocation
        let source = describe()
        if onDiagnostic != nil {
            emitDiag(rawType: rawType, desc: source, loc: cocoaPoint, suppressed: suppress, triggered: canFire)
        }
        guard canFire else { return }

        let triggerEvent = ForceClickTriggerEvent(
            cocoaLocation: cocoaPoint,
            source: source,
            timestamp: Date(),
            selectionOnlyPID: selectionOnlyPID
        )
        let callback = onTrigger
        DispatchQueue.main.async {
            if haptic {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            }
            callback?(triggerEvent)
        }
    }

    private func emitDiag(rawType: UInt32, desc: String, loc: CGPoint, suppressed: Bool, triggered: Bool) {
        guard let diagCallback = onDiagnostic else { return }
        let diag = ForceClickDiagnosticEvent(
            rawType: rawType,
            description: desc,
            location: loc,
            suppressed: suppressed,
            triggered: triggered
        )
        DispatchQueue.main.async {
            diagCallback(diag)
        }
    }

    private func modifiersMatch(_ flags: CGEventFlags, mode: TriggerMode) -> Bool {
        let relevant: CGEventFlags = [.maskAlternate, .maskCommand, .maskControl, .maskShift]
        let active = flags.intersection(relevant)
        switch mode {
        case .forceClick:
            return active.isEmpty
        case .optionForceClick:
            return active == .maskAlternate
        case .commandForceClick:
            return active == .maskCommand
        case .controlForceClick:
            return active == .maskControl
        }
    }

    private func modifiersMatch(_ flags: NSEvent.ModifierFlags, mode: TriggerMode) -> Bool {
        let relevant: NSEvent.ModifierFlags = [.option, .command, .control, .shift]
        let active = flags.intersection(relevant)
        switch mode {
        case .forceClick:
            return active.isEmpty
        case .optionForceClick:
            return active == .option
        case .commandForceClick:
            return active == .command
        case .controlForceClick:
            return active == .control
        }
    }

    private func isExcludedFrontApp(_ excluded: Set<String>) -> Bool {
        guard !excluded.isEmpty else { return false }
        if let bundleId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            if bundleId == Bundle.main.bundleIdentifier {
                return false
            }
            return excluded.contains(bundleId)
        }
        return false
    }
}
