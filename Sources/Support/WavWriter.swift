import Foundation

func loudness(_ samples: [Int16]) -> Double {
    guard !samples.isEmpty else { return 0 }
    let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
    return (sum / Double(samples.count)).squareRoot() / 32768
}

/// Writes a 16 kHz mono WAV as audio arrives. The header is refreshed as it
/// goes, so a recording is still playable if the app stops unexpectedly.
final class WavWriter {
    let url: URL
    private let handle: FileHandle
    private(set) var sampleCount = 0
    private var samplesSinceHeader = 0

    init(url: URL) throws {
        self.url = url
        try WavWriter.header(samples: 0).write(to: url)
        handle = try FileHandle(forWritingTo: url)
        _ = try handle.seekToEnd()
    }

    static func header(samples: Int) -> Data {
        let bytes = UInt32(samples * 2)
        var data = Data()
        func add(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        func add32(_ value: UInt32) { for shift in [0, 8, 16, 24] { data.append(UInt8((value >> UInt32(shift)) & 255)) } }
        func add16(_ value: UInt16) { data.append(UInt8(value & 255)); data.append(UInt8(value >> 8)) }
        add("RIFF"); add32(36 + bytes); add("WAVEfmt "); add32(16)
        add16(1); add16(1); add32(16_000); add32(32_000); add16(2); add16(16)
        add("data"); add32(bytes)
        return data
    }

    func append(_ samples: [Int16]) throws {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let value = UInt16(bitPattern: sample)
            data.append(UInt8(value & 255))
            data.append(UInt8(value >> 8))
        }
        try handle.write(contentsOf: data)
        sampleCount += samples.count
        samplesSinceHeader += samples.count
        if samplesSinceHeader >= 80_000 { try refreshHeader() }
    }

    private func refreshHeader() throws {
        samplesSinceHeader = 0
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: WavWriter.header(samples: sampleCount))
        _ = try handle.seekToEnd()
    }

    func close() throws {
        try refreshHeader()
        try handle.close()
    }

    var seconds: Double { Double(sampleCount) / 16_000 }
}
