import Foundation

/// Where things live.
///  - Documents/Downloads  -> finished files, visible in the Files app (Files > On My iPhone > Hammel > Downloads)
///  - Application Support  -> partial chunks, the download list and the imported extractor (hidden from Files)
enum AppPaths {
    static let fm = FileManager.default

    static var documents: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var downloads: URL { documents.appendingPathComponent("Downloads", isDirectory: true) }

    static var support: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Hammel", isDirectory: true)
    }
    static var parts: URL { support.appendingPathComponent("Parts", isDirectory: true) }

    static func prepare() {
        for dir in [downloads, support, parts] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var s = support
        var rv = URLResourceValues(); rv.isExcludedFromBackup = true
        try? s.setResourceValues(rv)
    }

    /// Removes characters that are not allowed in file names. Keeps any language.
    static func sanitize(_ raw: String, fallback: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var s = raw.components(separatedBy: illegal).joined(separator: " ")
        while s.contains("  ") { s = s.replacingOccurrences(of: "  ", with: " ") }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        if s.count > 80 { s = String(s.prefix(80)).trimmingCharacters(in: .whitespaces) }
        if s.isEmpty {
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd_HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
            return "\(fallback)_\(f.string(from: Date()))"
        }
        return s
    }

    /// Returns a free file URL inside Downloads (adds " (2)", " (3)" ...) and reserves it with an empty file.
    static func uniqueURL(base: String, ext: String) -> URL {
        var candidate = downloads.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = downloads.appendingPathComponent("\(base) (\(n)).\(ext)")
            n += 1
        }
        fm.createFile(atPath: candidate.path, contents: nil)
        return candidate
    }

    static func replace(_ src: URL, with dst: URL) throws {
        if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
        try fm.moveItem(at: src, to: dst)
    }

    static func fileSize(_ url: URL) -> Int64 {
        ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
