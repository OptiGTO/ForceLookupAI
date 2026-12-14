import Cocoa
import Testing
@testable import ForceLookupAI

@Suite("Input safety")
struct InputSafetyTests {
    @Test("Only a live peer in this app's process list blocks launch")
    func peers() {
        #expect(!InputSafety.hasPeer(current: 42, running: []))
        #expect(!InputSafety.hasPeer(current: 42, running: [0, -1, 42]))
        #expect(InputSafety.hasPeer(current: 42, running: [42, 44]))
    }

    @Test("Changing permission while System Settings is open never re-arms detection")
    func changes() {
        let settings = "com.apple.systempreferences"
        func state(_ bundle: String?, _ trusted: Bool, peer: Bool = false) -> InputSafety {
            .resolve(enabled: true, hasPeer: peer, frontmost: bundle, trusted: trusted)
        }
        #expect(state("com.apple.Safari", true) == .ready)
        #expect(state(settings, true) == .systemSettings)
        #expect(state(settings, false) == .systemSettings)
        #expect(state("com.apple.Safari", false) == .waitingForAccess)
        #expect(state(settings, true) == .systemSettings)
        #expect(state("com.apple.Safari", true, peer: true) == .duplicate)
        #expect(state("com.apple.Safari", true) == .ready)
    }

    @Test("All prerequisites are necessary before a tap or shortcut can be installed")
    func gates() {
        for flags in 0..<16 {
            let result = InputSafety.resolve(enabled: flags & 1 != 0, hasPeer: flags & 2 != 0,
                                             frontmost: flags & 4 != 0 ? "com.apple.systempreferences" : "com.apple.Safari",
                                             trusted: flags & 8 != 0)
            #expect((result == .ready) == (flags == 9))
        }
    }

    @Test("The mouse tap excludes all keyboard and modifier events")
    func mask() {
        let mouseEvents: [UInt32] = [1, 2, 6, 29, 33, 34]
        let expected = mouseEvents.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1) }
        #expect(ForceClickTap.eventMask == expected)
        for kind in [CGEventType.keyDown, .keyUp, .flagsChanged] {
            #expect(ForceClickTap.eventMask & (CGEventMask(1) << kind.rawValue) == 0)
        }
    }

    @Test("Keyboard and tap-disable notifications pass through locally")
    @MainActor func unrelatedEvents() throws {
        let tap = ForceClickTap()
        let input = try #require(CGEvent(source: nil))
        for kind in [CGEventType.keyDown, .keyUp, .flagsChanged, .tapDisabledByUserInput, .tapDisabledByTimeout] {
            let result = tap.handleCGEvent(type: kind, event: input)
            #expect(result?.takeUnretainedValue() === input)
        }
        #expect(!tap.isRunning)
    }

    @Test("With native lookup left on, the tap is a passive listener")
    func modes() {
        #expect(ForceClickTap.options(for: .init(suppressNativeLookUp: false)) == .listenOnly)
        #expect(ForceClickTap.options(for: .init(suppressNativeLookUp: true)) == .defaultTap)
    }
}
