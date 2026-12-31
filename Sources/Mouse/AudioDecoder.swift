import Foundation

/// Decodes the mouse's microphone audio.
/// Each 20-byte Bluetooth packet is one SBC frame without its 3-byte header:
/// checksum, 4 bytes of scale factors, 15 bytes of samples.
/// Fixed settings: 16 kHz, mono, 8 subbands, 10 blocks, bitpool 12, loudness allocation.
final class MouseAudioDecoder {
    static let frameBytes = 20
    static let samplesPerFrame = 80
    static let sampleRate = 16_000

    private static let blocks = 10
    private static let bitpool = 12
    private static let loudnessOffset = [-2, 0, 0, 0, 0, 0, 0, 1]

    private static let window: [Double] = [
        0.00000000e+00, 1.56575398e-04, 3.43256425e-04, 5.54620202e-04, 8.23919506e-04, 1.13992507e-03, 1.47640169e-03, 1.78371725e-03,
        2.01182542e-03, 2.10371989e-03, 1.99454554e-03, 1.61656283e-03, 9.02154502e-04, -1.78805361e-04, -1.64973098e-03, -3.49717454e-03,
        5.65949473e-03, 8.02941163e-03, 1.04584443e-02, 1.27472335e-02, 1.46525263e-02, 1.59045603e-02, 1.62208471e-02, 1.53184106e-02,
        1.29371806e-02, 8.85757540e-03, 2.92408442e-03, -4.91578024e-03, -1.46404076e-02, -2.61098752e-02, -3.90751381e-02, -5.31873032e-02,
        6.79989431e-02, 8.29847578e-02, 9.75753918e-02, 1.11196689e-01, 1.23264548e-01, 1.33264415e-01, 1.40753505e-01, 1.45389847e-01,
        1.46955068e-01, 1.45389847e-01, 1.40753505e-01, 1.33264415e-01, 1.23264548e-01, 1.11196689e-01, 9.75753918e-02, 8.29847578e-02,
        -6.79989431e-02, -5.31873032e-02, -3.90751381e-02, -2.61098752e-02, -1.46404076e-02, -4.91578024e-03, 2.92408442e-03, 8.85757540e-03,
        1.29371806e-02, 1.53184106e-02, 1.62208471e-02, 1.59045603e-02, 1.46525263e-02, 1.27472335e-02, 1.04584443e-02, 8.02941163e-03,
        -5.65949473e-03, -3.49717454e-03, -1.64973098e-03, -1.78805361e-04, 9.02154502e-04, 1.61656283e-03, 1.99454554e-03, 2.10371989e-03,
        2.01182542e-03, 1.78371725e-03, 1.47640169e-03, 1.13992507e-03, 8.23919506e-04, 5.54620202e-04, 3.43256425e-04, 1.56575398e-04,
    ]

    private static let matrix: [Double] = {
        var table = [Double](repeating: 0, count: 16 * 8)
        for k in 0..<16 {
            for i in 0..<8 {
                table[k * 8 + i] = cos((Double(i) + 0.5) * Double(k + 4) * Double.pi / 8)
            }
        }
        return table
    }()

    private var history = [Double](repeating: 0, count: 160)

    func reset() {
        history = [Double](repeating: 0, count: 160)
    }

    static func checksum(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0x0f
        for byte in bytes {
            for shift in stride(from: 7, through: 0, by: -1) {
                let bit = ((crc >> 7) ^ (byte >> UInt8(shift))) & 1
                crc = crc << 1
                if bit == 1 { crc ^= 0x1d }
            }
        }
        return crc
    }

    static func allocation(_ scale: [Int]) -> [Int] {
        let need = (0..<8).map { band -> Int in
            if scale[band] == 0 { return -5 }
            let loudness = scale[band] - loudnessOffset[band]
            return loudness > 0 ? loudness / 2 : loudness
        }
        var used = 0
        var slice = 0
        var level = max(0, need.max() ?? 0) + 1
        repeat {
            level -= 1
            used += slice
            slice = 0
            for value in need {
                if value > level + 1 && value < level + 16 {
                    slice += 1
                } else if value == level + 1 {
                    slice += 2
                }
            }
        } while used + slice < bitpool
        if used + slice == bitpool {
            used += slice
            level -= 1
        }
        var bits = need.map { $0 < level + 2 ? 0 : min($0 - level, 16) }
        var band = 0
        while used < bitpool && band < 8 {
            if bits[band] >= 2 && bits[band] < 16 {
                bits[band] += 1
                used += 1
            } else if need[band] == level + 1 && bitpool > used + 1 {
                bits[band] = 2
                used += 2
            }
            band += 1
        }
        band = 0
        while used < bitpool && band < 8 {
            if bits[band] < 16 {
                bits[band] += 1
                used += 1
            }
            band += 1
        }
        return bits
    }

    /// Returns 80 samples, or nil when the packet isn't a valid frame.
    func decode(_ frame: [UInt8]) -> [Int16]? {
        guard frame.count == MouseAudioDecoder.frameBytes else { return nil }
        guard MouseAudioDecoder.checksum([0x11, 0x0c] + frame[1..<5]) == frame[0] else { return nil }

        let scale = (0..<8).map { Int((frame[1 + $0 / 2] >> UInt8($0 % 2 == 0 ? 4 : 0)) & 15) }
        let bits = MouseAudioDecoder.allocation(scale)
        var bitPosition = 40
        func read(_ count: Int) -> Int {
            var value = 0
            for _ in 0..<count {
                let byte = bitPosition / 8
                let bit = byte < frame.count ? Int(frame[byte] >> UInt8(7 - bitPosition % 8)) & 1 : 0
                value = value << 1 | bit
                bitPosition += 1
            }
            return value
        }

        var output = [Int16]()
        output.reserveCapacity(MouseAudioDecoder.samplesPerFrame)
        var bands = [Double](repeating: 0, count: 8)
        let window = MouseAudioDecoder.window
        let matrix = MouseAudioDecoder.matrix

        for _ in 0..<MouseAudioDecoder.blocks {
            for band in 0..<8 {
                if bits[band] == 0 {
                    bands[band] = 0
                } else {
                    let levels = Double((1 << bits[band]) - 1)
                    bands[band] = Double(1 << (scale[band] + 1)) * ((Double(read(bits[band])) * 2 + 1) / levels - 1)
                }
            }
            history.replaceSubrange(16..<160, with: Array(history[0..<144]))
            for k in 0..<16 {
                var sum = 0.0
                for i in 0..<8 { sum += matrix[k * 8 + i] * bands[i] }
                history[k] = sum
            }
            for j in 0..<8 {
                var sum = 0.0
                for i in 0..<5 {
                    sum += history[i * 32 + j] * window[i * 16 + j]
                    sum += history[i * 32 + 24 + j] * window[i * 16 + 8 + j]
                }
                output.append(Int16(max(-32768, min(32767, (-8 * sum).rounded()))))
            }
        }
        return output
    }
}
