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
    private static let kCGEventGesturePhaseField = CGEventField(rawValue: 132)

    private let lock = NSLock()
    private var config: ForceClickConfig
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var globalPressureMonitor: Any?

    private var mouseDownLocation: CGPoint?
    private var didDragDuringPress: Bool = false
    private var lastPressureStage: Int = 0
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
        self.config = newConfig
        lock.unlock()
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return eventTap != nil
    }

    @discardableResult
    public func start() -> Bool {
        lock.lock()
        if eventTap != nil {
            lock.unlock()
            return true
        }
        lock.unlock()

        // Must include bit 29 (kCGEventGesture) because macOS delivers Force Touch / pressure / quickLook
        // through Quartz Gesture events in addition to (or instead of) raw types 33 and 34.
        let mask: CGEventMask =
            (CGEventMask(1) << CGEventType.leftMouseDown.rawValue) |
            (CGEventMask(1) << CGEventType.leftMouseUp.rawValue) |
            (CGEventMask(1) << CGEventType.leftMouseDragged.rawValue) |
            (CGEventMask(1) << Self.kCGEventGestureRaw) |
            (CGEventMask(1) << Self.kCGEventQuickLookRaw) |
            (CGEventMask(1) << Self.kCGEventPressureRaw)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo in
                guard let userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let instance = Unmanaged<ForceClickTap>.fromOpaque(userInfo).takeUnretainedValue()
                return instance.handleCGEvent(proxy: proxy, type: type, event: event)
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
        lock.lock()
        let cfg = config
        lock.unlock()

        guard cfg.enabled else { return }
        guard modifiersMatch(nsEvent.modifierFlags, mode: cfg.triggerMode) else { return }
        guard !isExcludedFrontApp(cfg.excludedBundleIDs) else { return }

        let loc = NSEvent.mouseLocation
        if nsEvent.type == .pressure {
            let stage = nsEvent.stage
            let pressure = nsEvent.pressure
            let stage2Hit = stage >= 2
            let stage1DeepHit = cfg.allowStage1PressureTrigger && stage == 1 && pressure >= cfg.pressureThreshold
            if stage2Hit || stage1DeepHit {
                let fired = tryFireTrigger(
                    at: loc,
                    source: String(format: "NSEvent.pressure(stage=%d, p=%.2f)", stage, pressure),
                    playHaptic: stage1DeepHit && !stage2Hit
                )
                emitDiag(rawType: 34, desc: String(format: "NSEvent.pressure(stage=%d, p=%.2f)", stage, pressure), loc: loc, suppressed: false, triggered: fired)
            }
        } else if nsEvent.type == .quickLook {
            let fired = tryFireTrigger(at: loc, source: "NSEvent.quickLook", playHaptic: false)
            emitDiag(rawType: 33, desc: "NSEvent.quickLook", loc: loc, suppressed: false, triggered: fired)
        }
    }

    private func handleCGEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = eventTap
            lock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        let cfg = config
        lock.unlock()

        let rawType = type.rawValue

        if type == .leftMouseDown {
            lock.lock()
            mouseDownLocation = event.location
            didDragDuringPress = false
            triggeredDuringCurrentPress = false
            lastPressureStage = 1
            lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        if type == .leftMouseDragged {
            lock.lock()
            if let down = mouseDownLocation {
                let dx = event.location.x - down.x
                let dy = event.location.y - down.y
                if (dx * dx + dy * dy) > 64.0 { // > 8pt drag threshold
                    didDragDuringPress = true
                }
            }
            lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        if type == .leftMouseUp {
            lock.lock()
            mouseDownLocation = nil
            didDragDuringPress = false
            lastPressureStage = 0
            triggeredDuringCurrentPress = false
            lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        // Inspect Gesture (29), QuickLook (33), and Pressure (34) events
        guard rawType == Self.kCGEventGestureRaw
            || rawType == Self.kCGEventQuickLookRaw
            || rawType == Self.kCGEventPressureRaw else {
            return Unmanaged.passUnretained(event)
        }

        let cocoaPoint = NSEvent.mouseLocation
        var shouldTrigger = false
        var playHaptic = false
        var shouldSuppress = false
        var diagDesc = "cgType=\(rawType)"
        var isInterestingEvent = false

        let nsEvent = NSEvent(cgEvent: event)
        let nsType = nsEvent?.type

        if let nsEvent, nsType == .pressure {
            let stage = nsEvent.stage
            let pressure = nsEvent.pressure
            let stageTrans = nsEvent.stageTransition
            diagDesc = String(format: "pressure(stage=%d, p=%.2f, trans=%.2f)", stage, pressure, stageTrans)

            lock.lock()
            let enteredStage2 = (stage >= 2 && lastPressureStage < 2)
            let wasDrag = didDragDuringPress
            let alreadyFired = triggeredDuringCurrentPress
            lastPressureStage = stage
            lock.unlock()

            let deepStage1Hit = cfg.allowStage1PressureTrigger && stage == 1 && pressure >= cfg.pressureThreshold

            if stage >= 2 || pressure >= max(0.55, cfg.pressureThreshold - 0.10) {
                isInterestingEvent = true
            }

            if cfg.enabled && !wasDrag && modifiersMatch(event.flags, mode: cfg.triggerMode) {
                if !isExcludedFrontApp(cfg.excludedBundleIDs) {
                    if enteredStage2 {
                        shouldTrigger = true
                    } else if deepStage1Hit && !alreadyFired {
                        shouldTrigger = true
                        playHaptic = true
                    }
                    if (stage >= 2 || deepStage1Hit) && cfg.suppressNativeLookUp {
                        shouldSuppress = true
                    }
                }
            }
        } else if rawType == Self.kCGEventQuickLookRaw || nsType == .quickLook {
            isInterestingEvent = true
            diagDesc = "quickLook(cg=\(rawType))"

            lock.lock()
            let wasDrag = didDragDuringPress
            lock.unlock()

            if cfg.enabled && !wasDrag && modifiersMatch(event.flags, mode: cfg.triggerMode) {
                if !isExcludedFrontApp(cfg.excludedBundleIDs) {
                    shouldTrigger = true
                    if cfg.suppressNativeLookUp {
                        shouldSuppress = true
                    }
                }
            }
        } else if rawType == Self.kCGEventGestureRaw {
            let hidType = Self.kCGEventGestureHIDTypeField.map { event.getIntegerValueField($0) } ?? -1
            let mousePressure = event.getDoubleValueField(.mouseEventPressure)

            if hidType == 32 || mousePressure >= 0.70 {
                isInterestingEvent = true
                diagDesc = String(format: "gesture(hid=%lld, p=%.2f)", hidType, mousePressure)

                lock.lock()
                let wasDrag = didDragDuringPress
                lock.unlock()

                if hidType == 32 && mousePressure >= Double(cfg.pressureThreshold) && cfg.enabled && !wasDrag
                    && modifiersMatch(event.flags, mode: cfg.triggerMode)
                    && !isExcludedFrontApp(cfg.excludedBundleIDs) {
                    shouldTrigger = true
                    playHaptic = true
                    if cfg.suppressNativeLookUp {
                        shouldSuppress = true
                    }
                }
            }
        }

        var didActuallyFire = false
        if shouldTrigger {
            didActuallyFire = tryFireTrigger(at: cocoaPoint, source: diagDesc, playHaptic: playHaptic)
        }

        if isInterestingEvent && (didActuallyFire || shouldSuppress) {
            emitDiag(rawType: rawType, desc: diagDesc, loc: cocoaPoint, suppressed: shouldSuppress, triggered: didActuallyFire)
        }

        if shouldSuppress {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }

    private func tryFireTrigger(at cocoaPoint: CGPoint, source: String, playHaptic: Bool) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let canFire = !triggeredDuringCurrentPress && (now - lastTriggerTime) > 0.45
        if canFire {
            lastTriggerTime = now
            triggeredDuringCurrentPress = true
        }
        lock.unlock()

        guard canFire else { return false }

        let triggerEvent = ForceClickTriggerEvent(
            cocoaLocation: cocoaPoint,
            source: source,
            timestamp: Date()
        )
        let callback = onTrigger
        DispatchQueue.main.async {
            if playHaptic {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            }
            callback?(triggerEvent)
        }
        return true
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
