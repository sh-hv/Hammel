import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer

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

/// The system volume slider (follows the phone's real volume).
struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.showsRouteButton = false
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

// MARK: - Buttons

/// Soft press effect used by every player button.
struct PlayerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.90 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private func playerTap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }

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
                    Button { playerTap(); pm.toggle() } label: {
                        Image(systemName: pm.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44)
                    }
                    .buttonStyle(PlayerPressStyle())
                    Button { playerTap(); pm.next() } label: {
                        Image(systemName: "forward.fill").font(.title3).frame(width: 44, height: 44)
                    }
                    .buttonStyle(PlayerPressStyle())
                }
                .foregroundColor(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .background(.ultraThinMaterial)
            .contentShape(Rectangle())
            .onTapGesture { pm.showFull = true }
            .gesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { v in PlayerPresenter.shared.miniDragChanged(dy: v.translation.height) }
                    .onEnded { v in PlayerPresenter.shared.miniDragEnded(dy: v.translation.height, predictedDy: v.predictedEndTranslation.height) }
            )
        }
    }
}

extension View {
    /// Puts the mini player above the tab bar whenever something is loaded.
    func miniPlayerInset() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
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
