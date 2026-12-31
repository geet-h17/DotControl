import AppKit

/// Freezes the pointer and swallows clicks, scrolling and key presses while you dictate, so a brush of the
/// touchpad changes nothing. The mouse also presents itself as a keyboard. Esc releases the lock.
/// macOS doesn't say which device an event came from, so this covers your Mac's trackpad too.
@MainActor
final class InputLock {
    private var tap: CFMachPort?
    private var locked = false
    /// Buttons whose press was swallowed, so their release is swallowed too and nothing is left stuck.
    private var held: Set<Int64> = []
    /// Where the pointer stays while locked.
    private var pin = CGPoint.zero
    private var moves = 0
    private var blocked = 0
    private var keys: Set<Int64> = []
    /// How many of each kind of event were blocked, for the log. Never which keys.
    private var kinds: [UInt32: Int] = [:]

    func start() {
        if tap == nil { install() }
        guard let tap = tap else { return Log.write("lock: macOS refused. Check Accessibility is allowed.") }
        pin = CGEvent(source: nil)?.location ?? .zero
        moves = 0
        blocked = 0
        kinds = [:]
        locked = true
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        if locked {
            let detail = kinds.sorted { $0.key < $1.key }.map { "type \($0.key) x\($0.value)" }.joined(separator: ", ")
            Log.write("lock: held the pointer through \(moves) moves, blocked \(blocked) other events (\(detail))")
        }
        locked = false
        rest()
    }

    /// Stops watching once nothing is waiting for its release.
    private func rest() {
        if !locked && held.isEmpty && keys.isEmpty, let tap = tap { CGEvent.tapEnable(tap: tap, enable: false) }
    }

    private func install() {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                    .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel]
        // 10 and 11 are keys, 14 is media keys and the like, 29 to 31 are touch gestures.
        let numbers = types.map { $0.rawValue } + [10, 11, 14, 29, 30, 31]
        let mask = numbers.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1) }
        // Needs the same Accessibility permission as typing.
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                           callback: { _, type, event, info in
            guard let info = info else { return Unmanaged.passUnretained(event) }
            let lock = Unmanaged<InputLock>.fromOpaque(info).takeUnretainedValue()
            let swallow = MainActor.assumeIsolated { lock.swallows(type, event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: false)
        tap = port
    }

    private func swallows(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // What this app types itself always goes through.
        if event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return false }
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        func block() { blocked += 1; kinds[type.rawValue, default: 0] += 1 }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if locked, let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if locked { held.insert(button); block() }
            return locked
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let ours = held.remove(button) != nil
            rest()
            return ours
        case .keyDown:
            if key == 53 && locked {
                Log.write("lock: released with Esc")
                stop()
                return true
            }
            if locked { keys.insert(key); block() }
            return locked
        case .keyUp:
            let ours = keys.remove(key) != nil
            rest()
            return ours
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            // A drag that started before you began talking is left alone.
            guard locked, type == .mouseMoved || held.contains(button) else { return held.contains(button) }
            // Dropping the event isn't enough: the pointer has already moved, so put it back.
            CGWarpMouseCursorPosition(pin)
            moves += 1
            return true
        default:
            if locked { block() }
            return locked
        }
    }
}
