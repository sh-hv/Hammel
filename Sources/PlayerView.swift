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

/// A second picture of the same player for the mini player (Picture in Picture stays with the big one).
struct MiniVideoSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> PlayerLayerUIView {
        let v = PlayerLayerUIView()
        v.isUserInteractionEnabled = false      // taps go to the mini player
        v.player = PlayerManager.shared.player
        return v
    }
    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {}
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .label
        v.activeTintColor = .label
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
        v.tintColor = .label
        let clear = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28)).image { _ in }
        v.setVolumeThumbImage(clear, for: .normal)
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

    var body: some View {
        ZStack {
            if let img = image {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Color(.systemGray5)
                Image(systemName: isVideo ? "film" : "music.note")
                    .font(.system(size: 30))
                    .foregroundColor(.secondary)
            }
        }
        .clipped()
    }
}

// MARK: - Moving title

/// One line that scrolls in a loop when it is too long for its place. Arabic / Hebrew titles start at the right.
struct MarqueeTitle: View {
    let text: String
    @State private var start = Date()
    @Environment(\.layoutDirection) private var direction

    private let gap: CGFloat = 40
    private let speed = 30.0        // points per second
    private let pause = 2.0         // seconds to wait before each round

    private var textWidth: CGFloat {
        let size = UIFont.preferredFont(forTextStyle: .subheadline).pointSize
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private var isRTL: Bool {
        guard let first = text.unicodeScalars.first(where: { $0.properties.isAlphabetic }) else { return false }
        return (0x0590...0x08FF).contains(first.value) || (0xFB1D...0xFEFF).contains(first.value)
    }

    private var line: some View {
        Text(text).font(.subheadline.weight(.semibold)).lineLimit(1)
    }

    var body: some View {
        line.hidden()
            .frame(maxWidth: .infinity)
            .overlay(GeometryReader { g in
                if textWidth <= g.size.width {
                    line.frame(width: g.size.width, alignment: .leading)
                } else {
                    TimelineView(.animation) { timeline in
                        let x = travelled(at: timeline.date)
                        HStack(spacing: gap) {
                            line.fixedSize()
                            line.fixedSize()
                        }
                        .offset(x: isRTL ? x : -x)
                        .frame(width: g.size.width, alignment: isRTL ? .trailing : .leading)
                        .clipped()
                        .mask(fade(x, width: g.size.width))
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .environment(\.layoutDirection, direction)
                }
            })
    }

    /// Distance scrolled in this round: speeds up gently, moves steadily, then slows down into place.
    private func travelled(at date: Date) -> CGFloat {
        let distance = Double(textWidth + gap)
        let ramp = 0.8
        let moving = distance / speed + ramp
        let t = date.timeIntervalSince(start).truncatingRemainder(dividingBy: pause + moving) - pause
        if t <= 0 { return 0 }
        if t < ramp { return CGFloat(speed * t * t / (2 * ramp)) }
        if t < moving - ramp { return CGFloat(speed * (t - ramp / 2)) }
        let left = moving - t
        return CGFloat(distance - speed * left * left / (2 * ramp))
    }

    /// Soft edges. The side where reading starts is sharp while the title rests, and fades as it moves.
    private func fade(_ x: CGFloat, width: CGFloat) -> some View {
        let edge: CGFloat = 16
        let amount = max(0, min(1, x / edge, (textWidth + gap - x) / edge))
        let startSide = Color.black.opacity(Double(1 - amount))
        let stop = min(0.4, edge / max(width, 1))
        return LinearGradient(gradient: Gradient(stops: [
            .init(color: isRTL ? .clear : startSide, location: 0),
            .init(color: .black, location: stop),
            .init(color: .black, location: 1 - stop),
            .init(color: isRTL ? startSide : .clear, location: 1)
        ]), startPoint: .leading, endPoint: .trailing)
    }
}

// MARK: - Mini player (floating capsule above the dock)

struct MiniPlayerBar: View {
    @ObservedObject private var pm = PlayerManager.shared

    /// Same proportions as the big picture, so it shrinks into place without being cut.
    private func thumbSize(_ item: PlayerItem) -> CGSize {
        var aspect: CGFloat = 1
        if item.isVideo { aspect = pm.videoAspect }
        else if let s = pm.artwork?.size, s.height > 0 { aspect = s.width / s.height }
        aspect = max(aspect, 0.1)
        let width = min(64, 36 * aspect)
        return CGSize(width: width, height: width / aspect)
    }

    @ViewBuilder
    private func thumbnail(_ item: PlayerItem) -> some View {
        if item.isVideo {
            MiniVideoSurface()      // the video keeps playing inside the mini player
        } else {
            PlayerArtwork(image: pm.artwork, isVideo: false)
        }
    }

    var body: some View {
        if let item = pm.currentItem {
            HStack(spacing: 10) {
                thumbnail(item)
                    .frame(width: thumbSize(item).width, height: thumbSize(item).height)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { PlayerPresenter.shared.miniArtFrame = g.frame(in: .global) }
                            .onChange(of: g.frame(in: .global)) { PlayerPresenter.shared.miniArtFrame = $0 }
                    })
                VStack(alignment: .leading, spacing: 1) {
                    MarqueeTitle(text: item.title).id(item.title)     // a new title starts from its beginning
                    Text(item.subtitle).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { pm.toggle() } label: {
                    Image(systemName: pm.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 42, height: 42)
                }
                .buttonStyle(PlayerPressStyle())
                Button { pm.next() } label: {
                    Image(systemName: "forward.fill").font(.body).frame(width: 42, height: 42)
                }
                .buttonStyle(PlayerPressStyle())
            }
            .foregroundColor(.primary)
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 56)
            .dockGlass()
            .contentShape(Capsule())
            .onTapGesture { pm.showFull = true }
            .gesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .onChanged { v in PlayerPresenter.shared.miniDragChanged(dy: v.translation.height) }
                    .onEnded { v in PlayerPresenter.shared.miniDragEnded(dy: v.translation.height, predictedDy: v.predictedEndTranslation.height) }
            )
        }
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
