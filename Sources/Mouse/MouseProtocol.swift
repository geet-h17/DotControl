import Foundation

enum MouseKey: UInt8 {
    case holdDown = 0x21
    case holdUp = 0x22
    case single = 0x41
    case double = 0x42
    case laserDouble = 0x51
}

struct MouseStatus: Equatable {
    var airMode: Bool
    var zoom: Bool
    var edgeScroll: Bool
    var battery: Int
    var dpi: Int
    var model: Int
    var firmware: Int

    var modelName: String {
        switch model {
        case 1: return "Basic model"
        case 2: return "Recording model"
        case 5: return "AI model"
        default: return "Cheerdots 2"
        }
    }
}

enum MousePacket: Equatable {
    case battery(Int)
    case status(MouseStatus)
    case key(MouseKey)
    case unknownKey(UInt8)
    case audio([[UInt8]])
    case other(Int)

    /// Messages are told apart by length, not channel: the Cheerdots 2 sends its
    /// microphone audio on 2b14, inside the same service as the buttons.
    static func parse(_ bytes: [UInt8]) -> MousePacket {
        let frame = MouseAudioDecoder.frameBytes
        if bytes.count >= frame && bytes.count % frame == 0 {
            return .audio(stride(from: 0, to: bytes.count, by: frame).map { Array(bytes[$0..<$0 + frame]) })
        }
        if bytes.count == 1 { return .battery(Int(min(bytes[0], 100))) }
        guard bytes.count == 16, bytes[0] == 0x0a else { return .other(bytes.count) }
        if bytes[5] != 0 {
            if let key = MouseKey(rawValue: bytes[5]) { return .key(key) }
            return .unknownKey(bytes[5])
        }
        return .status(MouseStatus(
            airMode: bytes[1] & 1 != 0,
            zoom: bytes[1] & 4 != 0,
            edgeScroll: bytes[1] & 8 != 0,
            battery: Int(min(bytes[3], 100)),
            dpi: MouseCommand.dpi(fromRaw: bytes[4]),
            model: Int(bytes[7]),
            firmware: Int(bytes[8])
        ))
    }
}

enum SwipeAction: Int, Codable, CaseIterable {
    case none = 0
    case horizontalScroll = 1
    case multitask = 2
    case forward = 5
    case back = 6
}

enum MouseCommand: Equatable {
    case askStatus
    case hostIsMac
    case dpi(Int)
    case swipeLeft(SwipeAction)
    case swipeRight(SwipeAction)
    case zoom(Bool)
    case inertia(Bool)
    case edgeScroll(Bool)

    static let dpiSteps: [(dpi: Int, raw: UInt8)] = [(800, 27), (1200, 40), (1600, 53), (2000, 67), (2400, 80)]

    static func dpi(fromRaw raw: UInt8) -> Int {
        return dpiSteps.min { abs(Int($0.raw) - Int(raw)) < abs(Int($1.raw) - Int(raw)) }?.dpi ?? 1600
    }

    var bytes: [UInt8] {
        switch self {
        case .askStatus: return [0x0a, 0x04, 0xa0, 0, 0]
        case .hostIsMac: return [0x0a, 0x03, 0xc5, 1, 0]
        case .dpi(let value):
            let raw = MouseCommand.dpiSteps.min { abs($0.dpi - value) < abs($1.dpi - value) }?.raw ?? 53
            return [0x0a, 0x03, 0x22, raw, 0]
        case .swipeLeft(let action): return [0x0a, 0x03, 0xc0, UInt8(action.rawValue), 0]
        case .swipeRight(let action): return [0x0a, 0x03, 0xc1, UInt8(action.rawValue), 0]
        case .zoom(let on): return [0x0a, 0x03, 0xc2, on ? 1 : 0, 0]
        case .inertia(let on): return [0x0a, 0x03, 0xc3, on ? 1 : 0, 0]
        case .edgeScroll(let on): return [0x0a, 0x03, 0xc4, on ? 1 : 0, 0]
        }
    }
}
