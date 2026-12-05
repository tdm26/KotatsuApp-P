import Compression
import Foundation

/// Minimal ZIP support for backups and CBZ files: reads stored and deflated entries,
/// writes stored (uncompressed) entries. ZIP64 is not supported.
enum ZipError: LocalizedError {
    case notAZip
    case unsupported(String)
    case corrupt(String)

    var errorDescription: String? {
        switch self {
        case .notAZip: return "This file is not a ZIP archive."
        case .unsupported(let what): return "This archive uses \(what), which isn't supported."
        case .corrupt(let what): return "The archive is damaged (\(what))."
        }
    }
}

struct ZipEntry: Sendable {
    let name: String
    let method: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
    var isDirectory: Bool { name.hasSuffix("/") }
}

struct ZipReader {
    let data: Data
    let entries: [ZipEntry]

    init(data: Data) throws {
        self.data = data
        entries = try Self.readCentralDirectory(data)
    }

    init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    func entry(named name: String) -> ZipEntry? {
        entries.first { $0.name == name } ?? entries.first { $0.name.lowercased() == name.lowercased() }
    }

    func contents(of entry: ZipEntry) throws -> Data {
        let base = entry.localHeaderOffset
        guard base + 30 <= data.count, data.uint32(at: base) == 0x04034b50 else { throw ZipError.corrupt("local header") }
        let nameLength = Int(data.uint16(at: base + 26))
        let extraLength = Int(data.uint16(at: base + 28))
        let start = base + 30 + nameLength + extraLength
        guard start + entry.compressedSize <= data.count else { throw ZipError.corrupt("entry size") }
        let raw = data.subdata(in: start..<(start + entry.compressedSize))
        switch entry.method {
        case 0:
            return raw
        case 8:
            return try Self.inflate(raw, expectedSize: entry.uncompressedSize)
        default:
            throw ZipError.unsupported("compression method \(entry.method)")
        }
    }

    private static func readCentralDirectory(_ data: Data) throws -> [ZipEntry] {
        guard data.count >= 22 else { throw ZipError.notAZip }
        // The end-of-central-directory record is in the last 64 KB + 22 bytes.
        let lowest = max(0, data.count - 65_557)
        var eocd = -1
        var position = data.count - 22
        while position >= lowest {
            if data.uint32(at: position) == 0x06054b50 { eocd = position; break }
            position -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let count = Int(data.uint16(at: eocd + 10))
        var offset = Int(data.uint32(at: eocd + 16))
        if offset == 0xFFFFFFFF { throw ZipError.unsupported("ZIP64") }
        var entries: [ZipEntry] = []
        for _ in 0..<count {
            guard offset + 46 <= data.count, data.uint32(at: offset) == 0x02014b50 else { throw ZipError.corrupt("central directory") }
            let flags = data.uint16(at: offset + 8)
            let method = data.uint16(at: offset + 10)
            let compressed = Int(data.uint32(at: offset + 20))
            let uncompressed = Int(data.uint32(at: offset + 24))
            let nameLength = Int(data.uint16(at: offset + 28))
            let extraLength = Int(data.uint16(at: offset + 30))
            let commentLength = Int(data.uint16(at: offset + 32))
            let localOffset = Int(data.uint32(at: offset + 42))
            guard offset + 46 + nameLength <= data.count else { throw ZipError.corrupt("file name") }
            let nameData = data.subdata(in: (offset + 46)..<(offset + 46 + nameLength))
            let utf8 = flags & 0x0800 != 0
            let name = (utf8 ? String(data: nameData, encoding: .utf8) : String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1)) ?? ""
            if flags & 0x1 != 0 { throw ZipError.unsupported("encryption") }
            entries.append(ZipEntry(name: name, method: method, compressedSize: compressed, uncompressedSize: uncompressed, localHeaderOffset: localOffset))
            offset += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    /// Raw DEFLATE (Apple's COMPRESSION_ZLIB is raw deflate without a zlib header).
    static func inflate(_ input: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        var output = Data(count: expectedSize)
        let written = output.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, expectedSize,
                    source.bindMemory(to: UInt8.self).baseAddress!, input.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written == expectedSize else { throw ZipError.corrupt("deflate data") }
        return output
    }
}

/// Writes a ZIP with stored entries, readable by Android's ZipInputStream.
struct ZipWriter {
    private var body = Data()
    private var central = Data()
    private var count: UInt16 = 0

    mutating func add(name: String, data: Data, date: Date = Date()) {
        let nameData = Data(name.utf8)
        let crc = CRC32.checksum(data)
        let (dosTime, dosDate) = Self.dosDateTime(date)
        let offset = UInt32(body.count)

        var local = Data()
        local.append(le32: 0x04034b50)
        local.append(le16: 20)            // version needed
        local.append(le16: 0x0800)        // UTF-8 names
        local.append(le16: 0)             // stored
        local.append(le16: dosTime)
        local.append(le16: dosDate)
        local.append(le32: crc)
        local.append(le32: UInt32(data.count))
        local.append(le32: UInt32(data.count))
        local.append(le16: UInt16(nameData.count))
        local.append(le16: 0)
        local.append(nameData)
        body.append(local)
        body.append(data)

        central.append(le32: 0x02014b50)
        central.append(le16: 20)          // version made by
        central.append(le16: 20)
        central.append(le16: 0x0800)
        central.append(le16: 0)
        central.append(le16: dosTime)
        central.append(le16: dosDate)
        central.append(le32: crc)
        central.append(le32: UInt32(data.count))
        central.append(le32: UInt32(data.count))
        central.append(le16: UInt16(nameData.count))
        central.append(le16: 0)           // extra
        central.append(le16: 0)           // comment
        central.append(le16: 0)           // disk
        central.append(le16: 0)           // internal attributes
        central.append(le32: 0)           // external attributes
        central.append(le32: offset)
        central.append(nameData)
        count += 1
    }

    func finish() -> Data {
        var out = body
        let centralOffset = UInt32(out.count)
        out.append(central)
        out.append(le32: 0x06054b50)
        out.append(le16: 0)
        out.append(le16: 0)
        out.append(le16: count)
        out.append(le16: count)
        out.append(le32: UInt32(central.count))
        out.append(le32: centralOffset)
        out.append(le16: 0)
        return out
    }

    private static func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let hour: Int = parts.hour ?? 0
        let minute: Int = parts.minute ?? 0
        let second: Int = parts.second ?? 0
        let year: Int = max(0, (parts.year ?? 1980) - 1980)
        let month: Int = parts.month ?? 1
        let dayOfMonth: Int = parts.day ?? 1
        let timeBits: Int = (hour << 11) | (minute << 5) | (second / 2)
        let dayBits: Int = (year << 9) | (month << 5) | dayOfMonth
        let time = UInt16(truncatingIfNeeded: timeBits)
        let day = UInt16(truncatingIfNeeded: dayBits)
        return (time, day)
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 != 0 ? 0xEDB88320 ^ (value >> 1) : value >> 1 }
        return value
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }
}

extension Data {
    func uint16(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        return UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        return (0..<4).reduce(UInt32(0)) { $0 | UInt32(self[startIndex + offset + $1]) << (8 * UInt32($1)) }
    }

    mutating func append(le16 value: UInt16) {
        append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8)])
    }

    mutating func append(le32 value: UInt32) {
        append(contentsOf: (0..<4).map { UInt8((value >> (8 * UInt32($0))) & 0xFF) })
    }
}
