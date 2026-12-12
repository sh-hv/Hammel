import Foundation
import UIKit
import AVFoundation
import Photos
import UserNotifications

// MARK: - Models

/// One file to fetch (a video stream, an audio stream, or a whole image/video).
/// When `size` and `chunk` are known the file is fetched in ranges of `chunk` bytes.
struct StreamSpec: Codable, Equatable {
    var url: String
    var headers: [String: String]
    var size: Int64
    var chunk: Int64
    var ext: String

    var chunked: Bool { size > 0 && chunk > 0 }
    var chunkCount: Int { chunked ? Int((size + chunk - 1) / chunk) : 1 }
    func byteRange(_ i: Int) -> (Int64, Int64) {
        let start = Int64(i) * chunk
        return (start, min(size - 1, start + chunk - 1))
    }
}

enum DLState: String, Codable { case downloading, paused, merging, finished, failed }

struct DownloadRecord: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var baseName: String
    var kind: String            // "video" | "audio" | "image"
    var platform: String
    var thumb: String?
    var streams: [StreamSpec]
    var state: DLState
    var totalBytes: Int64
    var error: String?
    var created: Date
    var saveToPhotos: Bool
    var source: String?         // page URL, only for extractor downloads (used to refresh expired links)
    var height: Int
    var fileName: String?
    var artist: String? = nil       // channel / author, written into audio tags
    var duration: Double? = nil     // length announced by the site (seconds), used to cut a wrong tail

    var isMergeJob: Bool { kind == "video" && streams.count == 2 }
}

struct DLError: Error { let text: String; init(_ t: String) { text = t } }

// MARK: - Manager

/// Downloads with a normal URLSession (the app writes the files itself, so it also works when the app is
/// installed outside the App Store, where the system background downloader fails with "cannot create file").
/// The app keeps running in the background with a silent audio loop (UIBackgroundModes: audio) + a background task.
/// When everything is in, the pieces are joined, audio+video are merged, and the file is placed in
/// Documents/Downloads (visible in the Files app) and optionally in Photos.
final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var records: [DownloadRecord] = []
    /// 0...1, or -1 while the total size is unknown.
    @Published private(set) var progress: [String: Double] = [:]

    private var session: URLSession!
    private var bgTask = UIBackgroundTaskIdentifier.invalid
    private var live: [String: Int64] = [:]
    private var expected: [String: Int64] = [:]
    private var finishedBytes: [String: Int64] = [:]
    private var attempts: [String: Int] = [:]
    private var assembling = Set<String>()
    private var lastPublish: [String: Date] = [:]
    private let recordsFile = AppPaths.support.appendingPathComponent("records.json")

    var activeCount: Int { records.filter { $0.state != .finished }.count }
    var active: [DownloadRecord] { records.filter { $0.state != .finished }.sorted { $0.created > $1.created } }
    var finished: [DownloadRecord] { records.filter { $0.state == .finished }.sorted { $0.created > $1.created } }

    static var savePhotosEnabled: Bool { (UserDefaults.standard.object(forKey: "savePhotos") as? Bool) ?? true }

    private override init() {
        super.init()
        AppPaths.prepare()
        loadRecords()
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 60 * 60 * 24
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: q)
        DispatchQueue.main.async { self.reconcile() }
    }

    // MARK: Paths

    private func partsDir(_ id: String) -> URL { AppPaths.parts.appendingPathComponent(id, isDirectory: true) }
    private func partURL(_ id: String, _ s: Int, _ c: Int) -> URL { partsDir(id).appendingPathComponent("\(s)_\(c).part") }
    private func streamFile(_ r: DownloadRecord, _ s: Int) -> URL { partsDir(r.id).appendingPathComponent("stream\(s).\(r.streams[s].ext)") }
    func fileURL(_ r: DownloadRecord) -> URL? { r.fileName.map { AppPaths.downloads.appendingPathComponent($0) } }

    // MARK: Persistence

    private func loadRecords() {
        guard let data = try? Data(contentsOf: recordsFile), var list = try? JSONDecoder().decode([DownloadRecord].self, from: data) else { return }
        for i in list.indices {
            if list[i].state == .merging { list[i].state = .downloading }   // interrupted while merging: redo
            if list[i].state == .downloading {
                var sum: Int64 = 0
                for (s, sp) in list[i].streams.enumerated() {
                    for c in 0..<sp.chunkCount { sum += AppPaths.fileSize(partURL(list[i].id, s, c)) }
                }
                finishedBytes[list[i].id] = sum
            }
        }
        records = list
    }

    private func saveRecords() {
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: recordsFile, options: .atomic) }
        refreshKeepAlive()
    }

    private func update(_ id: String, _ change: (inout DownloadRecord) -> Void) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[i])
        saveRecords()
    }

    // MARK: Enqueue

    func enqueue(item: UniversalMediaItem) {
        let isImage = item.type == 0
        var ext = "mp4"
        if isImage {
            let e = (URL(string: item.url)?.pathExtension ?? "").lowercased()
            ext = ["jpg", "jpeg", "png", "webp", "heic", "gif"].contains(e) ? e : "jpg"
        }
        let spec = StreamSpec(url: item.url, headers: ["User-Agent": HTTPDefaults.userAgent], size: 0, chunk: 0, ext: ext)
        enqueue(title: item.displayTitle, kind: isImage ? "image" : "video", platform: item.platform, thumb: item.thumbnailURL,
                streams: [spec], source: nil, height: 0)
    }

    func enqueueExtracted(result: YTResult, format f: YTFormat, source: String, platform: String) {
        enqueue(title: result.title, kind: f.kind == "audio" ? "audio" : "video", platform: platform, thumb: result.thumb,
                streams: DownloadManager.streams(for: f), source: source, height: f.height,
                artist: result.uploader, duration: result.duration > 0 ? Double(result.duration) : nil)
    }

    static func streams(for f: YTFormat) -> [StreamSpec] {
        func spec(_ url: String, _ h: [String: String], _ size: Int64, _ chunk: Int64, _ ext: String) -> StreamSpec {
            StreamSpec(url: url, headers: h, size: size, chunk: size > 0 ? chunk : 0, ext: ext)
        }
        switch f.kind {
        case "audio":
            return [spec(f.url, f.headers, f.size, f.chunk, f.ext.isEmpty ? "m4a" : f.ext)]
        case "video":
            var out = [spec(f.url, f.headers, max(0, f.size - f.audioSize), f.chunk, "mp4")]
            if let a = f.audioURL { out.append(spec(a, f.audioHeaders, f.audioSize, f.audioChunk, "m4a")) }
            return out
        default:
            return [spec(f.url, f.headers, f.size, f.chunk, f.ext.isEmpty ? "mp4" : f.ext)]
        }
    }

    @discardableResult
    private func enqueue(title: String, kind: String, platform: String, thumb: String?, streams: [StreamSpec], source: String?, height: Int,
                         artist: String? = nil, duration: Double? = nil) -> String {
        let id = UUID().uuidString
        var total: Int64 = 0
        var known = true
        for s in streams { if s.size > 0 { total += s.size } else { known = false } }
        var rec = DownloadRecord(id: id, title: title,
                                 baseName: AppPaths.sanitize(title, fallback: "Hammel"),
                                 kind: kind, platform: platform, thumb: thumb, streams: streams, state: .downloading,
                                 totalBytes: known ? total : 0, error: nil, created: Date(),
                                 saveToPhotos: DownloadManager.savePhotosEnabled && kind != "audio",
                                 source: source, height: height, fileName: nil)
        rec.artist = artist
        rec.duration = duration
        try? FileManager.default.createDirectory(at: partsDir(id), withIntermediateDirectories: true)
        records.insert(rec, at: 0)
        saveRecords()
        progress[id] = known ? 0 : -1
        requestPermissions(photos: rec.saveToPhotos)
        startAll(rec)
        return id
    }

    private func startAll(_ rec: DownloadRecord) {
        for (s, sp) in rec.streams.enumerated() {
            for c in 0..<sp.chunkCount { startTask(rec, stream: s, chunk: c, attempt: 0) }
        }
    }

    private func requestPermissions(photos: Bool) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        if photos { PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in } }
    }

    // MARK: Tasks

    private func startTask(_ r: DownloadRecord, stream s: Int, chunk c: Int, attempt: Int) {
        let sp = r.streams[s]
        var urlString = sp.url
        var rangeHeader: String? = nil
        if sp.chunked {
            let (a, b) = sp.byteRange(c)
            if attempt == 1 { urlString += (urlString.contains("?") ? "&" : "?") + "range=\(a)-\(b)" }   // fallback: range in the query
            else { rangeHeader = "bytes=\(a)-\(b)" }
        }
        guard let url = URL(string: urlString) else { failRecord(r.id, message: "invalid_url_error".localized()); return }
        var req = URLRequest(url: url)
        for (k, v) in sp.headers { req.setValue(v, forHTTPHeaderField: k) }
        if req.value(forHTTPHeaderField: "User-Agent") == nil { req.setValue(HTTPDefaults.userAgent, forHTTPHeaderField: "User-Agent") }
        if let rh = rangeHeader { req.setValue(rh, forHTTPHeaderField: "Range") }
        let t = session.downloadTask(with: req)
        t.taskDescription = "\(r.id)|\(s)|\(c)|\(attempt)"
        t.resume()
    }

    private static func parse(_ desc: String?) -> (id: String, s: Int, c: Int, attempt: Int)? {
        guard let p = desc?.split(separator: "|").map(String.init), p.count == 4,
              let s = Int(p[1]), let c = Int(p[2]), let a = Int(p[3]) else { return nil }
        return (p[0], s, c, a)
    }

    private func cancelTasks(of id: String, then done: (() -> Void)? = nil) {
        session.getAllTasks { tasks in
            for t in tasks where (t.taskDescription ?? "").hasPrefix(id + "|") { t.cancel() }
            if let d = done { DispatchQueue.main.async(execute: d) }
        }
    }

    private func streamComplete(_ r: DownloadRecord, _ s: Int) -> Bool {
        if FileManager.default.fileExists(atPath: streamFile(r, s).path) { return true }
        for c in 0..<r.streams[s].chunkCount where !FileManager.default.fileExists(atPath: partURL(r.id, s, c).path) { return false }
        return true
    }

    /// Restarts whatever is missing (after a relaunch, a resume or a retry).
    func reconcile() {
        session.getAllTasks { [weak self] tasks in
            var running = Set<String>()
            for t in tasks where t.state == .running || t.state == .suspended {
                if let p = DownloadManager.parse(t.taskDescription) { running.insert("\(p.id)|\(p.s)|\(p.c)") }
            }
            DispatchQueue.main.async { self?.reconcile(running: running) }
        }
    }

    private func reconcile(running: Set<String>) {
        for r in records where r.state == .downloading {
            var allDone = true
            for (s, sp) in r.streams.enumerated() {
                if streamComplete(r, s) { continue }
                for c in 0..<sp.chunkCount {
                    if FileManager.default.fileExists(atPath: partURL(r.id, s, c).path) { continue }
                    allDone = false
                    let key = "\(r.id)|\(s)|\(c)"
                    if running.contains(key) { continue }
                    startTask(r, stream: s, chunk: c, attempt: attempts[key] ?? 0)
                }
            }
            if allDone { assemble(r.id) }
        }
        refreshKeepAlive()
    }

    /// Keeps the app alive in the background while anything is downloading or being merged.
    private func refreshKeepAlive() {
        let need = records.contains { $0.state == .downloading || $0.state == .merging }
        if need {
            KeepAlive.shared.start()
            if bgTask == .invalid {
                bgTask = UIApplication.shared.beginBackgroundTask(withName: "hammel.downloads") { [weak self] in self?.endBgTask() }
            }
        } else {
            KeepAlive.shared.stop()
            endBgTask()
        }
    }

    private func endBgTask() {
        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid }
    }

    // MARK: User actions

    func pause(_ id: String) {
        update(id) { $0.state = .paused }
        cancelTasks(of: id)
        for k in live.keys where k.hasPrefix(id + "|") { live[k] = nil }
    }

    func resume(_ id: String) {
        update(id) { $0.state = .downloading; $0.error = nil }
        reconcile()
    }

    func cancel(_ id: String) {
        cancelTasks(of: id)
        try? FileManager.default.removeItem(at: partsDir(id))
        records.removeAll { $0.id == id }
        progress[id] = nil; finishedBytes[id] = nil
        saveRecords()
    }

    func deleteFinished(_ id: String) {
        if let r = records.first(where: { $0.id == id }), let u = fileURL(r) { try? FileManager.default.removeItem(at: u) }
        records.removeAll { $0.id == id }
        saveRecords()
    }

    func retry(_ id: String) {
        guard let rec = records.first(where: { $0.id == id }) else { return }
        for k in Array(attempts.keys) where k.hasPrefix(id + "|") { attempts[k] = nil }
        update(id) { $0.state = .downloading; $0.error = nil }
        progress[id] = -1
        guard let src = rec.source else { reconcile(); return }
        // Extractor links expire: ask the extractor for fresh ones.
        ExtractorEngine.shared.extract(src) { [weak self] result in
            guard let self = self else { return }
            if case .success(let r) = result, let f = DownloadManager.match(r, kind: rec.kind, height: rec.height) {
                self.replaceStreams(id, with: DownloadManager.streams(for: f))
            } else {
                self.failRecord(id, message: "extract_failed".localized())
            }
        }
    }

    private static func match(_ r: YTResult, kind: String, height: Int) -> YTFormat? {
        if kind == "audio" { return r.formats.first { $0.kind == "audio" } }
        let vids = r.formats.filter { $0.kind != "audio" }
        let sameOrLower = vids.filter { $0.height <= height }.sorted { $0.height > $1.height }
        let best = sameOrLower.first?.height
        let pool = vids.filter { $0.height == best }
        return pool.first { $0.kind == "muxed" } ?? pool.first ?? vids.first
    }

    private func replaceStreams(_ id: String, with streams: [StreamSpec]) {
        cancelTasks(of: id) { [weak self] in
            guard let self = self else { return }
            try? FileManager.default.removeItem(at: self.partsDir(id))
            try? FileManager.default.createDirectory(at: self.partsDir(id), withIntermediateDirectories: true)
            self.finishedBytes[id] = 0
            for k in Array(self.live.keys) where k.hasPrefix(id + "|") { self.live[k] = nil }
            var total: Int64 = 0; var known = true
            for s in streams { if s.size > 0 { total += s.size } else { known = false } }
            self.update(id) { $0.streams = streams; $0.totalBytes = known ? total : 0 }
            if let rec = self.records.first(where: { $0.id == id }) { self.startAll(rec) }
        }
    }

    func pruneMissingFiles() {
        let before = records.count
        records.removeAll { r in
            guard r.state == .finished, let u = fileURL(r) else { return false }
            return !FileManager.default.fileExists(atPath: u.path)
        }
        if records.count != before { saveRecords() }
    }

    // MARK: Progress

    private func publishProgress(_ id: String, force: Bool = false) {
        let now = Date()
        if !force, let last = lastPublish[id], now.timeIntervalSince(last) < 0.25 { return }
        lastPublish[id] = now
        guard let r = records.first(where: { $0.id == id }) else { return }
        var done = finishedBytes[id] ?? 0
        for (k, v) in live where k.hasPrefix(id + "|") { done += v }
        var total = r.totalBytes
        if total <= 0 { for (k, v) in expected where k.hasPrefix(id + "|") { total += v } }
        progress[id] = total > 0 ? min(1, Double(done) / Double(total)) : -1
    }

    /// Exact size a chunk must have (nil if the stream is not chunked). Call on the main thread.
    private func expectedChunkBytes(_ id: String, _ s: Int, _ c: Int) -> Int64? {
        guard let r = records.first(where: { $0.id == id }), s < r.streams.count else { return nil }
        let sp = r.streams[s]
        guard sp.chunked, c < sp.chunkCount else { return nil }
        let (a, b) = sp.byteRange(c)
        return b - a + 1
    }

    // MARK: Chunk results (main thread)

    private func chunkFinished(_ id: String, _ s: Int, _ c: Int, size: Int64) {
        let key = "\(id)|\(s)|\(c)"
        live[key] = nil
        finishedBytes[id, default: 0] += size
        publishProgress(id, force: true)
        guard let r = records.first(where: { $0.id == id }), r.state == .downloading else { return }
        if (0..<r.streams.count).allSatisfy({ streamComplete(r, $0) }) { assemble(id) }
    }

    private func taskFailed(_ id: String, _ s: Int, _ c: Int, attempt: Int, reason: String, status: Int) {
        let key = "\(id)|\(s)|\(c)"
        live[key] = nil
        guard let r = records.first(where: { $0.id == id }), r.state == .downloading else { return }
        if FileManager.default.fileExists(atPath: partURL(id, s, c).path) { return }
        let next = attempt + 1
        if next <= 2 {
            attempts[key] = next
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self = self, let cur = self.records.first(where: { $0.id == id }), cur.state == .downloading,
                      !FileManager.default.fileExists(atPath: self.partURL(id, s, c).path) else { return }
                self.startTask(cur, stream: s, chunk: c, attempt: next)
            }
            return
        }
        failRecord(id, message: (status == 403 || status == 410) ? "link_expired".localized() : reason)
    }

    private func failRecord(_ id: String, message: String) {
        cancelTasks(of: id)
        update(id) { $0.state = .failed; $0.error = message }
        progress[id] = nil
        notify("notif_failed".localized(), records.first(where: { $0.id == id })?.title ?? "")
    }

    // MARK: Assemble (join parts, merge audio+video, place in Downloads)

    private func assemble(_ id: String) {
        guard !assembling.contains(id), let rec = records.first(where: { $0.id == id }) else { return }
        assembling.insert(id)
        update(id) { $0.state = .merging }
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "hammel.assemble") {
            UIApplication.shared.endBackgroundTask(bg)
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let result: Result<URL, DLError>
            do { result = .success(try self.doAssemble(rec)) } catch let e as DLError { result = .failure(e) } catch { result = .failure(DLError(error.localizedDescription)) }
            DispatchQueue.main.async {
                self.finishAssemble(id, result)
                self.assembling.remove(id)
                if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
            }
        }
    }

    private func doAssemble(_ rec: DownloadRecord) throws -> URL {
        let fm = FileManager.default
        // 1) one file per stream
        var files: [URL] = []
        for (s, sp) in rec.streams.enumerated() {
            let out = streamFile(rec, s)
            if !fm.fileExists(atPath: out.path) {
                let parts = (0..<sp.chunkCount).map { partURL(rec.id, s, $0) }
                if parts.count == 1 { try AppPaths.replace(parts[0], with: out) }
                else {
                    try concatenate(parts, to: out)
                    for p in parts { try? fm.removeItem(at: p) }
                }
            }
            if sp.size > 0, AppPaths.fileSize(out) != sp.size { try? fm.removeItem(at: out); throw DLError("incomplete download") }
            files.append(out)
        }
        // 2) final file name (reserved so two downloads never collide)
        var ext = (rec.kind == "image" || rec.kind == "audio") ? rec.streams[0].ext : "mp4"
        if rec.kind == "audio", let real = MediaTagger.sniffExtension(files[0]) { ext = real }   // the file decides, not the link
        if rec.kind == "image", let real = DownloadManager.normalizeImage(files[0]) { ext = real }   // WebP / HEIC are saved as JPEG
        let dest: URL = DispatchQueue.main.sync { AppPaths.uniqueURL(base: rec.baseName, ext: ext) }
        do {
            if rec.isMergeJob {
                try merge(video: files[0], audio: files[1], out: dest, expected: rec.duration)
            } else if rec.kind == "audio" {
                try finishAudio(rec, source: files[0], dest: dest, ext: ext)
            } else if rec.kind == "video", MediaTagger.videoNeedsCut(files[0], expected: rec.duration) {
                do { try MediaTagger.exportCutVideo(src: files[0], dest: dest, expected: rec.duration) }
                catch { try? FileManager.default.removeItem(at: dest); try AppPaths.replace(files[0], with: dest) }
            } else if rec.kind == "video", !AVURLAsset(url: files[0]).isPlayable {
                try export(AVURLAsset(url: files[0]), preset: AVAssetExportPresetHighestQuality, to: dest)
            } else {
                try AppPaths.replace(files[0], with: dest)
            }
        } catch {
            try? fm.removeItem(at: dest)
            throw error
        }
        try? fm.removeItem(at: partsDir(rec.id))
        return dest
    }

    /// Looks at the first bytes of a downloaded picture. JPEG / PNG / GIF stay as they are; anything else
    /// (WebP, HEIC ...) is converted to JPEG in place, because Photos and most viewers cannot open WebP.
    /// Returns the extension the file should get, or nil when it could not be read.
    private static func normalizeImage(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        let b = [UInt8](h.readData(ofLength: 12))
        try? h.close()
        if b.count >= 3, b[0] == 0xFF, b[1] == 0xD8 { return "jpg" }
        if b.count >= 4, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return "png" }
        if b.count >= 4, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return "gif" }
        guard let img = UIImage(contentsOfFile: url.path), let jpg = img.jpegData(compressionQuality: 0.95) else { return nil }
        do { try jpg.write(to: url, options: .atomic); return "jpg" } catch { return nil }
    }

    private func concatenate(_ parts: [URL], to out: URL) throws {
        let fm = FileManager.default
        let tmp = out.appendingPathExtension("tmp")
        try? fm.removeItem(at: tmp)
        fm.createFile(atPath: tmp.path, contents: nil)
        let w = try FileHandle(forWritingTo: tmp)
        do {
            for p in parts {
                let r = try FileHandle(forReadingFrom: p)
                var more = true
                while more {
                    try autoreleasepool {
                        if let d = try r.read(upToCount: 1 << 20), !d.isEmpty { try w.write(contentsOf: d) } else { more = false }
                    }
                }
                try r.close()
            }
            try w.close()
        } catch {
            try? w.close()
            try? fm.removeItem(at: tmp)
            throw error
        }
        try AppPaths.replace(tmp, with: out)
    }

    /// Audio: real format from the file, wrong tail cut, tags + cover written in.
    private func finishAudio(_ rec: DownloadRecord, source: URL, dest: URL, ext: String) throws {
        let tags = MediaTagger.guessTags(title: rec.title, uploader: rec.artist, platform: rec.platform)
        let cover = MediaTagger.squareJPEG(MediaTagger.fetch(rec.thumb))
        switch ext {
        case "m4a":
            do { try MediaTagger.exportM4A(src: source, dest: dest, tags: tags, cover: cover, expected: rec.duration) }
            catch { try? FileManager.default.removeItem(at: dest); try AppPaths.replace(source, with: dest) }
        case "mp3":
            try AppPaths.replace(source, with: dest)
            MediaTagger.tagMP3(dest, tags: tags, cover: cover)
        default:
            try AppPaths.replace(source, with: dest)
        }
    }

    private func merge(video: URL, audio: URL, out: URL, expected: Double?) throws {
        let v = AVURLAsset(url: video), a = AVURLAsset(url: audio)
        guard let vt = v.tracks(withMediaType: .video).first, let at = a.tracks(withMediaType: .audio).first else {
            throw DLError("merge: missing track")
        }
        let comp = AVMutableComposition()
        // real track lengths (the file header can be longer), and never past the length the site announced
        var seconds = min(MediaTagger.realDuration(v, .video), MediaTagger.realDuration(a, .audio))
        seconds = MediaTagger.cutPoint(real: seconds, expected: expected)
        let dur = seconds > 0 ? CMTime(seconds: seconds, preferredTimescale: 600) : CMTimeMinimum(v.duration, a.duration)
        guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw DLError("merge: cannot create tracks")
        }
        try cv.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: vt, at: .zero)
        try ca.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: at, at: .zero)
        cv.preferredTransform = vt.preferredTransform
        try export(comp, preset: AVAssetExportPresetPassthrough, to: out)
    }

    private func export(_ asset: AVAsset, preset: String, to out: URL) throws {
        guard let ex = AVAssetExportSession(asset: asset, presetName: preset) else { throw DLError("export: unsupported") }
        try? FileManager.default.removeItem(at: out)
        ex.outputURL = out
        ex.outputFileType = .mp4
        ex.shouldOptimizeForNetworkUse = true
        let sem = DispatchSemaphore(value: 0)
        ex.exportAsynchronously { sem.signal() }
        sem.wait()
        if ex.status != .completed { throw DLError(ex.error?.localizedDescription ?? "export failed") }
    }

    private func finishAssemble(_ id: String, _ result: Result<URL, DLError>) {
        switch result {
        case .success(let url):
            update(id) { $0.state = .finished; $0.fileName = url.lastPathComponent; $0.error = nil }
            progress[id] = nil; finishedBytes[id] = nil
            if let r = records.first(where: { $0.id == id }) {
                if r.saveToPhotos { addToPhotos(url, kind: r.kind) }
                notify("notif_done".localized(), r.title)
            }
        case .failure(let e):
            update(id) { $0.state = .failed; $0.error = e.text }
            progress[id] = nil
            notify("notif_failed".localized(), records.first(where: { $0.id == id })?.title ?? "")
        }
    }

    // MARK: Photos / notifications

    private func addToPhotos(_ url: URL, kind: String) {
        let st = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        guard st == .authorized || st == .limited else { return }
        PHPhotoLibrary.shared().performChanges({
            if kind == "image" { _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url) }
            else { _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
        }, completionHandler: nil)
    }

    /// Manual "Save to Photos" from the list.
    func saveToPhotos(_ r: DownloadRecord, completion: @escaping (Bool) -> Void) {
        guard let url = fileURL(r), r.kind != "audio" else { completion(false); return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
            guard st == .authorized || st == .limited else { DispatchQueue.main.async { completion(false) }; return }
            PHPhotoLibrary.shared().performChanges({
                if r.kind == "image" { _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url) }
                else { _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
            }) { ok, _ in DispatchQueue.main.async { completion(ok) } }
        }
    }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

}

// MARK: - URLSession delegate (background thread)

extension DownloadManager: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let p = DownloadManager.parse(downloadTask.taskDescription) else { return }
        let key = "\(p.id)|\(p.s)|\(p.c)"
        DispatchQueue.main.async {
            self.live[key] = totalBytesWritten
            if totalBytesExpectedToWrite > 0 { self.expected[key] = totalBytesExpectedToWrite }
            self.publishProgress(p.id)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let p = DownloadManager.parse(downloadTask.taskDescription) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let size = AppPaths.fileSize(location)
        var failure: String? = nil
        if !(status == 200 || status == 206) { failure = "HTTP \(status)" }
        else if size == 0 { failure = "empty response" }
        else {
            let exp: Int64? = DispatchQueue.main.sync { self.expectedChunkBytes(p.id, p.s, p.c) }
            if let e = exp, e != size { failure = "size mismatch" }
        }
        if failure == nil {
            let dest = partURL(p.id, p.s, p.c)
            try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try AppPaths.replace(location, with: dest) } catch { failure = error.localizedDescription }
        }
        if let f = failure {
            try? FileManager.default.removeItem(at: location)
            DispatchQueue.main.async { self.taskFailed(p.id, p.s, p.c, attempt: p.attempt, reason: f, status: status) }
        } else {
            DispatchQueue.main.async { self.chunkFinished(p.id, p.s, p.c, size: size) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error, let p = DownloadManager.parse(task.taskDescription) else { return }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        DispatchQueue.main.async { self.taskFailed(p.id, p.s, p.c, attempt: p.attempt, reason: error.localizedDescription, status: 0) }
    }
}
