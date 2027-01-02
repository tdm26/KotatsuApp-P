import Foundation
import PDFKit

/// Reads RAR and 7z archives with libarchive, which is part of iOS and macOS. Apple doesn't list it for apps, so it's
/// looked up while the app runs: if it ever goes away, these files get a message and everything else still works.
enum SystemArchive {
    private struct Library: @unchecked Sendable {
        typealias Setup = @convention(c) (OpaquePointer) -> Int32
        typealias Text = @convention(c) (OpaquePointer) -> UnsafePointer<CChar>?

        let new: @convention(c) () -> OpaquePointer?
        let allFilters: Setup
        let allFormats: Setup
        let open: @convention(c) (OpaquePointer, UnsafePointer<CChar>, Int) -> Int32
        let nextHeader: @convention(c) (OpaquePointer, UnsafeMutablePointer<OpaquePointer?>) -> Int32
        let readData: @convention(c) (OpaquePointer, UnsafeMutableRawPointer, Int) -> Int
        let name: Text
        let plainName: Text
        let free: Setup

        init?() {
            guard let handle = dlopen("/usr/lib/libarchive.2.dylib", RTLD_LAZY) else { return nil }
            func find<Function>(_ name: String, _ type: Function.Type) -> Function? {
                dlsym(handle, name).map { unsafeBitCast($0, to: type) }
            }
            guard let new = find("archive_read_new", (@convention(c) () -> OpaquePointer?).self),
                  let allFilters = find("archive_read_support_filter_all", Setup.self),
                  let allFormats = find("archive_read_support_format_all", Setup.self),
                  let open = find("archive_read_open_filename", (@convention(c) (OpaquePointer, UnsafePointer<CChar>, Int) -> Int32).self),
                  let nextHeader = find("archive_read_next_header", (@convention(c) (OpaquePointer, UnsafeMutablePointer<OpaquePointer?>) -> Int32).self),
                  let readData = find("archive_read_data", (@convention(c) (OpaquePointer, UnsafeMutableRawPointer, Int) -> Int).self),
                  let name = find("archive_entry_pathname_utf8", Text.self),
                  let plainName = find("archive_entry_pathname", Text.self),
                  let free = find("archive_read_free", Setup.self) else { return nil }
            self.new = new
            self.allFilters = allFilters
            self.allFormats = allFormats
            self.open = open
            self.nextHeader = nextHeader
            self.readData = readData
            self.name = name
            self.plainName = plainName
            self.free = free
        }
    }

    private static let library = Library()

    /// Whether a file is a RAR or 7z archive, whatever its name says.
    static func isNeeded(for url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let start = try? file.read(upToCount: 6) else { return false }
        return start.starts(with: Array("Rar!".utf8)) || start.elementsEqual([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])
    }

    /// Goes through the files in an archive, in the order they were packed, and hands over the ones that are wanted.
    static func read(_ url: URL, wanted: (String) -> Bool, file: (String, Data) throws -> Void) throws {
        guard let library, let archive = library.new() else { throw ZipError.packed }
        defer { _ = library.free(archive) }
        _ = library.allFilters(archive)
        _ = library.allFormats(archive)
        guard library.open(archive, url.path, 65_536) == 0 else { throw ZipError.packed }

        var buffer = [UInt8](repeating: 0, count: 262_144)
        while true {
            var entry: OpaquePointer?
            let answer = library.nextHeader(archive, &entry)
            if answer == 1 { return }
            // -20 is a warning, such as a name in an unknown alphabet. Anything below it is an error.
            guard answer >= -20, let entry else { throw ZipError.packed }
            guard let name = (library.name(entry) ?? library.plainName(entry)).map({ String(cString: $0) }), wanted(name) else { continue }
            var data = Data()
            while true {
                let count = buffer.withUnsafeMutableBytes { library.readData(archive, $0.baseAddress!, $0.count) }
                guard count >= 0 else { throw ZipError.packed }
                if count == 0 { break }
                data.append(contentsOf: buffer[..<count])
            }
            try file(name, data)
        }
    }

    /// Writes the pictures and the description in a RAR or 7z comic to a CBZ, which can be opened at any page.
    static func convert(_ url: URL, to target: URL) throws {
        let writer = try ZipFileWriter(url: target)
        var pictures = 0
        try read(url) { name in
            LocalRepository.isImage(name) || (name as NSString).lastPathComponent.lowercased() == "comicinfo.xml"
        } file: { name, data in
            // What's left of a damaged file.
            guard !data.isEmpty else { throw ZipError.packed }
            try writer.add(name: name.replacingOccurrences(of: "\\", with: "/"), data: data)
            if LocalRepository.isImage(name) { pictures += 1 }
        }
        try writer.finish()
        guard pictures > 0 else { throw RepositoryError.unavailable("This archive has no pictures in it.") }
    }

    /// Opens a comic in the Local folder. A RAR or 7z one is converted into the cache the first time.
    static func reader(for url: URL, fileName: String) throws -> ZipReader {
        guard isNeeded(for: url) else { return try ZipReader(url: url) }
        let files = FileManager.default
        let facts = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let folder = LocalRepository.cacheFolder(for: fileName)
        // Another file put there under the same name is converted again.
        let copy = folder.appendingPathComponent("unpacked-\(facts.fileSize ?? 0)-\(Int(facts.contentModificationDate?.timeIntervalSince1970 ?? 0)).cbz")
        if !files.fileExists(atPath: copy.path) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let unfinished = folder.appendingPathComponent("\(UUID().uuidString).part")
            defer { try? files.removeItem(at: unfinished) }
            try convert(url, to: unfinished)
            do {
                try files.moveItem(at: unfinished, to: copy)
            } catch where files.fileExists(atPath: copy.path) {
                // The cover and the pages were asked for at the same time, and the other one was first.
            }
        }
        return try ZipReader(url: copy)
    }
}

/// PDF pages are only drawn when they're needed. Before, a long book opened after its last page was drawn.
enum PDFPageFiles {
    private static let lock = NSLock()
    private static var books: [String: String] = [:]

    /// Remembers which file the pictures in a folder are drawn from.
    static func register(_ folder: URL, fileName: String) {
        lock.withLock { books[folder.standardizedFileURL.path] = fileName }
    }

    /// Draws the page a picture's address stands for, if it's one of a PDF and isn't there yet.
    static func drawIfNeeded(_ url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        let folder = url.deletingLastPathComponent()
        guard let fileName = lock.withLock({ books[folder.standardizedFileURL.path] }),
              let index = Int(url.deletingPathExtension().lastPathComponent) else { return }
        guard let document = PDFDocument(url: LocalRepository.directory.appendingPathComponent(fileName)), let page = document.page(at: index),
              let data = autoreleasepool(invoking: { LocalRepository.renderPDFPage(page, width: LocalRepository.pdfRenderWidth) }) else {
            throw RepositoryError.unavailable("This page of the PDF could not be drawn.")
        }
        // iOS can empty the cache while the book is open.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
