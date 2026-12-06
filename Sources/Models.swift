import Foundation

struct UniversalMediaItem: Identifiable, Equatable {
    let id: String
    let url: String
    var type: Int                 // 0 image, 1 video
    let platform: String
    var thumbnailURL: String?
    var username: String?         // only used for Snapchat (never a URL)
    var title: String?
    var createdAt: Date?

    /// Always something readable, never the raw link.
    var displayTitle: String {
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        if platform == "snapchat", let u = username, !u.isEmpty, !u.hasPrefix("http") { return "@\(u)" }
        let p = platform.localized()
        return "\(p) • \(mediaTypeString())"
    }

    func mediaTypeString() -> String { type == 0 ? "image_label".localized() : "video_label".localized() }
    static func == (lhs: UniversalMediaItem, rhs: UniversalMediaItem) -> Bool { lhs.id == rhs.id }
}
