import Compression
import Foundation

/// Minimal ZIP extractor (stored + deflate), enough for Chrome extension
/// packages. Uses Apple's Compression framework (COMPRESSION_ZLIB = raw DEFLATE).
enum ZipArchive {
    enum ZipError: LocalizedError {
        case notAZip, corrupt(String), unsupported(String)
        var errorDescription: String? {
            switch self {
            case .notAZip: return "ZIPファイルではありません"
            case .corrupt(let s): return "ZIPが壊れています: \(s)"
            case .unsupported(let s): return "未対応のZIP形式です: \(s)"
            }
        }
    }

    static let maxEntries = 20_000
    static let maxFileSize = 64 << 20      // 64 MB per file
    static let maxTotalSize = 256 << 20    // 256 MB per extension

    static func extract(_ data: Data, to destination: URL) throws {
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }

        // End of central directory record: search backwards for 0x06054b50.
        guard bytes.count >= 22 else { throw ZipError.notAZip }
        var eocd = -1
        var i = bytes.count - 22
        let lowest = max(0, bytes.count - 22 - 65_535)
        while i >= lowest {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let entryCount = u16(eocd + 10)
        guard entryCount <= maxEntries else { throw ZipError.unsupported("too many files (\(entryCount))") }
        var p = u32(eocd + 16)
        var totalSize = 0

        let fm = FileManager.default
        let root = destination.standardizedFileURL
        for _ in 0..<entryCount {
            guard p + 46 <= bytes.count, u32(p) == 0x0201_4b50 else { throw ZipError.corrupt("central directory") }
            let method = u16(p + 10)
            let compSize = u32(p + 20)
            let size = u32(p + 24)
            let nameLen = u16(p + 28)
            let extraLen = u16(p + 30)
            let commentLen = u16(p + 32)
            let localOffset = u32(p + 42)
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            p += 46 + nameLen + extraLen + commentLen

            // Refuse absolute paths and "..": never write outside destination.
            let parts = name.split(separator: "/")
            if name.hasPrefix("/") || parts.contains("..") { throw ZipError.corrupt("unsafe path \(name)") }
            let target = root.appendingPathComponent(name).standardizedFileURL
            guard target.path.hasPrefix(root.path + "/") else { throw ZipError.corrupt("unsafe path \(name)") }
            // Refuse zip bombs: sizes come from the archive and are checked
            // before any memory is allocated.
            totalSize += size
            guard size <= maxFileSize, totalSize <= maxTotalSize else { throw ZipError.unsupported("archive too large") }

            if name.hasSuffix("/") {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard u32(localOffset) == 0x0403_4b50 else { throw ZipError.corrupt("local header") }
            let dataStart = localOffset + 30 + u16(localOffset + 26) + u16(localOffset + 28)
            guard dataStart + compSize <= bytes.count else { throw ZipError.corrupt("entry size") }
            let compressed = Array(bytes[dataStart..<(dataStart + compSize)])

            let content: [UInt8]
            switch method {
            case 0:
                content = compressed
            case 8:
                if size == 0 { content = [] } else {
                    var out = [UInt8](repeating: 0, count: size)
                    let n = compressed.withUnsafeBufferPointer { src in
                        out.withUnsafeMutableBufferPointer { dst in
                            compression_decode_buffer(dst.baseAddress!, size, src.baseAddress!, compSize, nil, COMPRESSION_ZLIB)
                        }
                    }
                    guard n == size else { throw ZipError.corrupt("deflate \(name)") }
                    content = out
                }
            default:
                throw ZipError.unsupported("method \(method)")
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content).write(to: target)
        }
    }

    /// Returns the ZIP payload of a Chrome .crx (v2 or v3) file, or the data itself if it is a ZIP.
    static func zipPayload(ofCRX data: Data) throws -> Data {
        let b = [UInt8](data.prefix(16))
        guard b.count >= 4 else { throw ZipError.notAZip }
        if b[0] == 0x50 && b[1] == 0x4b { return data }  // "PK": already a zip
        guard b.count >= 16, b[0] == 0x43, b[1] == 0x72, b[2] == 0x32, b[3] == 0x34 else {  // "Cr24"
            throw ZipError.notAZip
        }
        func le(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 | Int(b[o + 2]) << 16 | Int(b[o + 3]) << 24 }
        let version = le(4)
        let offset: Int
        switch version {
        case 3: offset = 12 + le(8)
        case 2: offset = 16 + le(8) + le(12)
        default: throw ZipError.unsupported("CRX version \(version)")
        }
        guard offset < data.count else { throw ZipError.corrupt("crx header") }
        return data.subdata(in: (data.startIndex + offset)..<data.endIndex)
    }
}
