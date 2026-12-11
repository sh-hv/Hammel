import SwiftUI
import AVKit
import AVFoundation

// MARK: - Video surface (detached in the background so the sound keeps playing)

final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private var detached = false
    var player: AVPlayer? { didSet { if !detached { playerLayer.player = player } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer.videoGravity = .resizeAspect
        NotificationCenter.default.addObserver(self, selector: #selector(toBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(toForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func toBackground() {
        if PlayerManager.shared.pipController?.isPictureInPictureActive == true { return }
        detached = true
        playerLayer.player = nil
        PlayerManager.shared.resumeAfterDetach()
    }

    @objc private func toForeground() {
        detached = false
        playerLayer.player = player
    }
}

struct PlayerSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> PlayerLayerUIView {
        let v = PlayerLayerUIView()
        v.player = PlayerManager.shared.player
        PlayerManager.shared.attach(layer: v.playerLayer)
        return v
    }
    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {}
    static func dismantleUIView(_ uiView: PlayerLayerUIView, coordinator: ()) {
        PlayerManager.shared.detachLayer()
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .label
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Cover

struct PlayerArtwork: View {
    let image: UIImage?
    let isVideo: Bool
    @Environment(\.appColor) private var appColor

    var body: some View {
        ZStack {
            if let img = image {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [appColor.opacity(0.95), appColor.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: isVideo ? "film" : "music.note")
                    .font(.system(size: 30))
                    .foregroundColor(.white.opacity(0.9))
            }
        }
        .clipped()
    }
}

// MARK: - Mini player (above the tab bar)

struct MiniPlayerBar: View {
    @ObservedObject private var pm = PlayerManager.shared
    @Environment(\.appColor) private var appColor

    private var fraction: CGFloat {
        pm.duration > 0 ? CGFloat(min(1, max(0, pm.current / pm.duration))) : 0
    }

    var body: some View {
        if let item = pm.currentItem {
            VStack(spacing: 0) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Color.gray.opacity(0.25)
                        appColor.frame(width: g.size.width * fraction)
                    }
                }
                .frame(height: 2)

                HStack(spacing: 12) {
                    PlayerArtwork(image: pm.artwork, isVideo: item.isVideo)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(item.subtitle).font(.caption).foregroundColor(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Button { pm.toggle() } label: {
                        Image(systemName: pm.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 36, height: 36)
                    }
                    Button { pm.next() } label: {
                        Image(systemName: "forward.fill").font(.title3).frame(width: 36, height: 36)
                    }
                }
                .foregroundColor(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .background(.ultraThinMaterial)
            .contentShape(Rectangle())
            .onTapGesture { pm.showFull = true }
        }
    }
}

extension View {
    /// Puts the mini player above the tab bar whenever something is loaded.
    func miniPlayerInset() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }
}

// MARK: - Full player

struct FullPlayerView: View {
    @ObservedObject private var pm = PlayerManager.shared
    @Environment(\.appColor) private var appColor
    @EnvironmentObject var localizer: Localizer
    @State private var scrubbing = false
    @State private var scrubValue = 0.0
    @State private var showQueue = false

    private let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        ZStack {
            background
            if let item = pm.currentItem {
                VStack(spacing: 20) {
                    VStack(spacing: 20) {
                        topBar
                        media(item)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture().onEnded { if $0.translation.height > 120 { pm.showFull = false } })

                    info(item)
                    seekBar
                    transport
                    bottomRow(item)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
        }
        .sheet(isPresented: $showQueue) { QueueView() }
    }

    // MARK: pieces

    private var background: some View {
        ZStack {
            Color(.systemBackground)
            if let img = pm.artwork {
                Color.clear
                    .overlay(Image(uiImage: img).resizable().scaledToFill().blur(radius: 70).opacity(0.55))
                    .clipped()
            } else {
                LinearGradient(colors: [appColor.opacity(0.35), Color(.systemBackground)], startPoint: .top, endPoint: .bottom)
            }
            Color(.systemBackground).opacity(0.25)
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack {
            Button { pm.showFull = false } label: {
                Image(systemName: "chevron.down").font(.title3.weight(.semibold)).padding(10)
                    .background(.thinMaterial, in: Circle())
            }
            Spacer()
            Text("now_playing".localized()).font(.footnote.weight(.semibold)).foregroundColor(.secondary)
            Spacer()
            Menu {
                Section(header: Text("sleep_timer".localized())) {
                    ForEach([15, 30, 45, 60], id: \.self) { m in
                        Button("\(m) " + "minutes_short".localized()) { pm.setSleepTimer(minutes: m) }
                    }
                    if pm.sleepEndsAt != nil {
                        Button("sleep_off".localized()) { pm.setSleepTimer(minutes: nil) }
                    }
                }
                Button(role: .destructive) { pm.stop() } label: {
                    Label("stop_player".localized(), systemImage: "stop.circle")
                }
            } label: {
                Image(systemName: pm.sleepEndsAt != nil ? "moon.zzz.fill" : "ellipsis")
                    .font(.title3.weight(.semibold)).padding(10)
                    .background(.thinMaterial, in: Circle())
            }
        }
        .foregroundColor(.primary)
    }

    @ViewBuilder
    private func media(_ item: PlayerItem) -> some View {
        if item.isVideo {
            PlayerSurface()
                .aspectRatio(pm.videoAspect, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: UIScreen.main.bounds.height * 0.45)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
        } else {
            PlayerArtwork(image: pm.artwork, isVideo: false)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: UIScreen.main.bounds.height * 0.38)
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
                .padding(.horizontal, 6)
        }
    }

    private func info(_ item: PlayerItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title).font(.title3.bold()).lineLimit(2)
            Text(item.subtitle).font(.subheadline).foregroundColor(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shownTime: Double { scrubbing ? scrubValue : pm.current }

    private var seekBar: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(get: { shownTime }, set: { scrubValue = $0 }),
                   in: 0...max(pm.duration, 1),
                   onEditingChanged: { editing in
                       if editing { scrubValue = pm.current; scrubbing = true }
                       else { pm.seek(to: scrubValue); scrubbing = false }
                   })
                .tint(appColor)
            HStack {
                Text(timeString(shownTime))
                Spacer()
                Text("-" + timeString(max(0, pm.duration - shownTime)))
            }
            .font(.caption.monospacedDigit())
            .foregroundColor(.secondary)
        }
    }

    private var transport: some View {
        HStack {
            Button { pm.shuffle.toggle() } label: {
                Image(systemName: "shuffle").font(.body).foregroundColor(pm.shuffle ? appColor : .secondary)
            }
            Spacer()
            Button { pm.previous() } label: { Image(systemName: "backward.fill").font(.title2) }
            Spacer()
            Button { pm.skip(by: -15) } label: { Image(systemName: "gobackward.15").font(.title2) }
            Spacer()
            Button { pm.toggle() } label: {
                Image(systemName: pm.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 66))
            }
            Spacer()
            Button { pm.skip(by: 15) } label: { Image(systemName: "goforward.15").font(.title2) }
            Spacer()
            Button { pm.next() } label: { Image(systemName: "forward.fill").font(.title2) }
            Spacer()
            Button { pm.cycleRepeat() } label: {
                Image(systemName: pm.repeatMode == .one ? "repeat.1" : "repeat").font(.body)
                    .foregroundColor(pm.repeatMode == .off ? .secondary : appColor)
            }
        }
        .foregroundColor(.primary)
    }

    private func bottomRow(_ item: PlayerItem) -> some View {
        HStack(spacing: 26) {
            Menu {
                ForEach(speeds, id: \.self) { s in
                    Button {
                        pm.setRate(s)
                    } label: {
                        if pm.rate == s { Label(speedLabel(s), systemImage: "checkmark") } else { Text(speedLabel(s)) }
                    }
                }
            } label: {
                Text(speedLabel(pm.rate))
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(.thinMaterial, in: Capsule())
            }
            Spacer()
            if item.isVideo && AVPictureInPictureController.isPictureInPictureSupported() {
                Button { pm.togglePiP() } label: { Image(systemName: pm.pipActive ? "pip.exit" : "pip.enter") }
            }
            AirPlayButton().frame(width: 28, height: 28)
            Button { showQueue = true } label: { Image(systemName: "list.bullet") }
        }
        .font(.title3)
        .foregroundColor(.primary)
    }

    private func speedLabel(_ s: Float) -> String { String(format: "%g×", Double(s)) }

    private func timeString(_ s: Double) -> String {
        guard s.isFinite, s >= 0 else { return "0:00" }
        let t = Int(s)
        let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

// MARK: - Queue

struct QueueView: View {
    @ObservedObject private var pm = PlayerManager.shared
    @Environment(\.presentationMode) private var presentation
    @Environment(\.appColor) private var appColor

    var body: some View {
        NavigationView {
            List {
                ForEach(Array(pm.queue.enumerated()), id: \.element.id) { i, item in
                    Button { pm.jump(to: i) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.isVideo ? "film" : "music.note").foregroundColor(.secondary).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.subheadline).lineLimit(1).foregroundColor(.primary)
                                Text(item.subtitle).font(.caption).lineLimit(1).foregroundColor(.secondary)
                            }
                            Spacer()
                            if i == pm.index { Image(systemName: "waveform").foregroundColor(appColor) }
                        }
                    }
                }
            }
            .listStyle(PlainListStyle())
            .navigationTitle("queue_title".localized())
            .navigationBarItems(trailing: Button("ok_button".localized()) { presentation.wrappedValue.dismiss() })
        }
    }
}
