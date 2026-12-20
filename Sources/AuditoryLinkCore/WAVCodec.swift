import Foundation

/// 16-bit PCM WAV encoder (48 kHz stereo, little-endian, 44-byte canonical header).
public enum WAVEncoder {
    public static let headerBytes = 44

    public static func quantize(_ x: Float) -> Int16 {
        if x.isNaN { return 0 }
        if x >= 1.0 { return 32767 }
        if x <= -1.0 { return -32768 }
        let scaled = (Double(x) * 32767.0).rounded()
        return Int16(max(-32768.0, min(32767.0, scaled)))
    }

    public static func encode16(left: [Float], right: [Float], sampleRate: Int = ALSampleRate) -> Data {
        let frames = min(left.count, right.count)
        let dataBytes = frames * ALChannels * 2
        var out = Data()
        out.reserveCapacity(headerBytes + dataBytes)

        appendASCII(&out, "RIFF")
        appendU32LE(&out, UInt32(36 + dataBytes))
        appendASCII(&out, "WAVE")
        appendASCII(&out, "fmt ")
        appendU32LE(&out, 16)                               // fmt chunk size
        appendU16LE(&out, 1)                                // PCM
        appendU16LE(&out, UInt16(ALChannels))               // channels
        appendU32LE(&out, UInt32(sampleRate))               // sample rate
        appendU32LE(&out, UInt32(sampleRate * ALChannels * 2)) // byte rate
        appendU16LE(&out, UInt16(ALChannels * 2))           // block align
        appendU16LE(&out, 16)                               // bits per sample
        appendASCII(&out, "data")
        appendU32LE(&out, UInt32(dataBytes))

        var samples = [Int16](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            samples[i * 2] = quantize(left[i])
            samples[i * 2 + 1] = quantize(right[i])
        }
        samples.withUnsafeBufferPointer { ptr in
            out.append(UnsafeBufferPointer(start: UnsafeRawPointer(ptr.baseAddress!).assumingMemoryBound(to: UInt8.self), count: frames * 4))
        }
        return out
    }

    static func appendASCII(_ data: inout Data, _ s: String) {
        data.append(contentsOf: Array(s.utf8))
    }
    static func appendU16LE(_ data: inout Data, _ v: UInt16) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
    }
    static func appendU32LE(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8((v >> 16) & 0xFF))
        data.append(UInt8((v >> 24) & 0xFF))
    }
}

public struct DecodedWAV {
    public let sampleRate: Int
    public let channels: Int
    public let bitsPerSample: Int
    public let frames: Int
    public let left: [Float]
    public let right: [Float]
}

public enum WAVDecodeError: Error, CustomStringConvertible {
    case notRIFF
    case unsupportedFormat(String)
    case noData
    public var description: String {
        switch self {
        case .notRIFF: return "not a RIFF/WAVE file"
        case .unsupportedFormat(let s): return "unsupported WAV format: \(s)"
        case .noData: return "missing data chunk"
        }
    }
}

/// Minimal WAV decoder used by the synthetic test source (PCM 16-bit and IEEE float 32-bit, mono/stereo).
public enum WAVDecoder {
    public static func decode(_ data: Data) throws -> DecodedWAV {
        let bytes = [UInt8](data)
        guard bytes.count >= 12,
              String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
              String(bytes: bytes[8..<12], encoding: .ascii) == "WAVE" else {
            throw WAVDecodeError.notRIFF
        }
        var offset = 12
        var formatTag = 0
        var channels = 0
        var sampleRate = 0
        var bits = 0
        var dataRange: Range<Int>? = nil

        while offset + 8 <= bytes.count {
            let id = String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii) ?? ""
            let size = Int(u32(bytes, offset + 4))
            let bodyStart = offset + 8
            let bodyEnd = min(bytes.count, bodyStart + size)
            if id == "fmt ", bodyEnd - bodyStart >= 16 {
                formatTag = Int(u16(bytes, bodyStart))
                channels = Int(u16(bytes, bodyStart + 2))
                sampleRate = Int(u32(bytes, bodyStart + 4))
                bits = Int(u16(bytes, bodyStart + 14))
            } else if id == "data" {
                dataRange = bodyStart..<bodyEnd
            }
            offset = bodyStart + size + (size % 2)
        }

        guard let range = dataRange else { throw WAVDecodeError.noData }
        guard channels == 1 || channels == 2 else { throw WAVDecodeError.unsupportedFormat("channels=\(channels)") }
        guard sampleRate > 0 else { throw WAVDecodeError.unsupportedFormat("sampleRate=\(sampleRate)") }

        var left: [Float] = []
        var right: [Float] = []
        let bytesPerSample = bits / 8
        guard bytesPerSample > 0 else { throw WAVDecodeError.unsupportedFormat("bits=\(bits)") }
        let frameBytes = bytesPerSample * channels
        let frames = (range.upperBound - range.lowerBound) / frameBytes
        left.reserveCapacity(frames)
        right.reserveCapacity(frames)

        if formatTag == 1 && bits == 16 {
            var pos = range.lowerBound
            for _ in 0..<frames {
                let l = Float(Int16(bitPattern: u16(bytes, pos))) / 32768.0
                let r: Float = channels == 2 ? Float(Int16(bitPattern: u16(bytes, pos + 2))) / 32768.0 : l
                left.append(l)
                right.append(r)
                pos += frameBytes
            }
        } else if formatTag == 3 && bits == 32 {
            var pos = range.lowerBound
            for _ in 0..<frames {
                let l = Float(bitPattern: u32(bytes, pos))
                let r: Float = channels == 2 ? Float(bitPattern: u32(bytes, pos + 4)) : l
                left.append(l)
                right.append(r)
                pos += frameBytes
            }
        } else if formatTag == 1 && bits == 24 {
            var pos = range.lowerBound
            for _ in 0..<frames {
                left.append(float24(bytes, pos))
                right.append(channels == 2 ? float24(bytes, pos + 3) : float24(bytes, pos))
                pos += frameBytes
            }
        } else {
            throw WAVDecodeError.unsupportedFormat("formatTag=\(formatTag) bits=\(bits)")
        }
        return DecodedWAV(sampleRate: sampleRate, channels: channels, bitsPerSample: bits, frames: frames, left: left, right: right)
    }

    private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 {
        return UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }
    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        return UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }
    private static func float24(_ b: [UInt8], _ o: Int) -> Float {
        var v: Int32 = Int32(b[o]) | (Int32(b[o + 1]) << 8) | (Int32(b[o + 2]) << 16)
        if v & 0x800000 != 0 { v |= ~0xFFFFFF }
        return Float(v) / 8388608.0
    }

    /// Linear resample of a decoded WAV to 48 kHz (used by the synthetic test feeder only).
    public static func resampledTo48k(_ wav: DecodedWAV) -> DecodedWAV {
        if wav.sampleRate == ALSampleRate { return wav }
        let ratio = Double(wav.sampleRate) / Double(ALSampleRate)
        let outFrames = max(1, Int(Double(wav.frames) / ratio))
        var l = [Float](repeating: 0, count: outFrames)
        var r = [Float](repeating: 0, count: outFrames)
        for i in 0..<outFrames {
            let pos = Double(i) * ratio
            let i0 = min(wav.frames - 1, Int(pos))
            let i1 = min(wav.frames - 1, i0 + 1)
            let frac = Float(pos - Double(i0))
            l[i] = wav.left[i0] + (wav.left[i1] - wav.left[i0]) * frac
            r[i] = wav.right[i0] + (wav.right[i1] - wav.right[i0]) * frac
        }
        return DecodedWAV(sampleRate: ALSampleRate, channels: 2, bitsPerSample: wav.bitsPerSample, frames: outFrames, left: l, right: r)
    }
}
