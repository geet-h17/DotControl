import Foundation

enum TalkSource: String { case hold, doublePress }

enum TalkOutput: Equatable {
    case started(TalkSource)
    case samples([Int16])
    case noAudio(TalkSource)
    case stopped(TalkSource)
    case singlePress
    case laserDoublePress
    case doublePressAction
}

/// Decides when talking starts and ends. Has no timers of its own, so it can be tested.
final class TalkSession {
    private(set) var source: TalkSource?
    private let decoder = MouseAudioDecoder()
    private var startedAt = 0.0
    private var lastAudioAt: Double?
    private var stopAt: Double?
    private var stoppedAt = -10.0
    private var warnedNoAudio = false
    private var lastKey: (key: MouseKey, at: Double)?
    private var early: [[UInt8]] = []
    private var earlySince = 0.0
    private var startedByAudio = false
    private var muted = false
    /// False when the double press is set to something other than talking.
    var doublePressTalks = true
    /// When true, only the way you started can stop you.
    var locked = false
    private(set) var badFrames = 0
    private(set) var goodFrames = 0

    /// Audio can arrive a moment after the button is released.
    static let tail = 0.25

    var isTalking: Bool { source != nil }

    func key(_ key: MouseKey, at now: Double) -> [TalkOutput] {
        // The same press can be reported twice.
        if let last = lastKey, last.key == key, now - last.at < 0.08 { return [] }
        lastKey = (key, now)

        if locked, let current = source, stopAt == nil {
            if current == .hold && (key == .single || key == .double) { return [] }
            if current == .doublePress && key == .holdDown { return [] }
        }

        switch key {
        case .holdDown:
            muted = false
            if source == .hold && stopAt == nil { return [] }
            return finish(at: now) + begin(.hold, at: now)
        case .holdUp:
            if source == .hold && stopAt == nil { stopAt = now + TalkSession.tail }
            return []
        case .single:
            if source != nil {
                if stopAt == nil { stopAt = now + TalkSession.tail }
                return []
            }
            return now - stoppedAt < 0.4 ? [] : [.singlePress]
        case .double:
            if source != nil {
                if stopAt == nil { stopAt = now + TalkSession.tail }
                return []
            }
            if !doublePressTalks {
                // Ignore whatever the microphone sends for this press.
                muted = true
                stoppedAt = now
                early = []
                return [.doublePressAction]
            }
            muted = false
            return begin(.doublePress, at: now)
        case .laserDouble:
            return [.laserDoublePress]
        }
    }

    func audio(_ frames: [[UInt8]], at now: Double) -> [TalkOutput] {
        if source == nil {
            if muted {
                if now - stoppedAt < 1.0 {
                    stoppedAt = now
                    return []
                }
                muted = false
            }
            // Leftover audio just after a stop isn't a new session.
            if now - stoppedAt < 1.0 { return [] }
            // Audio can beat its button press here by a moment. Hold it until we know which press it was.
            if early.isEmpty { earlySince = now }
            early += frames
            if now - earlySince < 0.3 { return [] }
            return beginFromAudio(at: now)
        }
        return listen(to: frames, at: now)
    }

    private func beginFromAudio(at now: Double) -> [TalkOutput] {
        let output = begin(.hold, at: now)
        startedByAudio = true
        return output
    }

    private func listen(to frames: [[UInt8]], at now: Double) -> [TalkOutput] {
        lastAudioAt = now
        var samples: [Int16] = []
        for frame in frames {
            if let decoded = decoder.decode(frame) {
                goodFrames += 1
                samples += decoded
            } else {
                badFrames += 1
            }
        }
        return samples.isEmpty ? [] : [.samples(samples)]
    }

    func tick(at now: Double) -> [TalkOutput] {
        guard let current = source else {
            if !early.isEmpty && now - earlySince >= 0.3 { return beginFromAudio(at: now) }
            return []
        }
        if let end = stopAt, now >= end { return finish(at: now) }
        if let last = lastAudioAt {
            // The mouse streams constantly while its mic is on, so a gap means it stopped.
            let limit = startedByAudio ? 0.6 : (current == .hold ? 1.5 : 3.0)
            if now - last > limit { return finish(at: now) }
        } else if now - startedAt > 2 {
            if !warnedNoAudio {
                warnedNoAudio = true
                return [.noAudio(current)]
            }
            if now - startedAt > 4 { return finish(at: now) }
        }
        return []
    }

    func disconnected(at now: Double) -> [TalkOutput] {
        return finish(at: now)
    }

    private func begin(_ new: TalkSource, at now: Double) -> [TalkOutput] {
        decoder.reset()
        source = new
        startedAt = now
        lastAudioAt = nil
        stopAt = nil
        warnedNoAudio = false
        badFrames = 0
        goodFrames = 0
        startedByAudio = false
        let waiting = now - earlySince < 1 ? early : []
        early = []
        return [.started(new)] + (waiting.isEmpty ? [] : listen(to: waiting, at: now))
    }

    private func finish(at now: Double) -> [TalkOutput] {
        guard let ending = source else { return [] }
        source = nil
        stopAt = nil
        early = []
        stoppedAt = now
        return [.stopped(ending)]
    }
}
