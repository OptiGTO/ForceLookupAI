import Cocoa
import Carbon

public final class GlobalHotkey {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let signature: OSType = 0x464C4149 // 'FLAI'
    private let hotKeyId: UInt32

    public var onTrigger: (() -> Void)?

    public init(id: UInt32 = 1) {
        hotKeyId = id
    }

    deinit {
        unregister()
    }

    @discardableResult
    public func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        unregister()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let statusHandler = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                let instance = Unmanaged<GlobalHotkey>.fromOpaque(userData).takeUnretainedValue()
                var received = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &received) == noErr,
                      instance.matches(received) else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async {
                    instance.onTrigger?()
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )

        guard statusHandler == noErr else { return false }

        let id = EventHotKeyID(signature: signature, id: hotKeyId)
        let statusReg = RegisterEventHotKey(
            keyCode,
            modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if statusReg != noErr { unregister() }
        return statusReg == noErr
    }

    func matches(_ id: EventHotKeyID) -> Bool {
        id.signature == signature && id.id == hotKeyId
    }

    public func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}
