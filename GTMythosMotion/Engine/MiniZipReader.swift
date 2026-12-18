import Foundation
import Compression

enum MiniZipError: LocalizedError {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case decompressionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive: return "Invalid or corrupted .gtmythos ZIP archive."
        case .unsupportedCompression(let m): return "Unsupported ZIP compression method (\(m))."
        case .decompressionFailed(let name): return "Failed decompressing \(name)."
        }
    }
}

/// Pure-Swift zero-dependency ZIP archive unpacker using Apple's built-in Compression framework.
enum MiniZipReader {
    static func unzip(archiveURL: URL, to destinationDir: URL) throws {
        let data = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        let bytes = [UInt8](data)
        let count = bytes.count
        guard count >= 22 else { throw MiniZipError.invalidArchive }

        // Locate End of Central Directory (EOCD: 0x06054b50) scanning backward
        let minOffset = max(0, count - 65557)
        var eocdOffset = -1
        var i = count - 22
        while i >= minOffset {
            if bytes[i] == 0x50 && bytes[i+1] == 0x4b && bytes[i+2] == 0x05 && bytes[i+3] == 0x06 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard eocdOffset >= 0 else { throw MiniZipError.invalidArchive }

        let totalEntries = Int(readUInt16(bytes, eocdOffset + 10))
        let cdOffset = Int(readUInt32(bytes, eocdOffset + 16))

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        var cursor = cdOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= count,
                  bytes[cursor] == 0x50, bytes[cursor+1] == 0x4b,
                  bytes[cursor+2] == 0x01, bytes[cursor+3] == 0x02 else {
                throw MiniZipError.invalidArchive
            }

            let method = readUInt16(bytes, cursor + 10)
            let compressedSize = Int(readUInt32(bytes, cursor + 20))
            let uncompressedSize = Int(readUInt32(bytes, cursor + 24))
            let nameLen = Int(readUInt16(bytes, cursor + 28))
            let extraLen = Int(readUInt16(bytes, cursor + 30))
            let commentLen = Int(readUInt16(bytes, cursor + 32))
            let localHeaderOffset = Int(readUInt32(bytes, cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLen <= count else { throw MiniZipError.invalidArchive }
            let rawName = String(bytes: bytes[nameStart..<(nameStart + nameLen)], encoding: .utf8) ?? ""
            cursor = nameStart + nameLen + extraLen + commentLen

            // Skip macOS metadata & path traversal
            if rawName.isEmpty || rawName.hasPrefix("__MACOSX/") || rawName.contains("..") {
                continue
            }

            let outURL = destinationDir.appendingPathComponent(rawName)
            if rawName.hasSuffix("/") {
                try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
                continue
            }

            try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            // Read Local File Header
            guard localHeaderOffset + 30 <= count,
                  bytes[localHeaderOffset] == 0x50, bytes[localHeaderOffset+1] == 0x4b,
                  bytes[localHeaderOffset+2] == 0x03, bytes[localHeaderOffset+3] == 0x04 else {
                throw MiniZipError.invalidArchive
            }
            let localNameLen = Int(readUInt16(bytes, localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16(bytes, localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compressedSize
            guard dataEnd <= count else { throw MiniZipError.invalidArchive }

            if method == 0 {
                // STORED
                let fileData = data.subdata(in: dataStart..<dataEnd)
                try fileData.write(to: outURL, options: .atomic)
            } else if method == 8 {
                // Raw DEFLATE (COMPRESSION_ZLIB in Apple Compression decodes raw deflate)
                let dstCapacity = max(uncompressedSize, 64)
                var dstBuffer = [UInt8](repeating: 0, count: dstCapacity)
                let decodedSize: Int = bytes.withUnsafeBufferPointer { srcBuf in
                    guard let base = srcBuf.baseAddress else { return 0 }
                    return compression_decode_buffer(
                        &dstBuffer,
                        dstCapacity,
                        base.advanced(by: dataStart),
                        compressedSize,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
                guard decodedSize > 0 || uncompressedSize == 0 else {
                    throw MiniZipError.decompressionFailed(rawName)
                }
                let outData = Data(dstBuffer.prefix(decodedSize))
                try outData.write(to: outURL, options: .atomic)
            } else {
                throw MiniZipError.unsupportedCompression(method)
            }
        }
    }

    private static func readUInt16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o+1]) << 8)
    }

    private static func readUInt32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o+1]) << 8) | (UInt32(b[o+2]) << 16) | (UInt32(b[o+3]) << 24)
    }
}
