import Foundation

/// Mirrors `protos/client.proto` from mkckr0/audio-share (v0.3.x).
/// Zero-dependency proto3 wire decoder for `AudioFormat`.
struct AudioShareFormat: Equatable, Sendable {
    enum Encoding: Int, Sendable {
        case invalid = 0
        case pcmFloat = 1   // 32-bit float LE
        case pcm8Bit = 2    // 8-bit unsigned PCM
        case pcm16Bit = 3   // 16-bit signed LE
        case pcm24Bit = 4   // 24-bit packed signed LE
        case pcm32Bit = 5   // 32-bit signed LE

        var bytesPerSample: Int {
            switch self {
            case .invalid: return 0
            case .pcmFloat: return 4
            case .pcm8Bit: return 1
            case .pcm16Bit: return 2
            case .pcm24Bit: return 3
            case .pcm32Bit: return 4
            }
        }

        var displayName: String {
            switch self {
            case .invalid: return "Invalid"
            case .pcmFloat: return "32-bit Float"
            case .pcm8Bit: return "8-bit PCM"
            case .pcm16Bit: return "16-bit PCM"
            case .pcm24Bit: return "24-bit PCM"
            case .pcm32Bit: return "32-bit PCM"
            }
        }
    }

    let encoding: Encoding
    let channels: Int
    let sampleRate: Int

    var frameSizeBytes: Int {
        encoding.bytesPerSample * channels
    }

    var summaryText: String {
        let khz = String(format: "%.1f kHz", Double(sampleRate) / 1000.0)
        let ch = channels == 1 ? "Mono" : (channels == 2 ? "Stereo" : "\(channels)ch")
        return "\(encoding.displayName) • \(khz) • \(ch)"
    }

    enum DecodeError: LocalizedError {
        case truncatedVarint
        case invalidEncoding(Int)
        case invalidChannels(Int)
        case invalidSampleRate(Int)
        case unsupportedWireType(UInt64)

        var errorDescription: String? {
            switch self {
            case .truncatedVarint: return "Malformed AudioFormat protobuf (truncated varint)."
            case .invalidEncoding(let v): return "Unsupported PCM encoding id: \(v)."
            case .invalidChannels(let v): return "Invalid channel count: \(v)."
            case .invalidSampleRate(let v): return "Invalid sample rate: \(v)."
            case .unsupportedWireType(let t): return "Unsupported protobuf wire type: \(t)."
            }
        }
    }

    /// Decodes a proto3 `AudioFormat` message:
    ///   field 1 (varint): encoding
    ///   field 2 (varint): channels
    ///   field 3 (varint): sample_rate
    static func decode(from data: Data) throws -> AudioShareFormat {
        var index = data.startIndex
        var rawEncoding = 0
        var channels = 0
        var sampleRate = 0

        func readVarint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while index < data.endIndex {
                let byte = data[index]
                index = data.index(after: index)
                result |= UInt64(byte & 0x7F) << shift
                if (byte & 0x80) == 0 {
                    return result
                }
                shift += 7
                if shift >= 64 {
                    throw DecodeError.truncatedVarint
                }
            }
            throw DecodeError.truncatedVarint
        }

        while index < data.endIndex {
            let tag = try readVarint()
            let fieldNumber = tag >> 3
            let wireType = tag & 0x07

            switch wireType {
            case 0: // Varint
                let val = try readVarint()
                switch fieldNumber {
                case 1: rawEncoding = Int(Int32(bitPattern: UInt32(truncatingIfNeeded: val)))
                case 2: channels = Int(Int32(bitPattern: UInt32(truncatingIfNeeded: val)))
                case 3: sampleRate = Int(Int32(bitPattern: UInt32(truncatingIfNeeded: val)))
                default: break
                }
            case 2: // Length-delimited (skip unknown future fields gracefully)
                let len = Int(try readVarint())
                guard let nextIdx = data.index(index, offsetBy: len, limitedBy: data.endIndex) else {
                    throw DecodeError.truncatedVarint
                }
                index = nextIdx
            case 5: // 32-bit
                guard let nextIdx = data.index(index, offsetBy: 4, limitedBy: data.endIndex) else {
                    throw DecodeError.truncatedVarint
                }
                index = nextIdx
            case 1: // 64-bit
                guard let nextIdx = data.index(index, offsetBy: 8, limitedBy: data.endIndex) else {
                    throw DecodeError.truncatedVarint
                }
                index = nextIdx
            default:
                throw DecodeError.unsupportedWireType(wireType)
            }
        }

        guard let encoding = Encoding(rawValue: rawEncoding), encoding != .invalid else {
            throw DecodeError.invalidEncoding(rawEncoding)
        }
        guard channels >= 1 && channels <= 8 else {
            throw DecodeError.invalidChannels(channels)
        }
        guard sampleRate >= 8000 && sampleRate <= 384000 else {
            throw DecodeError.invalidSampleRate(sampleRate)
        }

        return AudioShareFormat(encoding: encoding, channels: channels, sampleRate: sampleRate)
    }
}

/// Wire commands matching `NetClient.CMD` & `server-core/src/network_manager.hpp` (uint32 LE).
enum AudioShareCommand: UInt32, Sendable {
    case none = 0
    case getFormat = 1
    case startPlay = 2
    case heartbeat = 3
}
