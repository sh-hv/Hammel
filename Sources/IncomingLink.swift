import Foundation
import UIKit

/// Links that arrive from outside the search box:
///  - the Share extension (hammel://open?u=<link>), when iOS lets it open the app
///  - a link copied to the clipboard (the Share extension always copies it too)
final class IncomingLink: ObservableObject {
    static let shared = IncomingLink()
    @Published var pending: String? = nil
    private let lastKey = "clipboard_last_change"
    private init() {}

    /// Hosts the app can handle (YouTube, TikTok, Pinterest, Snapchat, Instagram, X / Twitter).
    private static let hosts = ["youtu", "tiktok.com", "pinterest.", "pin.it", "instagram.com", "twitter.com", "x.com", "snapchat.com", "facebook.com", "fb.watch", "fb.com"]

    /// First http(s) link inside a text, without trailing punctuation.
    static func firstURL(in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "https?://[^\\s<>\"']+", options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        var u = ns.substring(with: m.range)
        let trailing = CharacterSet(charactersIn: ")]}.,;:!?\u{060C}\u{061B}")
        while let last = u.unicodeScalars.last, trailing.contains(last) { u.unicodeScalars.removeLast() }
        return u.isEmpty ? nil : u
    }

    static func isSupported(_ link: String) -> Bool {
        let l = link.lowercased()
        return hosts.contains { l.contains($0) }
    }

    /// hammel://open?u=<link>
    func handle(url: URL) {
        guard url.scheme?.lowercased() == "hammel",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let raw = comps.queryItems?.first(where: { $0.name == "u" })?.value,
              let link = IncomingLink.firstURL(in: raw) else { return }
        pending = link
    }

    /// Looks at the clipboard when the app comes to the front. Only reads it when it changed and holds a web link.
    func checkClipboard() {
        let pb = UIPasteboard.general
        let last = UserDefaults.standard.integer(forKey: lastKey)
        guard pb.changeCount != last else { return }
        pb.detectPatterns(for: [.probableWebURL]) { [weak self] result in
            guard case .success(let found) = result, found.contains(.probableWebURL) else { return }
            DispatchQueue.main.async {
                guard let self = self else { return }
                UserDefaults.standard.set(pb.changeCount, forKey: self.lastKey)
                guard let s = pb.string, let link = IncomingLink.firstURL(in: s), IncomingLink.isSupported(link) else { return }
                self.pending = link
            }
        }
    }
}
