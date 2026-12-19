import Foundation
import Compression

enum MiniZipError: LocalizedError {
    case invalidArchive(String)
    case unsupportedCompression(UInt16, String)
    case decompressionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): return "Invalid or corrupted .gtmythos ZIP archive (\(detail))."
        case .unsupportedCompression(let m, let name): return "Unsupported ZIP compression method (\(m)) for \(name)."
        case .decompressionFailed(let name): return "Failed decompressing \(name)."
        }
    }
}

/// Pure-Swift zero-dependency ZIP archive unpacker using Apple's built-in Compression framework.
/// Supports STORED (0) and streaming DEFLATE (8) entries safely without relying on uncompressedSize capacity guesses.
enum MiniZipReader {
    static func hasZipMagicBytes(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 4), header.count >= 4 else { return false }
        let b = [UInt8](header)
        let isLocalHeader = (b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x03 && b[3] == 0x04)
        let isEmptyArchive = (b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x05 && b[3] == 0x06)
        let isSpannedArchive = (b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x07 && b[3] == 0x08)
        return isLocalHeader || isEmptyArchive || isSpannedArchive
    }

    static func unzip(archiveURL: URL, to destinationDir: URL) throws {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        let bytes = [UInt8](data)
        let count = bytes.count
        guard count >= 22 else {
            throw MiniZipError.invalidArchive("file too small: \(count) bytes")
        }

        // Locate End of Central Directory (EOCD: 0x06054b50) scanning backward
        let minOffset = max(0, count - 65557)
        var eocdOffset = -1
        var i = count - 22
        while i >= minOffset {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                let commentLen = Int(readUInt16(bytes, i + 20))
                if i + 22 + commentLen <= count {
                    eocdOffset = i
                    break
                }
            }
            i -= 1
        }
        guard eocdOffset >= 0 else {
            throw MiniZipError.invalidArchive("EOCD record not found")
        }

        let totalEntries = Int(readUInt16(bytes, eocdOffset + 10))
        let cdOffset = Int(readUInt32(bytes, eocdOffset + 16))
        guard cdOffset >= 0 && cdOffset <= count else {
            throw MiniZipError.invalidArchive("central directory offset out of bounds")
        }

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        var cursor = cdOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= count,
                  bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4B,
                  bytes[cursor + 2] == 0x01, bytes[cursor + 3] == 0x02 else {
                throw MiniZipError.invalidArchive("malformed central directory header")
            }

            let method = readUInt16(bytes, cursor + 10)
            let compressedSize = Int(readUInt32(bytes, cursor + 20))
            let uncompressedSize = Int(readUInt32(bytes, cursor + 24))
            let nameLen = Int(readUInt16(bytes, cursor + 28))
            let extraLen = Int(readUInt16(bytes, cursor + 30))
            let commentLen = Int(readUInt16(bytes, cursor + 32))
            let localHeaderOffset = Int(readUInt32(bytes, cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLen <= count else {
                throw MiniZipError.invalidArchive("entry name truncated")
            }
            let rawName = String(bytes: bytes[nameStart..<(nameStart + nameLen)], encoding: .utf8)
                ?? String(bytes: bytes[nameStart..<(nameStart + nameLen)], encoding: .isoLatin1)
                ?? ""
            cursor = nameStart + nameLen + extraLen + commentLen

            // Skip macOS metadata, AppleDouble files, and path traversal
            let normalizedName = rawName.replacingOccurrences(of: "\\", with: "/")
            let lastComponent = (normalizedName as NSString).lastPathComponent
            if normalizedName.isEmpty
                || normalizedName.hasPrefix("__MACOSX/")
                || normalizedName.contains("/__MACOSX/")
                || lastComponent.hasPrefix("._")
                || normalizedName.hasPrefix("/")
                || normalizedName.contains("..") {
                continue
            }

            let outURL = destinationDir.appendingPathComponent(normalizedName)
            if normalizedName.hasSuffix("/") {
                try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
                continue
            }

            try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            // Read Local File Header
            guard localHeaderOffset + 30 <= count,
                  bytes[localHeaderOffset] == 0x50, bytes[localHeaderOffset + 1] == 0x4B,
                  bytes[localHeaderOffset + 2] == 0x03, bytes[localHeaderOffset + 3] == 0x04 else {
                throw MiniZipError.invalidArchive("malformed local header for \(normalizedName)")
            }
            let localNameLen = Int(readUInt16(bytes, localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16(bytes, localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compressedSize
            guard dataStart >= 0 && dataEnd >= dataStart && dataEnd <= count else {
                throw MiniZipError.invalidArchive("compressed payload out of bounds for \(normalizedName)")
            }

            if method == 0 {
                // STORED
                let fileData = data.subdata(in: dataStart..<dataEnd)
                try fileData.write(to: outURL, options: .atomic)
            } else if method == 8 {
                // Streaming raw DEFLATE via Apple Compression (COMPRESSION_ZLIB decodes raw RFC 1951 deflate)
                if compressedSize == 0 && uncompressedSize == 0 {
                    try Data().write(to: outURL, options: .atomic)
                    continue
                }
                let outData = try inflateRawDeflate(
                    bytes: bytes,
                    offset: dataStart,
                    length: compressedSize,
                    expectedSize: uncompressedSize,
                    entryName: normalizedName
                )
                try outData.write(to: outURL, options: .atomic)
            } else {
                throw MiniZipError.unsupportedCompression(method, normalizedName)
            }
        }
    }

    private static func inflateRawDeflate(
        bytes: [UInt8],
        offset: Int,
        length: Int,
        expectedSize: Int,
        entryName: String
    ) throws -> Data {
        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>.allocate(capacity: 1),
            dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
            src_size: 0,
            state: nil
        )
        let dummyDst = stream.dst_ptr
        defer { dummyDst.deallocate() }

        let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            throw MiniZipError.decompressionFailed(entryName)
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 65_536
        var outChunk = [UInt8](repeating: 0, count: chunkSize)
        var result = Data()
        if expectedSize > 0 && expectedSize < 128 * 1024 * 1024 {
            result.reserveCapacity(expectedSize)
        }

        var decodeError = false
        bytes.withUnsafeBufferPointer { srcBuf in
            guard let srcBase = srcBuf.baseAddress else {
                decodeError = true
                return
            }
            stream.src_ptr = srcBase.advanced(by: offset)
            stream.src_size = length

            var status = COMPRESSION_STATUS_OK
            while status == COMPRESSION_STATUS_OK {
                outChunk.withUnsafeMutableBufferPointer { dstBuf in
                    guard let dstBase = dstBuf.baseAddress else {
                        status = COMPRESSION_STATUS_ERROR
                        return
                    }
                    stream.dst_ptr = dstBase
                    stream.dst_size = chunkSize
                    let flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                    status = compression_stream_process(&stream, flags)
                    let produced = chunkSize - stream.dst_size
                    if produced > 0 {
                        result.append(dstBase, count: produced)
                    }
                }
                if status == COMPRESSION_STATUS_ERROR {
                    decodeError = true
                    break
                }
                if status == COMPRESSION_STATUS_END {
                    break
                }
            }
        }

        if decodeError || (result.isEmpty && expectedSize > 0) {
            throw MiniZipError.decompressionFailed(entryName)
        }
        return result
    }

    private static func readUInt16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readUInt32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }
}
