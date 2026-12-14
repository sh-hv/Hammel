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
        }
    }
}

extension View {
    /// Puts the mini player above the tab bar whenever something is loaded.
    func miniPlayerInset() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }
}

/// Blurred cover behind the player. It is its own view and flattened once, so it is not re-drawn
/// every time the playback time changes (this is what made the player feel heavy).
struct PlayerBackground: View {
    let image: UIImage?
    let tint: Color

    var body: some View {
        ZStack {
            Color(.systemBackground)
            if let img = image {
                Color.clear
                    .overlay(Image(uiImage: img).resizable().scaledToFill().blur(radius: 70).opacity(0.55))
                    .clipped()
            } else {
                LinearGradient(colors: [tint.opacity(0.35), Color(.systemBackground)], startPoint: .top, endPoint: .bottom)
            }
            Color(.systemBackground).opacity(0.25)
        }
        .drawingGroup()
        .ignoresSafeArea()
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
    @State private var dragY: CGFloat = 0          // how far the player has been pulled down

    private let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    private var compact: Bool { UIScreen.main.bounds.height < 700 }

    private var dragProgress: CGFloat { min(max(dragY / 500, 0), 1) }

    var body: some View {
        ZStack {
            PlayerBackground(image: pm.artwork, tint: appColor)
                .clipShape(RoundedRectangle(cornerRadius: dragY > 0 ? 38 : 0, style: .continuous))
            if let item = pm.currentItem {
                VStack(spacing: 0) {
                    // top: takes whatever height is left; the cover / video is centred in it
                    VStack(spacing: 0) {
                        grabber
                        GeometryReader { g in
                            media(item, in: g.size)
                                .frame(width: g.size.width, height: g.size.height)
                        }
                    }

                    // bottom: the controls always sit at the bottom of the screen
                    VStack(spacing: compact ? 10 : 16) {
                        info(item)
                        seekBar
                        transport
                        volumeRow
                        bottomBar(item)
                    }
                    .padding(.top, 10)
                }
                .frame(maxWidth: 560)          // on iPad / landscape the controls do not stretch over the whole width
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
            }
        }
        .contentShape(Rectangle())
        .scaleEffect(1 - dragProgress * 0.08, anchor: .top)     // it shrinks a little while you pull it down
        .offset(y: dragY)
        .gesture(dismissDrag)
        .sheet(isPresented: $showQueue) { QueueView() }
    }

    /// Pull down from anywhere: the player follows your finger and the app shows underneath.
    /// Let go past the middle (or flick) and it slides away; otherwise it springs back.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                if dragY == 0 && !(v.translation.height > 0 && v.translation.height > abs(v.translation.width)) { return }
                dragY = max(0, v.translation.height)
            }
            .onEnded { v in
                if dragY > 130 || v.predictedEndTranslation.height > 420 {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { pm.showFull = false }
                } else {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { dragY = 0 }
                }
            }
    }

    // MARK: pieces

    /// The small bar at the top: tap or swipe down to close.
    private var grabber: some View {
        Button { withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { pm.showFull = false } } label: {
            Capsule()
                .fill(Color.primary.opacity(0.3))
                .frame(width: 40, height: 5)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(PlayerPressStyle())
    }

    /// Cover and video share the same spot. It fits the free space for any screen size, has soft Apple-style
    /// (continuous) corners, grows while playing and shrinks when paused.
    @ViewBuilder
    private func media(_ item: PlayerItem, in size: CGSize) -> some View {
        let ar = mediaAspect(item)
        let box = fitted(aspect: ar, in: CGSize(width: max(size.width - 12, 1), height: max(size.height - 12, 1)))
        Group {
            if item.isVideo {
                PlayerSurface()
            } else {
                PlayerArtwork(image: pm.artwork, isVideo: false)
            }
        }
        .frame(width: box.width, height: box.height)
        .clipShape(RoundedRectangle(cornerRadius: artRadius(box), style: .continuous))
        .shadow(color: .black.opacity(pm.isPlaying ? 0.38 : 0.15), radius: pm.isPlaying ? 24 : 8, y: pm.isPlaying ? 12 : 4)
        .scaleEffect(pm.isPlaying ? 1 : (item.isVideo ? 0.94 : 0.88))
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: pm.isPlaying)
    }

    /// Apple keeps the corners of the cover small and soft: about 3% of its width (roughly 8-12 pt), continuous curve.
    private func artRadius(_ box: CGSize) -> CGFloat {
        min(max(min(box.width, box.height) * 0.03, 8), 12)
    }

    /// Width / height of what is shown: the video's own shape, or the cover's own shape (never cropped).
    private func mediaAspect(_ item: PlayerItem) -> CGFloat {
        if item.isVideo {
            let a = CGFloat(pm.videoAspect)
            return a.isFinite && a > 0 ? min(max(a, 0.4), 2.4) : 16.0 / 9.0
        }
        if let img = pm.artwork, img.size.height > 0 {
            return min(max(img.size.width / img.size.height, 0.6), 1.8)
        }
        return 1
    }

    private func fitted(aspect: CGFloat, in size: CGSize) -> CGSize {
        var w = size.width
        var h = w / aspect
        if h > size.height { h = size.height; w = h * aspect }
        return CGSize(width: w, height: h)
    }

    private func info(_ item: PlayerItem) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.85)
                Text(item.subtitle).font(.title3).foregroundColor(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button(role: .destructive) { pm.stop() } label: {
                    Label("stop_player".localized(), systemImage: "stop.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.primary)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.primary.opacity(0.12)))
            }
            .buttonStyle(PlayerPressStyle())
        }
    }

    private var shownTime: Double { scrubbing ? scrubValue : pm.current }

    /// Thin bar that gets thicker while you drag it.
    private var seekBar: some View {
        VStack(spacing: 4) {
            GeometryReader { g in
                let w = max(g.size.width, 1)
                let frac = pm.duration > 0 ? CGFloat(min(1, max(0, shownTime / pm.duration))) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.18))
                    Capsule().fill(Color.primary.opacity(scrubbing ? 0.95 : 0.7)).frame(width: w * frac)
                }
                .frame(height: scrubbing ? 12 : 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            if !scrubbing { scrubbing = true }
                            let f = min(1, max(0, v.location.x / w))
                            scrubValue = Double(f) * pm.duration
                        }
                        .onEnded { _ in
                            pm.seek(to: scrubValue)
                            scrubbing = false
                        }
                )
            }
            .frame(height: 24)
            .animation(.easeOut(duration: 0.15), value: scrubbing)

            HStack {
                Text(timeString(shownTime))
                Spacer()
                Text("-" + timeString(max(0, pm.duration - shownTime)))
            }
            .font(.caption.monospacedDigit())
            .foregroundColor(.secondary)
        }
    }

    /// -15 · previous · play / pause · next · +15  (plain symbols, no circles)
    private var transport: some View {
        HStack(spacing: 0) {
            symbolButton("gobackward.15", size: 24) { pm.skip(by: -15) }
            Spacer()
            symbolButton("backward.fill", size: 34) { pm.previous() }
            Spacer()
            Button { playerTap(); pm.toggle() } label: {
                Image(systemName: pm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 52))
                    .frame(width: 76, height: 76)
            }
            .buttonStyle(PlayerPressStyle())
            Spacer()
            symbolButton("forward.fill", size: 34) { pm.next() }
            Spacer()
            symbolButton("goforward.15", size: 24) { pm.skip(by: 15) }
        }
        .foregroundColor(.primary)
    }

    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.caption).foregroundColor(.secondary)
            SystemVolumeSlider().frame(height: 34)
            Image(systemName: "speaker.wave.3.fill").font(.caption).foregroundColor(.secondary)
        }
    }

    /// shuffle · repeat · sleep timer · speed · AirPlay · (PiP) · queue
    private func bottomBar(_ item: PlayerItem) -> some View {
        HStack(spacing: 0) {
            Button { playerTap(); pm.shuffle.toggle() } label: {
                barLabel(on: pm.shuffle) { Image(systemName: "shuffle") }
            }
            .buttonStyle(PlayerPressStyle())
            Spacer(minLength: 2)
            Button { playerTap(); pm.cycleRepeat() } label: {
                barLabel(on: pm.repeatMode != .off) { Image(systemName: pm.repeatMode == .one ? "repeat.1" : "repeat") }
            }
            .buttonStyle(PlayerPressStyle())
            .accessibilityLabel(Text((pm.repeatMode == .off ? "repeat_off" : pm.repeatMode == .all ? "repeat_all" : "repeat_one").localized()))
            Spacer(minLength: 2)
            sleepMenu
            Spacer(minLength: 2)
            speedMenu
            Spacer(minLength: 2)
            AirPlayButton().frame(width: 42, height: 42)
            if item.isVideo && AVPictureInPictureController.isPictureInPictureSupported() {
                Spacer(minLength: 2)
                Button { playerTap(); pm.togglePiP() } label: {
                    barLabel(on: pm.pipActive) { Image(systemName: pm.pipActive ? "pip.exit" : "pip.enter") }
                }
                .buttonStyle(PlayerPressStyle())
            }
            Spacer(minLength: 2)
            Button { playerTap(); showQueue = true } label: {
                barLabel(on: false) { Image(systemName: "list.bullet") }
            }
            .buttonStyle(PlayerPressStyle())
        }
        .foregroundColor(.primary)
    }

    private var speedMenu: some View {
        Menu {
            ForEach(speeds, id: \.self) { s in
                Button {
                    pm.setRate(s)
                } label: {
                    if pm.rate == s { Label(speedLabel(s), systemImage: "checkmark") } else { Text(speedLabel(s)) }
                }
            }
        } label: {
            barLabel(on: pm.rate != 1.0) { Text(speedLabel(pm.rate)).font(.system(size: 14, weight: .bold)) }
        }
        .buttonStyle(PlayerPressStyle())
    }

    private var sleepActive: Bool { pm.sleepEndsAt != nil || pm.sleepAtTrackEnd }

    private var sleepMenu: some View {
        Menu {
            Section(header: Text("sleep_timer".localized())) {
                ForEach([15, 30, 45, 60], id: \.self) { m in
                    Button("\(m) " + "minutes_short".localized()) { pm.setSleepTimer(minutes: m) }
                }
                Button("sleep_end_track".localized()) { pm.setSleepAtEndOfTrack() }
                if sleepActive {
                    Button(role: .destructive) { pm.setSleepTimer(minutes: nil) } label: {
                        Label("sleep_off".localized(), systemImage: "moon.zzz")
                    }
                }
            }
        } label: {
            barLabel(on: sleepActive) {
                VStack(spacing: 0) {
                    Image(systemName: sleepActive ? "moon.zzz.fill" : "moon.zzz")
                    if let end = pm.sleepEndsAt {
                        TimelineView(.periodic(from: Date(), by: 1)) { ctx in
                            Text(timeString(max(0, end.timeIntervalSince(ctx.date))))
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                        }
                    }
                }
            }
        }
        .buttonStyle(PlayerPressStyle())
    }

    // MARK: button builders

    /// Small control of the bottom bar. When it is on, it gets a soft tinted square.
    private func barLabel<Content: View>(on: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(on ? appColor : Color.primary.opacity(0.8))
            .frame(width: 42, height: 42)
            .background(RoundedRectangle(cornerRadius: 11).fill(on ? appColor.opacity(0.18) : Color.clear))
    }

    private func symbolButton(_ name: String, size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button { playerTap(); action() } label: {
            Image(systemName: name).font(.system(size: size)).frame(width: 48, height: 48)
        }
        .buttonStyle(PlayerPressStyle())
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
