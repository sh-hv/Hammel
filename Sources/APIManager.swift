import Foundation

/// Talks to the remote API for Snapchat / Instagram / TikTok / Twitter / Pinterest.
/// (YouTube does not use this: it runs through the on-device extractor, see Extractor.swift.)
final class UniversalAPIManager: ObservableObject {
    @Published var isLoading = false
    @Published var mediaItems: [UniversalMediaItem] = []
    @Published var errorMessage: String?
    private let baseURL = "https://universal-downloader-gray.vercel.app/api"
    private var currentTask: URLSessionDataTask?

    func reset() {
        currentTask?.cancel()
        isLoading = false
        mediaItems = []
        errorMessage = nil
    }

    func fetchMedia(from input: String, platform: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { errorMessage = "empty_input_error".localized(); return }

        currentTask?.cancel()
        isLoading = true
        errorMessage = nil
        mediaItems = []

        let target = platform == "snapchat" ? "https://story.snapchat.com/@\(trimmed)" : trimmed
        guard let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let apiURL = URL(string: "\(baseURL)/\(platform)/download?url=\(encoded)") else {
            errorMessage = "invalid_url_error".localized()
            isLoading = false
            return
        }

        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 30
        request.setValue(HTTPDefaults.userAgent, forHTTPHeaderField: "User-Agent")

        currentTask = URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                self?.isLoading = false
                if let error = error {
                    if (error as NSError).code == NSURLErrorCancelled { return }
                    self?.errorMessage = error.localizedDescription
                    return
                }
                guard let data = data else { self?.errorMessage = "no_data_error".localized(); return }
                self?.parseMedia(data: data, platform: platform, inputUsername: trimmed)
            }
        }
        currentTask?.resume()
    }

    private func firstString(_ d: [String: Any], _ keys: [String]) -> String? {
        for k in keys {
            if let s = d[k] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
        }
        return nil
    }

    private func parseMedia(data: Data, platform: String, inputUsername: String) {
        do {
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let success = json["success"] as? Bool, success == true else {
                errorMessage = "no_results".localized()
                return
            }
            let titleKeys = ["title", "caption", "description", "desc", "text"]
            var items: [UniversalMediaItem] = []

            if platform == "snapchat",
               let dataObj = json["data"] as? [String: Any],
               let dataInner = dataObj["data"] as? [String: Any],
               let snapList = dataInner["snapList"] as? [[String: Any]] {
                for snap in snapList {
                    if let snapMediaType = snap["snapMediaType"] as? Int,
                       let snapUrls = snap["snapUrls"] as? [String: Any],
                       let mediaUrl = snapUrls["mediaUrl"] as? String {
                        let type = (snapMediaType == 1) ? 1 : 0
                        var thumb: String? = nil
                        if let preview = snapUrls["mediaPreviewUrl"] as? [String: Any], let previewUrl = preview["value"] as? String { thumb = previewUrl }
                        let createdAt: Date? = {
                            if let ts = snap["timestampInSec"] as? [String: Any], let value = ts["value"] as? String, let interval = TimeInterval(value) {
                                return Date(timeIntervalSince1970: interval)
                            }
                            return nil
                        }()
                        items.append(UniversalMediaItem(id: mediaUrl, url: mediaUrl, type: type, platform: platform, thumbnailURL: thumb, username: inputUsername, title: nil, createdAt: createdAt))
                    }
                }
            }
            else if platform == "meta",
                    let dataObj = json["data"] as? [String: Any],
                    let mediaArray = dataObj["data"] as? [[String: Any]] {
                let common = firstString(dataObj, titleKeys)
                for media in mediaArray {
                    if let videoUrl = media["url"] as? String {
                        items.append(UniversalMediaItem(id: videoUrl, url: videoUrl, type: 1, platform: "instagram", thumbnailURL: media["thumbnail"] as? String, username: nil, title: firstString(media, titleKeys) ?? common, createdAt: nil))
                    }
                }
            }
            else if platform == "tiktok", let dataObj = json["data"] as? [String: Any] {
                var downloadUrl: String? = nil
                if let u = dataObj["url"] as? String { downloadUrl = u }
                else if let u = dataObj["download"] as? String { downloadUrl = u }
                else if let u = dataObj["video"] as? String { downloadUrl = u }
                else if let ds = dataObj["downloads"] as? [[String: Any]], let first = ds.first, let u = first["url"] as? String { downloadUrl = u }
                if let u = downloadUrl {
                    items.append(UniversalMediaItem(id: u, url: u, type: 1, platform: "tiktok", thumbnailURL: dataObj["thumbnail"] as? String, username: nil, title: firstString(dataObj, titleKeys), createdAt: nil))
                }
            }
            else if platform == "pinterest", let dataObj = json["data"] as? [String: Any] {
                let thumbnail = dataObj["thumbnail"] as? String
                let t = firstString(dataObj, titleKeys)
                if let downloads = dataObj["downloads"] as? [[String: Any]] {
                    for d in downloads {
                        if let u = d["url"] as? String, let format = d["format"] as? String {
                            items.append(UniversalMediaItem(id: u, url: u, type: format == "MP4" ? 1 : 0, platform: platform, thumbnailURL: thumbnail, username: nil, title: t, createdAt: nil))
                        }
                    }
                }
            }
            else if platform == "twitter", let dataObj = json["data"] as? [String: Any] {
                let thumbnail = dataObj["thumbnail"] as? String
                let t = firstString(dataObj, titleKeys)
                if let type = dataObj["type"] as? String, type == "video", let videos = dataObj["videos"] as? [[String: Any]] {
                    for v in videos {
                        if let u = v["url"] as? String {
                            items.append(UniversalMediaItem(id: u, url: u, type: 1, platform: platform, thumbnailURL: thumbnail, username: nil, title: t, createdAt: nil))
                            break
                        }
                    }
                } else if let images = dataObj["images"] as? [[String: Any]] {
                    for img in images {
                        if let u = img["url"] as? String {
                            items.append(UniversalMediaItem(id: u, url: u, type: 0, platform: platform, thumbnailURL: u, username: nil, title: t, createdAt: nil))
                        }
                    }
                }
            }

            // Several items with the same caption: number them.
            if items.count > 1 {
                for i in items.indices { if let t = items[i].title { items[i].title = "\(t) (\(i + 1))" } }
            }

            if items.isEmpty { errorMessage = "no_results".localized() } else { mediaItems = items }
        } catch {
            errorMessage = "parsing_error".localized()
        }
    }
}

enum HTTPDefaults {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 15_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.0 Mobile/15E148 Safari/604.1"
}
