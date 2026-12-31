import Foundation
import UIKit
import AVFoundation

/// Fixes and tags downloaded audio:
///  - finds the real audio format from the file itself (TikTok sounds can be MP3, M4A ...), whatever the link said
///  - cuts off a wrong duration (extra silence / frozen last frame after the real end)
///  - writes title, artist, album and the cover picture (original size) into the file (M4A and MP3)
enum MediaTagger {

    struct Tags {
        var title: String
        var artist: String
        var album: String
    }

    // MARK: Real format of a file

    /// Looks at the first bytes of the file. Returns nil when it does not know the format.
    static func sniffExtension(_ url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let d = try? fh.read(upToCount: 16), d.count >= 12 else { return nil }
        let b = [UInt8](d)
        func ascii(_ from: Int, _ len: Int) -> String {
            String(bytes: b[from..<min(b.count, from + len)], encoding: .isoLatin1) ?? ""
        }
        if ascii(0, 3) == "ID3" { return "mp3" }
        if b[0] == 0xFF, (b[1] & 0xE0) == 0xE0 {
            return (b[1] & 0xF6) == 0xF0 ? "aac" : "mp3"       // ADTS AAC or an MPEG audio frame
        }
        if ascii(4, 4) == "ftyp" { return "m4a" }
        if ascii(0, 4) == "OggS" { return "ogg" }
        if ascii(0, 4) == "fLaC" { return "flac" }
        if ascii(0, 4) == "RIFF", ascii(8, 4) == "WAVE" { return "wav" }
        if b[0] == 0x1A, b[1] == 0x45, b[2] == 0xDF, b[3] == 0xA3 { return "webm" }
        if ascii(0, 5) == "#!AMR" { return "amr" }
        return nil
    }

    // MARK: Title / artist guess

    static func guessTags(title: String, uploader: String?, platform: String) -> Tags {
        var t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var a = (uploader ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - Topic", "VEVO"] where a.hasSuffix(suffix) {
            a = String(a.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        if platform == "youtube" {
            // "Artist - Song (Official Video)"
            for sep in [" - ", " – ", " — "] {
                if let r = t.range(of: sep) {
                    let left = String(t[t.startIndex..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                    let right = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if left.count >= 2, left.count <= 60, right.count >= 2 {
                        a = left; t = right
                    }
                    break
                }
            }
            t = cleanTitle(t)
        }
        let album: String
        switch platform {
        case "youtube": album = "YouTube"
        case "tiktok": album = "TikTok"
        case "pinterest": album = "Pinterest"
        default: album = platform.isEmpty ? "Hammel" : platform.prefix(1).uppercased() + platform.dropFirst()
        }
        return Tags(title: t.isEmpty ? title : t, artist: a, album: album)
    }

    /// Removes a trailing "(Official Video)", "[Lyrics]" and similar.
    private static func cleanTitle(_ s: String) -> String {
        var t = s
        let words = ["official", "lyric", "lyrics", "video", "audio", "clip", "hd", "4k", "visualizer", "كلمات", "الفيديو", "رسمي"]
        while let close = t.last, close == ")" || close == "]",
              let open = t.lastIndex(where: { $0 == "(" || $0 == "[" }) {
            let inner = t[t.index(after: open)..<t.index(before: t.endIndex)].lowercased()
            if words.contains(where: { inner.contains($0) }) {
                t = String(t[t.startIndex..<open]).trimmingCharacters(in: .whitespaces)
            } else { break }
        }
        return t
    }

    // MARK: Cover picture

    /// YouTube's small or "?sqp=" thumbnails are cut versions; these are the full 16:9 originals, best first.
    static func originals(_ urlString: String) -> [String] {
        guard let u = URL(string: urlString), u.host?.hasSuffix("ytimg.com") == true else { return [urlString] }
        let parts = u.pathComponents
        guard parts.count > 3, parts[1] == "vi" || parts[1] == "vi_webp" else { return [urlString] }
        let base = "https://i.ytimg.com/vi/\(parts[2])/"
        return ["maxresdefault.jpg", "hq720.jpg", "mqdefault.jpg"].map { base + $0 } + [urlString]
    }

    static func fetch(_ urlString: String?) -> Data? {
        guard let s = urlString else { return nil }
        for candidate in originals(s) {
            if let data = fetchOne(candidate) { return data }
        }
        return nil
    }

    private static func fetchOne(_ s: String) -> Data? {
        guard let u = URL(string: s) else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 12
        req.setValue(HTTPDefaults.userAgent, forHTTPHeaderField: "User-Agent")
        var out: Data? = nil
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { d, resp, _ in
            if let h = resp as? HTTPURLResponse, h.statusCode == 200 { out = d }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 15)
        return out
    }

    /// The cover goes into the file exactly as the site gives it: no crop, no resize.
    /// (Only re-encoded as JPEG when it is not one already, so every player can read it.)
    /// The function keeps its old name so the callers stay as they are.
    static func squareJPEG(_ data: Data?, side: CGFloat = 800) -> Data? {
        guard let data = data, !data.isEmpty else { return nil }
        if data.count > 2, data[data.startIndex] == 0xFF, data[data.startIndex + 1] == 0xD8 { return data }
        guard let img = UIImage(data: data) else { return nil }
        return img.jpegData(compressionQuality: 0.95)
    }

    // MARK: Durations

    /// Real length of the media tracks (the file header can say something longer).
    static func realDuration(_ asset: AVURLAsset, _ type: AVMediaType) -> Double {
        var best = 0.0
        for t in asset.tracks(withMediaType: type) {
            let d = t.timeRange.duration.seconds
            if d.isFinite, d > best { best = d }
        }
        if best <= 0 {
            let d = asset.duration.seconds
            if d.isFinite, d > 0 { best = d }
        }
        return best
    }

    /// Where to cut: the real length, but never more than the length the site announced (+1 s) when the file is clearly longer.
    static func cutPoint(real: Double, expected: Double?) -> Double {
        guard let e = expected, e > 1, real > e + 2 else { return real }
        return min(real, e + 1)
    }

    // MARK: M4A (re-pack + cut + tags)

    static func exportM4A(src: URL, dest: URL, tags: Tags, cover: Data?, expected: Double?) throws {
        let asset = AVURLAsset(url: src)
        guard !asset.tracks(withMediaType: .audio).isEmpty else { throw DLError("audio: no track") }
        let end = cutPoint(real: realDuration(asset, .audio), expected: expected)
        guard end > 0, let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw DLError("audio: export unsupported")
        }
        try? FileManager.default.removeItem(at: dest)
        ex.outputURL = dest
        ex.outputFileType = .m4a
        ex.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: end, preferredTimescale: 600))
        ex.metadata = metadataItems(tags, cover)
        let sem = DispatchSemaphore(value: 0)
        ex.exportAsynchronously { sem.signal() }
        sem.wait()
        if ex.status != .completed { throw DLError(ex.error?.localizedDescription ?? "audio export failed") }
    }

    private static func metadataItems(_ tags: Tags, _ cover: Data?) -> [AVMetadataItem] {
        func text(_ id: AVMetadataIdentifier, _ s: String) -> AVMutableMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = s as NSString
            m.dataType = kCMMetadataBaseDataType_UTF8 as String
            m.extendedLanguageTag = "und"
            return m
        }
        var items: [AVMetadataItem] = [text(.iTunesMetadataSongName, tags.title)]
        if !tags.artist.isEmpty { items.append(text(.iTunesMetadataArtist, tags.artist)) }
        if !tags.album.isEmpty { items.append(text(.iTunesMetadataAlbum, tags.album)) }
        if let c = cover {
            let m = AVMutableMetadataItem()
            m.identifier = .iTunesMetadataCoverArt
            m.value = c as NSData
            m.dataType = kCMMetadataBaseDataType_JPEG as String
            m.extendedLanguageTag = "und"
            items.append(m)
        }
        return items
    }

    // MARK: Video: cut a wrong tail (frozen last frame)

    static func videoNeedsCut(_ url: URL, expected: Double?) -> Bool {
        guard let e = expected, e > 1 else { return false }
        let a = AVURLAsset(url: url)
        return realDuration(a, .video) > e + 2
    }

    static func exportCutVideo(src: URL, dest: URL, expected: Double?) throws {
        let asset = AVURLAsset(url: src)
        let end = cutPoint(real: realDuration(asset, .video), expected: expected)
        guard end > 0, let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw DLError("video: export unsupported")
        }
        try? FileManager.default.removeItem(at: dest)
        ex.outputURL = dest
        ex.outputFileType = .mp4
        ex.shouldOptimizeForNetworkUse = true
        ex.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: end, preferredTimescale: 600))
        let sem = DispatchSemaphore(value: 0)
        ex.exportAsynchronously { sem.signal() }
        sem.wait()
        if ex.status != .completed { throw DLError(ex.error?.localizedDescription ?? "video export failed") }
    }

    // MARK: MP3 (ID3v2.3 tag written in front of the audio)

    static func tagMP3(_ url: URL, tags: Tags, cover: Data?) {
        guard let old = try? Data(contentsOf: url) else { return }
        var start = 0
        if old.count > 10, old[0] == 0x49, old[1] == 0x44, old[2] == 0x33 {      // drop an existing ID3v2 tag
            let size = (Int(old[6]) << 21) | (Int(old[7]) << 14) | (Int(old[8]) << 7) | Int(old[9])
            start = min(old.count, 10 + size)
        }
        func frame(_ id: String, _ body: Data) -> Data {
            var f = Data(id.utf8)
            let n = body.count
            f.append(contentsOf: [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF), 0, 0])
            f.append(body)
            return f
        }
        func textFrame(_ id: String, _ s: String) -> Data {
            var body = Data([0x01, 0xFF, 0xFE])                                   // UTF-16 with byte order mark
            body.append(s.data(using: .utf16LittleEndian) ?? Data())
            return frame(id, body)
        }
        var frames = Data()
        frames.append(textFrame("TIT2", tags.title))
        if !tags.artist.isEmpty { frames.append(textFrame("TPE1", tags.artist)) }
        if !tags.album.isEmpty { frames.append(textFrame("TALB", tags.album)) }
        if let c = cover {
            var body = Data([0x00])
            body.append(Data("image/jpeg".utf8)); body.append(0x00)
            body.append(0x03); body.append(0x00)                                  // front cover, empty description
            body.append(c)
            frames.append(frame("APIC", body))
        }
        let n = frames.count
        var out = Data("ID3".utf8)
        out.append(contentsOf: [0x03, 0x00, 0x00,
                                UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)])
        out.append(frames)
        out.append(old.subdata(in: start..<old.count))
        try? out.write(to: url, options: .atomic)
    }
}
