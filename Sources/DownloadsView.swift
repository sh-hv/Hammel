import SwiftUI
import AVKit

struct ShareItem: Identifiable { let id = UUID(); let url: URL }

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private func byteString(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

// MARK: - Screen: two sections, "Downloading" and "Completed" (language follows the app language)

struct DownloadsView: View {
    @ObservedObject private var dm = DownloadManager.shared
    @EnvironmentObject var localizer: Localizer
    @Environment(\.appColor) var appColor
    @State private var preview: DownloadRecord? = nil
    @State private var shareItem: ShareItem? = nil
    @State private var toast: String? = nil

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("downloading_section".localized())) {
                    if dm.active.isEmpty {
                        Text("no_active_downloads".localized()).foregroundColor(.secondary)
                    }
                    ForEach(dm.active) { r in
                        ActiveDownloadRow(record: r, progress: dm.progress[r.id] ?? 0)
                    }
                }

                Section(header: Text("finished_section".localized()), footer: Text("files_hint".localized())) {
                    if dm.finished.isEmpty {
                        Text("no_finished_downloads".localized()).foregroundColor(.secondary)
                    }
                    ForEach(dm.finished) { r in
                        FinishedDownloadRow(record: r,
                                            onOpen: { openRecord(r) },
                                            onShare: { if let u = dm.fileURL(r) { shareItem = ShareItem(url: u) } },
                                            onSavePhotos: {
                                                dm.saveToPhotos(r) { ok in
                                                    flash(ok ? "saved_to_photos" : "permission_denied")
                                                }
                                            },
                                            onDelete: { remove(r.id) })
                    }
                    .onDelete { offsets in
                        let list = dm.finished
                        for i in offsets { remove(list[i].id) }
                    }
                }
            }
            .listStyle(InsetGroupedListStyle())
            .dockSpace()
            .navigationTitle("downloads_tab".localized())
            .overlay(alignment: .bottom) {
                if let t = toast {
                    Text(t)
                        .font(.footnote.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.black.opacity(0.8))
                        .clipShape(Capsule())
                        .padding(.bottom, 150)
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear { dm.pruneMissingFiles() }
        .sheet(item: $preview) { r in previewView(r) }
        .sheet(item: $shareItem) { ShareSheet(items: [$0.url]) }
    }

    @ViewBuilder
    private func previewView(_ r: DownloadRecord) -> some View {
        if let u = dm.fileURL(r), FileManager.default.fileExists(atPath: u.path) {
            if r.kind == "image" { FullScreenImageView(imageUrl: u.absoluteString) }
            else { AdvancedVideoPlayer(url: u).ignoresSafeArea() }
        } else {
            Text("file_missing".localized()).padding()
        }
    }

    /// Audio and video open in the app player (queue = every finished item of the same kind); images keep the picture viewer.
    private func openRecord(_ r: DownloadRecord) {
        guard r.kind != "image" else { preview = r; return }
        var items: [PlayerItem] = []
        var start = 0
        for rec in dm.finished where rec.kind == r.kind {
            guard let u = dm.fileURL(rec), FileManager.default.fileExists(atPath: u.path) else { continue }
            if rec.id == r.id { start = items.count }
            let tags = MediaTagger.guessTags(title: rec.title, uploader: rec.artist, platform: rec.platform)
            let isAudio = rec.kind == "audio"
            let who = isAudio ? tags.artist : (rec.artist ?? "")
            items.append(PlayerItem(id: rec.id, url: u,
                                    title: isAudio ? tags.title : rec.title,
                                    subtitle: who.isEmpty ? rec.platform.localized() : who,
                                    isVideo: rec.kind == "video", thumb: rec.thumb))
        }
        guard items.indices.contains(start), items[start].id == r.id else { preview = r; return }   // file missing
        PlayerManager.shared.play(items: items, startAt: start)
    }

    private func remove(_ id: String) {
        PlayerManager.shared.itemDeleted(id)
        dm.deleteFinished(id)
    }

    private func flash(_ key: String) {
        withAnimation { toast = key.localized() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { toast = nil } }
    }
}

// MARK: - Thumbnail

private struct DownloadThumb: View {
    let record: DownloadRecord
    var body: some View {
        ZStack {
            Color(.systemGray5)
            if let t = record.thumb, let u = URL(string: t) {
                SafeAsyncImage(url: u, placeholder: Image(systemName: "photo")).aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: record.kind == "audio" ? "music.note" : (record.kind == "image" ? "photo" : "film"))
                    .foregroundColor(.secondary)
            }
        }
        .frame(width: 54, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Row: in progress

struct ActiveDownloadRow: View {
    let record: DownloadRecord
    let progress: Double
    @Environment(\.appColor) var appColor
    @EnvironmentObject var localizer: Localizer

    private var statusText: String {
        switch record.state {
        case .downloading:
            if progress >= 0 {
                var s = "\(Int(progress * 100))%"
                if record.totalBytes > 0 { s += " • \(byteString(Int64(progress * Double(record.totalBytes)))) / \(byteString(record.totalBytes))" }
                return s
            }
            return "state_starting".localized()
        case .paused: return "state_paused".localized()
        case .merging: return (record.isMergeJob ? "state_merging" : "state_saving").localized()
        case .failed: return record.error ?? "state_failed".localized()
        case .finished: return ""
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            DownloadThumb(record: record)
            VStack(alignment: .leading, spacing: 6) {
                Text(record.title).font(.subheadline).lineLimit(2)
                switch record.state {
                case .downloading:
                    if progress >= 0 { ProgressView(value: progress).tint(appColor) }
                    else { ProgressView().progressViewStyle(LinearProgressViewStyle()).tint(appColor) }
                case .paused:
                    ProgressView(value: max(progress, 0)).tint(.gray)
                case .merging:
                    ProgressView().progressViewStyle(LinearProgressViewStyle()).tint(appColor)
                default:
                    EmptyView()
                }
                Text(statusText)
                    .font(.caption)
                    .foregroundColor(record.state == .failed ? .red : .secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            HStack(spacing: 14) {
                switch record.state {
                case .downloading:
                    Button { DownloadManager.shared.pause(record.id) } label: { Image(systemName: "pause.circle.fill") }
                case .paused:
                    Button { DownloadManager.shared.resume(record.id) } label: { Image(systemName: "play.circle.fill") }
                case .failed:
                    Button { DownloadManager.shared.retry(record.id) } label: { Image(systemName: "arrow.clockwise.circle.fill") }
                default:
                    EmptyView()
                }
                if record.state != .merging {
                    Button { DownloadManager.shared.cancel(record.id) } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                }
            }
            .font(.title2)
            .foregroundColor(appColor)
            .buttonStyle(BorderlessButtonStyle())
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Row: finished

struct FinishedDownloadRow: View {
    let record: DownloadRecord
    let onOpen: () -> Void
    let onShare: () -> Void
    let onSavePhotos: () -> Void
    let onDelete: () -> Void
    @Environment(\.appColor) var appColor
    @EnvironmentObject var localizer: Localizer

    private var kindText: String { ("kind_" + record.kind).localized() }

    private var detailText: String {
        var parts = [kindText]
        if let u = DownloadManager.shared.fileURL(record) {
            let size = AppPaths.fileSize(u)
            if size > 0 { parts.append(byteString(size)) }
        }
        if record.height > 0 { parts.append("\(record.height)p") }
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
        parts.append(f.string(from: record.created))
        return parts.joined(separator: " • ")
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                DownloadThumb(record: record)
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.fileName ?? record.title).font(.subheadline).lineLimit(2).foregroundColor(.primary)
                    Text(detailText).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(PlainButtonStyle())
        .contextMenu {
            Button(action: onShare) { Label("share".localized(), systemImage: "square.and.arrow.up") }
            if record.kind != "audio" {
                Button(action: onSavePhotos) { Label("save_to_photos".localized(), systemImage: "photo.on.rectangle") }
            }
            Button(role: .destructive, action: onDelete) { Label("delete".localized(), systemImage: "trash") }
        }
    }
}
