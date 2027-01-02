import Compression
import Foundation

/// Minimal ZIP support for backups and CBZ files: reads stored and deflated entries,
/// writes stored (uncompressed) entries. ZIP64 is not supported. Also reads TAR (CBT) files, as if all of it were stored.
enum ZipError: LocalizedError {
    case notAZip
    case unsupported(String)
    case packed
    case corrupt(String)
    case tooBig

    var errorDescription: String? {
        switch self {
        case .notAZip: return "This file is not a ZIP archive."
        case .unsupported(let what): return "This archive uses \(what), which isn't supported."
        case .packed: return "This RAR or 7z archive couldn't be opened. It may be damaged, need a password or be packed in a way the app can't read. Turning it into a CBZ helps, for example with Calibre on a computer."
        case .corrupt(let what): return "The archive is damaged (\(what))."
        case .tooBig: return "This is too much for one file. Pick fewer chapters."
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
    private let isTar: Bool

    init(data: Data) throws {
        self.data = data
        isTar = Self.text(data, at: 257, length: 5) == "ustar"
        if data.starts(with: Array("Rar!".utf8)) { throw ZipError.packed }
        entries = try isTar ? Self.readTar(data) : Self.readCentralDirectory(data)
    }

    init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    func entry(named name: String) -> ZipEntry? {
        entries.first { $0.name == name } ?? entries.first { $0.name.lowercased() == name.lowercased() }
    }

    func contents(of entry: ZipEntry) throws -> Data {
        let base = entry.localHeaderOffset
        if isTar {
            guard base + entry.compressedSize <= data.count else { throw ZipError.corrupt("entry size") }
            return data.subdata(in: (data.startIndex + base)..<(data.startIndex + base + entry.compressedSize))
        }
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

    /// The text of a fixed-size field, up to its first zero byte.
    private static func text(_ data: Data, at offset: Int, length: Int) -> String {
        guard offset + length <= data.count else { return "" }
        let field = data[(data.startIndex + offset)..<(data.startIndex + offset + length)].prefix { $0 != 0 }
        return String(data: field, encoding: .utf8) ?? String(data: field, encoding: .isoLatin1) ?? ""
    }

    /// Files are 512-byte headers, each followed by the file filled up to 512 bytes.
    private static func readTar(_ data: Data) throws -> [ZipEntry] {
        var entries: [ZipEntry] = []
        var offset = 0
        /// A name too long for its header comes in a block of its own before it.
        var longName: String?
        while offset + 512 <= data.count, data[data.startIndex + offset] != 0 {
            guard let size = Int(text(data, at: offset + 124, length: 12).trimmingCharacters(in: .whitespaces), radix: 8),
                  size >= 0, size <= data.count - offset - 512 else { throw ZipError.corrupt("file size") }
            let body = offset + 512
            switch data[data.startIndex + offset + 156] {
            case UInt8(ascii: "L"):
                longName = text(data, at: body, length: size)
            case UInt8(ascii: "x"):
                // Lines of "27 path=folder/picture.jpg".
                longName = text(data, at: body, length: size).split(separator: "\n")
                    .compactMap { line in line.range(of: " path=").map { String(line[$0.upperBound...]) } }.first ?? longName
            case 0, UInt8(ascii: "0"):
                let folder = text(data, at: offset + 257, length: 6) == "ustar" ? text(data, at: offset + 345, length: 155) : ""
                let name = longName ?? (folder.isEmpty ? "" : folder + "/") + text(data, at: offset, length: 100)
                entries.append(ZipEntry(name: name.hasPrefix("./") ? String(name.dropFirst(2)) : name, method: 0,
                                        compressedSize: size, uncompressedSize: size, localHeaderOffset: body))
                longName = nil
            default:
                longName = nil
            }
            offset = body + (size + 511) / 512 * 512
        }
        return entries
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
            let name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            if flags & 0x1 != 0 { throw ZipError.unsupported("encryption") }
            entries.append(ZipEntry(name: name, method: method, compressedSize: compressed, uncompressedSize: uncompressed, localHeaderOffset: localOffset))
            offset += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    /// Raw DEFLATE (Apple's COMPRESSION_ZLIB is raw deflate without a zlib header).
    static func inflate(_ input: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        // Deflate makes things at most 1,032 times smaller. A damaged file can claim any size.
        guard !input.isEmpty, expectedSize <= input.count * 1_040 + 1_024 else { throw ZipError.corrupt("deflate data") }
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
    private var directory = ZipDirectory()

    mutating func add(name: String, data: Data, date: Date = Date()) {
        body.append(directory.add(name: name, data: data, date: date))
        body.append(data)
    }

    func finish() -> Data { body + directory.end() }
}

/// The same, straight to a file, for more pictures than fit in memory.
final class ZipFileWriter {
    private let handle: FileHandle
    private var directory = ZipDirectory()

    init(url: URL) throws {
        try Data().write(to: url)
        handle = try FileHandle(forWritingTo: url)
    }

    func add(name: String, data: Data) throws {
        guard directory.hasRoom(for: data) else { throw ZipError.tooBig }
        try handle.write(contentsOf: directory.add(name: name, data: data, date: Date()))
        try handle.write(contentsOf: data)
    }

    func finish() throws {
        try handle.write(contentsOf: directory.end())
        try handle.close()
    }
}

/// Keeps track of what is in a ZIP while it's written.
private struct ZipDirectory {
    private var central = Data()
    private var count = 0
    private var offset = 0

    /// Plain ZIP files end at 4 GB and 65,535 entries.
    func hasRoom(for data: Data) -> Bool {
        count < Int(UInt16.max) && offset + data.count + central.count + 100_000 < Int(UInt32.max)
    }

    /// Notes an entry and returns the header that goes before its data.
    mutating func add(name: String, data: Data, date: Date) -> Data {
        let nameData = Data(name.utf8)
        let crc = CRC32.checksum(data)
        let (dosTime, dosDate) = Self.dosDateTime(date)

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
        central.append(le32: UInt32(offset))
        central.append(nameData)
        count += 1
        offset += local.count + data.count
        return local
    }

    /// Everything after the last entry.
    func end() -> Data {
        var out = central
        out.append(le32: 0x06054b50)
        out.append(le16: 0)
        out.append(le16: 0)
        out.append(le16: UInt16(count))
        out.append(le16: UInt16(count))
        out.append(le32: UInt32(central.count))
        out.append(le32: UInt32(offset))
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
