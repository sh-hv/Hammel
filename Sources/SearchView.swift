import SwiftUI
import AVKit

// MARK: - Row for API results (Snapchat / Instagram / Twitter)

struct MediaListItemView: View {
    let mediaItem: UniversalMediaItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onDownload: () -> Void
    @State private var showPreview = false
    @Environment(\.appColor) var appColor
    @EnvironmentObject var localizer: Localizer

    private var canPreview: Bool {
        mediaItem.type == 0 || !(mediaItem.platform == "instagram" || mediaItem.platform == "tiktok")
    }

    private var subtitle: String {
        var parts = [mediaItem.platform.localized(), mediaItem.mediaTypeString()]
        if let d = mediaItem.createdAt {
            let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
            parts.append(f.string(from: d))
        }
        return parts.joined(separator: " • ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onSelect) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundColor(isSelected ? appColor : .secondary)
            }
            .buttonStyle(PlainButtonStyle())

            Button(action: { if canPreview { showPreview = true } }) {
                ZStack {
                    SafeAsyncImage(url: URL(string: mediaItem.thumbnailURL ?? ""), placeholder: Image(systemName: "photo"))
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 64, height: 64)
                        .background(Color(.systemGray5))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    if mediaItem.type == 1 {
                        Image(systemName: "play.circle.fill").font(.title3).foregroundColor(.white).shadow(radius: 2)
                    }
                }
            }
            .buttonStyle(PlainButtonStyle())

            VStack(alignment: .leading, spacing: 4) {
                Text(mediaItem.displayTitle).font(.subheadline).lineLimit(2).foregroundColor(.primary)
                Text(subtitle).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)

            Button(action: onDownload) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 32)).foregroundColor(appColor)
            }
            .buttonStyle(PlainButtonStyle())
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showPreview) {
            if mediaItem.type == 0 {
                FullScreenImageView(imageUrl: mediaItem.url)
            } else if let u = URL(string: mediaItem.url) {
                AdvancedVideoPlayer(url: u).ignoresSafeArea()
            }
        }
    }
}

// MARK: - Extractor result (quality buttons: YouTube / TikTok / Pinterest)

struct ExtractorResultView: View {
    let result: YTResult
    let onDownload: (YTFormat) -> Void
    @Environment(\.appColor) var appColor
    @EnvironmentObject var localizer: Localizer

    /// One entry per height up to 1080p. A ready-made file (muxed) wins over video+audio at the same height.
    /// Formats with no known height (for example TikTok "Standard" / "Original") are each kept as their own entry.
    private var qualities: [YTFormat] {
        var byKey: [String: YTFormat] = [:]
        var order: [String] = []
        for f in result.formats where f.kind != "audio" && f.height <= 1080 {
            let key = f.height > 0 ? "h\(f.height)" : "i\(f.id)"
            if let cur = byKey[key] {
                if cur.kind != "muxed" && f.kind == "muxed" { byKey[key] = f }
            } else { byKey[key] = f; order.append(key) }
        }
        let list = order.compactMap { byKey[$0] }
        return list.enumerated().sorted { a, b in
            a.element.height != b.element.height ? a.element.height > b.element.height : a.offset < b.offset
        }.map { $0.element }
    }
    private var audio: YTFormat? { result.formats.first { $0.kind == "audio" } }

    private func sizeText(_ f: YTFormat) -> String {
        f.size > 0 ? ByteCountFormatter.string(fromByteCount: f.size, countStyle: .file) : "MP4"
    }

    private var durationText: String {
        let d = result.duration
        if d <= 0 { return "" }
        let h = d / 3600, m = (d % 3600) / 60, s = d % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The box is always 16:9. The picture sits inside it and can never change its size
            // (tall videos used to stretch the card and break the screen).
            Color(.systemGray5)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay(
                    SafeAsyncImage(url: URL(string: result.thumb ?? ""), placeholder: Image(systemName: "play.rectangle"))
                        .aspectRatio(contentMode: .fit)
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            Text(result.title).font(.headline).lineLimit(3)
            HStack(spacing: 6) {
                if !result.uploader.isEmpty { Text(result.uploader) }
                if !result.uploader.isEmpty && !durationText.isEmpty { Text("•") }
                if !durationText.isEmpty { Text(durationText) }
            }
            .font(.caption).foregroundColor(.secondary)

            Text("quality_header".localized()).font(.subheadline).foregroundColor(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                ForEach(qualities) { f in
                    Button(action: { onDownload(f) }) {
                        VStack(spacing: 2) {
                            Text(f.label).font(.headline)
                            Text(sizeText(f)).font(.caption2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(appColor)
                        .foregroundColor(Color(.systemBackground))
                        .cornerRadius(12)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                if let a = audio {
                    Button(action: { onDownload(a) }) {
                        VStack(spacing: 2) {
                            Text("audio_only".localized()).font(.headline)
                            Text("M4A • " + (a.size > 0 ? ByteCountFormatter.string(fromByteCount: a.size, countStyle: .file) : "AAC")).font(.caption2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color(.systemGray5))
                        .foregroundColor(.primary)
                        .cornerRadius(12)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: - Extractor list result (Snapchat stories, TikTok photo posts, X posts)

struct ExtractorItemsView: View {
    let result: YTResult
    let items: [UniversalMediaItem]
    let selectedIDs: Set<String>
    let onToggle: (UniversalMediaItem) -> Void
    let onDownload: (UniversalMediaItem) -> Void
    let onDownloadMany: ([UniversalMediaItem]) -> Void
    let onDownloadAudio: (YTFormat) -> Void
    @Environment(\.appColor) var appColor
    @EnvironmentObject var localizer: Localizer

    private var audio: YTFormat? { result.formats.first { $0.kind == "audio" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SafeAsyncImage(url: URL(string: result.thumb ?? ""), placeholder: Image(systemName: "person.crop.circle"))
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 52, height: 52)
                    .background(Color(.systemGray5))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.title).font(.headline).lineLimit(2)
                    if !result.uploader.isEmpty { Text(result.uploader).font(.caption).foregroundColor(.secondary) }
                }
                Spacer(minLength: 0)
            }

            HStack {
                Text("\(items.count) \("items_available".localized())").font(.caption).foregroundColor(.secondary)
                Spacer()
                if selectedIDs.isEmpty {
                    Button { onDownloadMany(items) } label: {
                        Text("download_all".localized())
                            .font(.caption.bold()).foregroundColor(Color(.systemBackground))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(appColor).cornerRadius(20)
                    }
                    .buttonStyle(PlainButtonStyle())
                } else {
                    Text("\(selectedIDs.count) \("selected".localized())").font(.caption).foregroundColor(appColor)
                    Button { onDownloadMany(items.filter { selectedIDs.contains($0.id) }) } label: {
                        Text("download_selected".localized())
                            .font(.caption.bold()).foregroundColor(Color(.systemBackground))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(appColor).cornerRadius(20)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }

            LazyVStack(spacing: 8) {
                ForEach(items) { item in
                    MediaListItemView(
                        mediaItem: item,
                        isSelected: selectedIDs.contains(item.id),
                        onSelect: { onToggle(item) },
                        onDownload: { onDownload(item) }
                    )
                    Divider()
                }
            }

            if let a = audio {
                Button { onDownloadAudio(a) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "music.note")
                            .font(.title3).foregroundColor(Color(.systemBackground))
                            .frame(width: 44, height: 44).background(appColor)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("sound_label".localized()).font(.subheadline.weight(.semibold)).foregroundColor(.primary)
                            Text(a.detail.isEmpty ? "M4A" : a.detail).font(.caption).foregroundColor(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 32)).foregroundColor(appColor)
                    }
                    .padding(10)
                    .background(Color(.systemGray6))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: - Search screen

struct SearchView: View {
    enum Platform: String, CaseIterable {
        case snapchat, instagram, twitter, facebook, tiktok, pinterest, youtube

        /// Every platform runs through the on-device extractor (extractors.js).
        /// Only Instagram keeps the remote API as a fallback when the extractor fails.
        var apiFallback: String? {
            switch self {
            case .instagram: return "meta"
            default: return nil
            }
        }
    }

    @State private var selectedPlatform: Platform = .snapchat
    @State private var inputText = ""
    @State private var showHistory = false
    @State private var alertMsg = ""
    @State private var showAlert = false
    @State private var toast: String? = nil
    @State private var exResult: YTResult? = nil
    @State private var exSource = ""
    @State private var exPlatform = "youtube"
    @State private var exLoading = false
    @State private var selectedItemIDs = Set<String>()
    @Environment(\.appColor) var appColor
    @EnvironmentObject var localizer: Localizer
    @StateObject private var api = UniversalAPIManager()
    @ObservedObject private var incoming = IncomingLink.shared
    @StateObject private var history = SearchHistoryManager()
    @FocusState private var isInputFocused: Bool

    private var isBusy: Bool { api.isLoading || exLoading }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 20) {
                    BannerCarousel()
                        .padding(.bottom, 8)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("choose_platform".localized())
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Platform.allCases, id: \.self) { p in
                                    Button(action: { selectPlatform(p) }) {
                                        Text(p.rawValue.localized())
                                            .font(.footnote)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(selectedPlatform == p ? appColor : Color(.secondarySystemGroupedBackground))
                                            .foregroundColor(selectedPlatform == p ? Color(.systemBackground) : .primary)
                                            .clipShape(RoundedRectangle(cornerRadius: 20))
                                    }
                                    .buttonStyle(PlainButtonStyle())
                                }
                            }
                        }
                    }
                    .padding(.horizontal)

                    VStack(alignment: .leading, spacing: 6) {
                        Text((selectedPlatform == .snapchat ? "enter_username" : "enter_url").localized())
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        HStack {
                            TextField((selectedPlatform == .snapchat ? "username_placeholder" : "link_placeholder").localized(), text: $inputText)
                                .padding(12)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(appColor.opacity(0.12), lineWidth: 1))
                                .autocapitalization(.none)
                                .disableAutocorrection(true)
                                .focused($isInputFocused)
                                .onSubmit { performSearch() }

                            Button(action: performSearch) {
                                Image(systemName: "sparkle.magnifyingglass")
                                    .font(.title2)
                                    .foregroundColor(Color(.systemBackground))
                                    .frame(width: 46, height: 46)
                                    .background(appColor)
                                    .clipShape(Circle())
                            }
                            .disabled(inputText.isEmpty || isBusy)
                        }
                    }
                    .padding(.horizontal)

                    if isBusy { ProgressView().padding() }

                    if let r = exResult {
                        if r.items.isEmpty {
                            ExtractorResultView(result: r) { f in
                                DownloadManager.shared.enqueueExtracted(result: r, format: f, source: exSource, platform: exPlatform)
                                showToast("added_to_downloads")
                            }
                            .padding(.horizontal)
                        } else {
                            ExtractorItemsView(
                                result: r,
                                items: currentItems,
                                selectedIDs: selectedItemIDs,
                                onToggle: { toggleSelection(for: $0) },
                                onDownload: { download($0) },
                                onDownloadMany: { downloadMany($0) },
                                onDownloadAudio: { f in
                                    DownloadManager.shared.enqueueExtracted(result: r, format: f, source: exSource, platform: exPlatform)
                                    showToast("added_to_downloads")
                                }
                            )
                            .padding(.horizontal)
                        }
                    } else if !api.mediaItems.isEmpty {
                        HStack {
                            Text("\(api.mediaItems.count) \("items_available".localized())")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            if !selectedItemIDs.isEmpty {
                                Text("\(selectedItemIDs.count) \("selected".localized())")
                                    .font(.caption)
                                    .foregroundColor(appColor)
                                Button(action: downloadSelected) {
                                    Text("download_selected".localized())      // text only, no icon
                                        .font(.caption.bold())
                                        .foregroundColor(Color(.systemBackground))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(appColor)
                                        .cornerRadius(20)
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                        .padding(.horizontal)

                        LazyVStack(spacing: 8) {
                            ForEach(api.mediaItems) { item in
                                MediaListItemView(
                                    mediaItem: item,
                                    isSelected: selectedItemIDs.contains(item.id),
                                    onSelect: { toggleSelection(for: item) },
                                    onDownload: { download(item) }
                                )
                                Divider()
                            }
                        }
                        .padding(.horizontal)
                    }

                    Spacer(minLength: 30)
                }
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 30)
            }
            .dockSpace()
            .onTapGesture { isInputFocused = false }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showHistory = true }) {
                        Image(systemName: "clock.arrow.circlepath").font(.body.weight(.semibold)).foregroundColor(appColor)
                    }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Text("app_name".localized()).font(.headline).foregroundColor(appColor)
                }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .sheet(isPresented: $showHistory) {
                SearchHistoryView(manager: history) { query in
                    inputText = query
                    performSearch()
                }
            }
            .alert(isPresented: $showAlert) {
                Alert(title: Text("alert_title".localized()), message: Text(alertMsg),
                      dismissButton: .default(Text("ok_button".localized())))
            }
            .onReceive(incoming.$pending) { link in
                guard let link = link else { return }
                DispatchQueue.main.async { incoming.pending = nil; handleIncoming(link) }
            }
            .onReceive(api.$errorMessage) { newValue in
                if let err = newValue, !err.isEmpty {
                    alertMsg = err
                    showAlert = true
                }
            }
            .overlay(alignment: .bottom) {
                if let t = toast {
                    Text(t)
                        .font(.footnote.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.black.opacity(0.8))
                        .clipShape(Capsule())
                        .padding(.bottom, 150)
                        .transition(.opacity)
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    // MARK: Actions

    private func selectPlatform(_ p: Platform) {
        selectedPlatform = p
        inputText = ""
        selectedItemIDs.removeAll()
        exResult = nil
        api.reset()
    }

    private func showToast(_ key: String) {
        withAnimation { toast = key.localized() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { toast = nil } }
    }

    /// A link shared from another app (or copied): pick the matching platform tab and start.
    private func handleIncoming(_ link: String) {
        let l = link.lowercased()
        let target: Platform
        if l.contains("youtu") { target = .youtube }
        else if l.contains("tiktok") { target = .tiktok }
        else if l.contains("pinterest") || l.contains("pin.it") { target = .pinterest }
        else if l.contains("snapchat.com") { target = .snapchat }
        else if l.contains("facebook.com") || l.contains("fb.watch") || l.contains("fb.com") { target = .facebook }
        else if l.contains("instagram.com") { target = .instagram }
        else if l.contains("twitter.com") || l.contains("x.com") { target = .twitter }
        else { return }
        selectPlatform(target)
        inputText = link
        performSearch()
    }

    private func performSearch() {
        var text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        // the box may hold a whole shared message: keep only the first link (Snapchat takes a user name, so it is left alone)
        if selectedPlatform != .snapchat, let link = IncomingLink.firstURL(in: text) {
            text = link
            inputText = link
        }
        guard !text.isEmpty else {
            alertMsg = "empty_input_error".localized()
            showAlert = true
            return
        }
        history.add(text)
        selectedItemIDs.removeAll()
        isInputFocused = false

        searchExtractor(text)
    }

    /// Platform name stored with the download, taken from the link itself (so a YouTube link pasted under another tab is still labelled YouTube).
    private func detectPlatform(_ link: String) -> String {
        let l = link.lowercased()
        if l.contains("youtu") { return "youtube" }
        if l.contains("tiktok") { return "tiktok" }
        if l.contains("pinterest") || l.contains("pin.it") { return "pinterest" }
        if l.contains("snapchat") { return "snapchat" }
        if l.contains("facebook.com") || l.contains("fb.watch") || l.contains("fb.com") { return "facebook" }
        let host = URL(string: link)?.host?.lowercased() ?? ""
        if ["x.com", "twitter.com", "fxtwitter.com", "vxtwitter.com", "t.co"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return "twitter" }
        return selectedPlatform.rawValue
    }

    /// Every link goes through the extractor that runs on this device. A Snapchat user name becomes its profile link.
    private func searchExtractor(_ typed: String) {
        var link = typed
        if selectedPlatform == .snapchat {
            link = IncomingLink.firstURL(in: typed)
                ?? "https://www.snapchat.com/@" + typed.trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        }
        api.reset()
        exLoading = true
        exResult = nil
        ExtractorEngine.shared.extract(link) { result in
            exLoading = false
            switch result {
            case .success(let r):
                exSource = link
                exPlatform = detectPlatform(link)
                exResult = r
            case .failure(let e):
                // Instagram: the remote API is only a fallback
                if let name = selectedPlatform.apiFallback {
                    api.fetchMedia(from: typed, platform: name)
                    return
                }
                switch e {
                case .engine: alertMsg = "engine_failed".localized()
                case .unsupported: alertMsg = "yt_invalid".localized()
                case .message(let m): alertMsg = "extract_failed".localized() + "\n" + m
                }
                showAlert = true
            }
        }
    }

    /// The rows of the list that is on screen (extractor list result, or the remote API list).
    private var currentItems: [UniversalMediaItem] {
        if let r = exResult, !r.items.isEmpty {
            return r.items.map {
                UniversalMediaItem(id: $0.id, url: $0.url, type: $0.type, platform: exPlatform,
                                   thumbnailURL: $0.thumb, username: nil, title: $0.title, createdAt: $0.date)
            }
        }
        return api.mediaItems
    }

    private func downloadMany(_ list: [UniversalMediaItem]) {
        for item in list { DownloadManager.shared.enqueue(item: item) }
        selectedItemIDs.removeAll()
        if !list.isEmpty { showToast("added_to_downloads") }
    }

    private func toggleSelection(for item: UniversalMediaItem) {
        if selectedItemIDs.contains(item.id) { selectedItemIDs.remove(item.id) } else { selectedItemIDs.insert(item.id) }
    }

    private func download(_ item: UniversalMediaItem) {
        DownloadManager.shared.enqueue(item: item)
        showToast("added_to_downloads")
    }

    private func downloadSelected() {
        let chosen = currentItems.filter { selectedItemIDs.contains($0.id) }
        for item in chosen { DownloadManager.shared.enqueue(item: item) }
        selectedItemIDs.removeAll()
        if !chosen.isEmpty { showToast("added_to_downloads") }
    }
}
