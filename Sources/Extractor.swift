import Foundation
import JavaScriptCore

// MARK: - Result types

struct YTFormat: Identifiable, Equatable {
    let id: String
    let kind: String           // "muxed" | "video" | "audio"
    let label: String          // e.g. "1080p", "M4A"
    let detail: String         // short description, e.g. "MP4 (H.264 + AAC)"
    let ext: String
    let height: Int
    let size: Int64            // total bytes (video + audio for kind == video)
    let url: String
    let headers: [String: String]
    let chunk: Int64
    let audioURL: String?
    let audioSize: Int64
    let audioHeaders: [String: String]
    let audioChunk: Int64
}

/// One entry of a list result (Snapchat stories, TikTok photo posts): an image or a video with its own link.
struct ExtractItem: Identifiable, Equatable {
    let id: String
    let type: Int              // 0 image, 1 video
    let url: String
    let thumb: String?
    let title: String?
    let date: Date?
}

struct YTResult {
    let title: String
    let uploader: String
    let duration: Int
    let thumb: String?
    let formats: [YTFormat]
    var items: [ExtractItem] = []
}

enum ExtractError: Error {
    case engine
    case unsupported
    case message(String)
}

struct EngineInfo {
    var imported = false
    var fileName = ""
    var size: Int64 = 0
    var date: Date? = nil
    var version = 0
}

// MARK: - Engine

/// Runs the extractors.js file (built in, or imported by the user from Settings) inside JavaScriptCore.
/// The script gets one native function, http(), and exposes hammelExtract(url) -> Promise<{title, formats...}>.
/// Files imported earlier that still use the old names (flowExtract, FLOW_VERSION, ...) keep working.
final class ExtractorEngine: ObservableObject {
    static let shared = ExtractorEngine()
    private static let nativeLevel = 2
    private static let extractNames = ["hammelExtract", "flowExtract"]
    private static let selfTestNames = ["hammelSelfTest", "flowSelfTest"]
    private static let versionNames = ["HAMMEL_VERSION", "FLOW_VERSION"]
    private static let minNativeNames = ["HAMMEL_MIN_NATIVE", "FLOW_MIN_NATIVE"]

    /// First global the script defines under any of these names (new name first, old name as fallback).
    private static func global(_ c: JSContext, _ names: [String]) -> JSValue? {
        for n in names {
            if let v = c.objectForKeyedSubscript(n), !v.isUndefined, !v.isNull { return v }
        }
        return nil
    }
    private static func version(_ c: JSContext) -> Int {
        Int(global(c, versionNames)?.toInt32() ?? 0)
    }

    @Published private(set) var info = EngineInfo()
    private var ctx: JSContext?
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    private var userFile: URL { AppPaths.support.appendingPathComponent("extractors_user.js") }
    private let metaKey = "engine_meta"

    private init() { reload() }

    // MARK: Loading

    func reload() {
        if let s = try? String(contentsOf: userFile, encoding: .utf8), let c = makeContext(s).context {
            ctx = c
            var i = EngineInfo(); i.imported = true
            if let m = UserDefaults.standard.dictionary(forKey: metaKey) {
                i.fileName = m["name"] as? String ?? "extractors.js"
                i.size = (m["size"] as? NSNumber)?.int64Value ?? 0
                i.date = m["date"] as? Date
            }
            i.version = ExtractorEngine.version(c)
            info = i
            return
        }
        if let url = Bundle.main.url(forResource: "extractors", withExtension: "js"),
           let s = try? String(contentsOf: url, encoding: .utf8), let c = makeContext(s).context {
            ctx = c
            var i = EngineInfo()
            i.fileName = "extractors.js"
            i.size = Int64(s.utf8.count)
            i.version = ExtractorEngine.version(c)
            info = i
            return
        }
        ctx = nil
        info = EngineInfo()
    }

    /// Builds a context and checks the script has what the app needs. Returns an error text on failure.
    private func makeContext(_ src: String) -> (context: JSContext?, error: String?) {
        let c = JSContext()!
        var jsError: String? = nil
        c.exceptionHandler = { _, ex in jsError = ex?.toString() }

        let http: @convention(block) (JSValue, JSValue) -> Void = { [weak self] req, cb in
            self?.performHTTP(req.toDictionary() as? [String: Any] ?? [:], cb)
        }
        c.setObject(unsafeBitCast(http, to: AnyObject.self), forKeyedSubscript: "__http" as NSString)
        c.setObject(ExtractorEngine.nativeLevel, forKeyedSubscript: "__native" as NSString)
        c.evaluateScript("function http(o){return new Promise(function(res,rej){__http(o,function(r){ if(r.error) rej(new Error(r.error)); else res(r); });});}")
        c.evaluateScript(src)
        if let e = jsError { return (nil, "script error: \(e)") }

        guard let fe = ExtractorEngine.global(c, ExtractorEngine.extractNames), fe.isObject else { return (nil, "hammelExtract() not found") }
        if let st = ExtractorEngine.global(c, ExtractorEngine.selfTestNames), st.isObject {
            if let r = st.call(withArguments: []), !r.toBool() { return (nil, "self-test failed") }
        }
        if let need = ExtractorEngine.global(c, ExtractorEngine.minNativeNames), need.isNumber, Int(need.toInt32()) > ExtractorEngine.nativeLevel {
            return (nil, "file needs a newer app version")
        }
        return (c, nil)
    }

    // MARK: Import / reset

    /// Imports a .js file picked from the Files app. Calls back on the main thread.
    func importFile(at url: URL, completion: @escaping (Result<Int, ExtractError>) -> Void) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let src = String(data: data, encoding: .utf8), !src.isEmpty else {
            completion(.failure(.message("cannot read file as text"))); return
        }
        let r = makeContext(src)
        guard let c = r.context else { completion(.failure(.message(r.error ?? "invalid"))); return }
        do { try data.write(to: userFile, options: .atomic) } catch { completion(.failure(.message(error.localizedDescription))); return }
        UserDefaults.standard.set(["name": url.lastPathComponent, "size": data.count, "date": Date()], forKey: metaKey)
        ctx = c
        reload()
        completion(.success(ExtractorEngine.version(c)))
    }

    func resetToBuiltIn() {
        try? FileManager.default.removeItem(at: userFile)
        UserDefaults.standard.removeObject(forKey: metaKey)
        reload()
    }

    // MARK: Native bridge

    private func performHTTP(_ o: [String: Any], _ cb: JSValue) {
        func reply(_ d: [String: Any]) { DispatchQueue.main.async { _ = cb.call(withArguments: [d]) } }
        guard let us = o["url"] as? String, let url = URL(string: us) else { reply(["error": "bad url"]); return }
        var r = URLRequest(url: url)
        r.httpMethod = (o["method"] as? String) ?? "GET"
        if let h = o["headers"] as? [String: Any] { for (k, v) in h { r.setValue("\(v)", forHTTPHeaderField: k) } }
        if r.value(forHTTPHeaderField: "User-Agent") == nil { r.setValue(HTTPDefaults.userAgent, forHTTPHeaderField: "User-Agent") }
        if let t = (o["timeout"] as? NSNumber)?.doubleValue, t > 0 { r.timeoutInterval = t }
        if (o["nocookies"] as? Bool) == true { r.httpShouldHandleCookies = false }   // asked by the script: no cookies, like a first visit
        if let b = o["body"] as? String { r.httpBody = b.data(using: .utf8) }
        session.dataTask(with: r) { data, resp, err in
            if let err = err { reply(["error": err.localizedDescription]); return }
            let h = resp as? HTTPURLResponse
            let d = data ?? Data()
            let text = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""
            var headers: [String: Any] = [:]
            for (k, v) in h?.allHeaderFields ?? [:] { if let ks = k as? String { headers[ks] = "\(v)" } }
            reply(["status": h?.statusCode ?? 0, "text": text, "url": h?.url?.absoluteString ?? "", "headers": headers])
        }.resume()
    }

    // MARK: Extract

    /// Runs hammelExtract(url). Must be called from the main thread; completion is called on the main thread, once.
    func extract(_ url: String, completion: @escaping (Result<YTResult, ExtractError>) -> Void) {
        guard let ctx = ctx, let fn = ExtractorEngine.global(ctx, ExtractorEngine.extractNames), fn.isObject else {
            completion(.failure(.engine)); return
        }
        var finished = false
        func finish(_ r: Result<YTResult, ExtractError>) {
            if finished { return }
            finished = true
            completion(r)
        }
        let ok: @convention(block) (JSValue) -> Void = { v in
            if v.isNull || v.isUndefined { finish(.failure(.unsupported)); return }
            guard let d = v.toDictionary() as? [String: Any], let res = ExtractorEngine.parse(d) else {
                finish(.failure(.message("empty result"))); return
            }
            finish(.success(res))
        }
        let fail: @convention(block) (JSValue) -> Void = { e in
            var m = e.toString() ?? "error"
            if let mv = e.objectForKeyedSubscript("message"), !mv.isUndefined, let s = mv.toString() { m = s }
            finish(.failure(.message(m)))
        }
        guard let p = fn.call(withArguments: [url]) else { finish(.failure(.message("no result"))); return }
        if p.isObject, p.hasProperty("then") {
            p.invokeMethod("then", withArguments: [unsafeBitCast(ok, to: AnyObject.self), unsafeBitCast(fail, to: AnyObject.self)])
        } else {
            ok(p)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 75) { finish(.failure(.message("timeout"))) }
    }

    private static func parse(_ d: [String: Any]) -> YTResult? {
        let fl = (d["formats"] as? [[String: Any]]) ?? []
        func i64(_ v: Any?) -> Int64 {
            if let n = v as? NSNumber { return n.int64Value }
            if let s = v as? String, let n = Int64(s) { return n }
            return 0
        }
        func hdr(_ v: Any?) -> [String: String] {
            (v as? [String: Any])?.mapValues { "\($0)" } ?? [:]
        }
        var out: [YTFormat] = []
        for f in fl {
            guard let url = f["url"] as? String, let kind = f["kind"] as? String else { continue }
            let audio = f["audio"] as? [String: Any]
            out.append(YTFormat(
                id: (f["id"] as? String) ?? UUID().uuidString,
                kind: kind,
                label: (f["label"] as? String) ?? "",
                detail: (f["detail"] as? String) ?? "",
                ext: (f["ext"] as? String) ?? (kind == "audio" ? "m4a" : "mp4"),
                height: Int(i64(f["height"])),
                size: i64(f["size"]),
                url: url,
                headers: hdr(f["headers"]),
                chunk: i64(f["chunk"]),
                audioURL: audio?["url"] as? String,
                audioSize: i64(audio?["size"]),
                audioHeaders: hdr(audio?["headers"]),
                audioChunk: i64(audio?["chunk"])
            ))
        }
        var items: [ExtractItem] = []
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for (n, it) in ((d["items"] as? [[String: Any]]) ?? []).enumerated() {
            guard let url = it["url"] as? String, !url.isEmpty else { continue }
            let t = (it["thumb"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let date = (it["date"] as? String).flatMap { iso.date(from: $0) }
            items.append(ExtractItem(id: "\(n)_" + ((it["id"] as? String) ?? ""),
                                     type: ((it["type"] as? String) == "video") ? 1 : 0,
                                     url: url, thumb: t, title: it["title"] as? String, date: date))
        }
        if out.isEmpty && items.isEmpty { return nil }
        let thumb = d["thumb"] as? String
        return YTResult(title: (d["title"] as? String) ?? "", uploader: (d["uploader"] as? String) ?? "",
                        duration: Int(i64(d["duration"])), thumb: thumb, formats: out, items: items)
    }
}
