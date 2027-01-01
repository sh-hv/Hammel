import SwiftUI
import MediaPlayer
import AVFoundation
import Combine
import UIKit

// MARK: - Presenter

/// Shows the full player in its own window above the app, so it covers the tab bar on every device.
final class PlayerPresenter: ObservableObject {
    static let shared = PlayerPresenter()

    /// Distance of the player from its resting (fully open) position.
    @Published var offset: CGFloat = 2000

    private var window: UIWindow?
    private var observer: AnyCancellable?
    private var miniDragging = false

    // Finger speed (points per second, positive = downwards), so the release animation carries on at the same pace.
    private var speed: CGFloat = 0
    private var lastSample: (offset: CGFloat, time: TimeInterval)?

    private func drag(to newOffset: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastSample, now > last.time {
            speed = (newOffset - last.offset) / CGFloat(now - last.time)
        }
        lastSample = (newOffset, now)
        offset = newOffset
    }

    /// A soft spring without bounce that starts with the finger's speed.
    private func settle(to end: CGFloat) {
        let recent = lastSample.map { ProcessInfo.processInfo.systemUptime - $0.time < 0.1 } ?? false   // a finger that stopped has no speed
        let distance = end - offset
        let start = recent && abs(distance) > 1 ? Double(min(12, max(0, speed / distance))) : 0
        speed = 0
        lastSample = nil
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 250, damping: 31, initialVelocity: start)) { offset = end }
    }

    /// Where the mini player's picture is on screen; the big picture shrinks into it.
    var miniArtFrame: CGRect = .zero

    private var height: CGFloat { window?.bounds.height ?? UIScreen.main.bounds.height }

    var target: CGRect {
        miniArtFrame.width > 0 ? miniArtFrame : CGRect(x: 30, y: height - 140, width: 40, height: 40)
    }
    /// Offset at which the player is fully collapsed.
    var collapsed: CGFloat { max(1, target.minY - 8) }
    var progress: CGFloat { min(1, max(0, offset / collapsed)) }

    func install() {
        guard observer == nil else { return }
        observer = PlayerManager.shared.$showFull
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] show in
                if show { self?.open() } else { self?.close() }
            }
    }

    private func prepareWindow() {
        if window == nil {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .normal + 1
            let host = UIHostingController(rootView: FullPlayerView().environmentObject(Localizer.shared))
            host.view.backgroundColor = .clear
            w.rootViewController = host
            w.isHidden = true
            window = w
        }
        switch UserDefaults.standard.string(forKey: "appTheme") {
        case "light": window?.overrideUserInterfaceStyle = .light
        case "dark": window?.overrideUserInterfaceStyle = .dark
        default: window?.overrideUserInterfaceStyle = .unspecified
        }
    }

    private func open() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        prepareWindow()
        if window?.isHidden == true {
            offset = collapsed
            window?.isHidden = false
        }
        DispatchQueue.main.async {
            self.settle(to: 0)
        }
    }

    private func close() {
        guard window != nil else { return }
        window?.rootViewController?.dismiss(animated: false)     // queue sheet, if open
        settle(to: collapsed)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if !PlayerManager.shared.showFull && !self.miniDragging { self.window?.isHidden = true }
        }
    }

    // Swipe up on the mini player
    func miniDragChanged(dy: CGFloat) {
        guard dy < 0 else { return }
        if !miniDragging {
            miniDragging = true
            prepareWindow()
            offset = collapsed
            window?.isHidden = false
        }
        drag(to: max(0, collapsed + dy * 1.3))
    }

    func miniDragEnded(dy: CGFloat, predictedDy: CGFloat) {
        guard miniDragging else { return }
        miniDragging = false
        if dy < -120 || predictedDy < -250 {
            PlayerManager.shared.showFull = true
            open()
        } else {
            close()
        }
    }

    // Swipe down on the full player
    func fullDragChanged(dy: CGFloat) { drag(to: max(0, dy)) }

    func fullDragEnded(dy: CGFloat, predictedDy: CGFloat) {
        if dy > 130 || predictedDy > 300 {
            PlayerManager.shared.showFull = false
        } else {
            settle(to: 0)
        }
    }
}

// MARK: - Screen

struct FullPlayerView: View {
    @ObservedObject private var pm = PlayerManager.shared
    @ObservedObject private var presenter = PlayerPresenter.shared
    @EnvironmentObject var localizer: Localizer
    @State private var showQueue = false

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { presenter.fullDragChanged(dy: $0.translation.height) }
            .onEnded { presenter.fullDragEnded(dy: $0.translation.height, predictedDy: $0.predictedEndTranslation.height) }
    }

    var body: some View {
        GeometryReader { safe in
            let insets = safe.safeAreaInsets
            let size = CGSize(width: safe.size.width + insets.leading + insets.trailing,
                              height: safe.size.height + insets.top + insets.bottom)
            content(size: size, insets: insets)
                .frame(width: size.width, height: size.height)
                .ignoresSafeArea()
        }
        .accentColor(.primary)
        .sheet(isPresented: $showQueue) { QueueView() }
    }

    /// One view tree for every orientation: only the frames change, so the video layer is never recreated.
    private func content(size: CGSize, insets: EdgeInsets) -> some View {
        let wide = size.width > size.height
        let side = max(24, max(insets.leading, insets.trailing) + 8)
        let top = insets.top + 30
        let bottom = max(insets.bottom, 12)
        let usableH = max(0, size.height - top - bottom)
        let usableW = max(0, size.width - side * 2)
        let column = min(usableW, 520)

        let controlsW: CGFloat = wide ? min(440, usableW * 0.5) : column
        let controlsH: CGFloat = wide ? usableH : min(330, usableH * 0.62)
        let artW: CGFloat = wide ? max(0, usableW - controlsW - 24) : column
        let artH: CGFloat = wide ? usableH : max(0, usableH - controlsH - 16)

        let artCenter = wide
            ? CGPoint(x: side + artW / 2, y: top + usableH / 2)
            : CGPoint(x: size.width / 2, y: top + artH / 2)
        let controlsCenter = wide
            ? CGPoint(x: size.width - side - controlsW / 2, y: top + usableH / 2)
            : CGPoint(x: size.width / 2, y: size.height - bottom - controlsH / 2)

        // Picture: its own aspect ratio when open, interpolated towards the mini player while collapsing.
        let p = presenter.progress
        let full = fitted(width: artW, height: artH)
        let mini = presenter.target
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
        let picture = CGSize(width: mix(full.width, mini.width), height: mix(full.height, mini.height))
        let pictureCenter = CGPoint(x: mix(artCenter.x, mini.midX), y: mix(artCenter.y, mini.midY))

        return ZStack {
            // The sheet: background, grabber and controls
            ZStack {
                background(size: size)
                    .gesture(dismissDrag)

                Capsule()
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 40, height: 5)
                    .position(x: size.width / 2, y: insets.top + 14)
                    .allowsHitTesting(false)

                controls(compact: controlsH < 300)
                    .frame(width: controlsW, height: controlsH)
                    .position(controlsCenter)
                    .opacity(Double(max(0, 1 - p * 2)))
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: min(40, presenter.offset), style: .continuous))
            .offset(y: presenter.offset)
            .opacity(Double(1 - p * p))          // fades gradually over the whole way down

            artwork(corner: mix(16, 6))
                .frame(width: picture.width, height: picture.height)
                .scaleEffect(pm.isPlaying || pm.currentItem?.isVideo == true ? 1 : 1 - 0.12 * (1 - p))
                .animation(.spring(response: 0.4, dampingFraction: 0.75), value: pm.isPlaying)
                .contentShape(Rectangle())
                .gesture(dismissDrag)
                .position(pictureCenter)
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func background(size: CGSize) -> some View {
        ZStack {
            Color(.systemBackground)
            if let img = pm.artwork {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 70)
                    .opacity(0.3)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
    }

    /// The largest size with the picture's own proportions that fits the area (nothing is cut).
    private func fitted(width: CGFloat, height: CGFloat) -> CGSize {
        var aspect: CGFloat = 1
        if pm.currentItem?.isVideo == true { aspect = pm.videoAspect }
        else if let s = pm.artwork?.size, s.height > 0 { aspect = s.width / s.height }
        aspect = max(aspect, 0.1)
        let w = min(width, height * aspect)
        return CGSize(width: w, height: w / aspect)
    }

    @ViewBuilder
    private func artwork(corner: CGFloat) -> some View {
        if let item = pm.currentItem {
            if item.isVideo {
                PlayerSurface()
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            } else {
                PlayerArtwork(image: pm.artwork, isVideo: false)
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                    .shadow(color: .black.opacity(0.22), radius: 20, y: 10)
            }
        }
    }

    private func controls(compact: Bool) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(pm.currentItem?.title ?? "").font(compact ? .headline : .title3.bold()).lineLimit(1)
                Text(pm.currentItem?.subtitle ?? "").font(compact ? .subheadline : .body)
                    .foregroundColor(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(dismissDrag)

            Spacer(minLength: 4)
            PlayerScrubber(clock: pm.clock)
            Spacer(minLength: 4)

            HStack(spacing: 0) {
                transport("gobackward.10", size: 24) { pm.skip(by: -10) }
                transport("backward.fill", size: 28) { pm.previous() }
                transport(pm.isPlaying ? "pause.fill" : "play.fill", size: compact ? 38 : 46) { pm.toggle() }
                transport("forward.fill", size: 28) { pm.next() }
                transport("goforward.10", size: 24) { pm.skip(by: 10) }
            }

            Spacer(minLength: 4)
            PlayerVolumeBar()
            Spacer(minLength: 4)

            toolbar
        }
    }

    private func transport(_ icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: size))
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressStyle())
        .foregroundColor(.primary)
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0] as [Float], id: \.self) { r in
                    Button { pm.setRate(r) } label: {
                        if pm.rate == r { Label(String(format: "%g×", r), systemImage: "checkmark") }
                        else { Text(String(format: "%g×", r)) }
                    }
                }
            } label: {
                Text(String(format: "%g×", pm.rate)).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
            }

            Menu {
                ForEach([15, 30, 45, 60], id: \.self) { m in
                    Button("\(m) " + "minutes_short".localized()) { pm.setSleepTimer(minutes: m) }
                }
                Button("sleep_end_track".localized()) { pm.setSleepAtEndOfTrack() }
                if pm.sleepEndsAt != nil || pm.sleepAtTrackEnd {
                    Button("sleep_off".localized()) { pm.setSleepTimer(minutes: nil) }
                }
            } label: {
                icon(pm.sleepEndsAt != nil || pm.sleepAtTrackEnd ? "moon.fill" : "moon")
            }

            AirPlayButton().frame(width: 30, height: 30).frame(maxWidth: .infinity, minHeight: 44)

            if pm.currentItem?.isVideo == true {
                Button { pm.togglePiP() } label: { icon("pip.enter") }
            }

            Button { pm.shuffle.toggle() } label: { icon("shuffle", active: pm.shuffle) }
            Button { pm.cycleRepeat() } label: {
                icon(pm.repeatMode == .one ? "repeat.1" : "repeat", active: pm.repeatMode != .off)
            }
            Button { showQueue = true } label: { icon("list.bullet") }
        }
        .foregroundColor(.primary)
    }

    private func icon(_ name: String, active: Bool = false) -> some View {
        Image(systemName: name)
            .font(.system(size: 19, weight: .medium))
            .foregroundColor(active ? Color(.systemBackground) : .primary)
            .frame(width: 34, height: 34)
            .background(Circle().fill(active ? Color.primary : Color.clear))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }
}

// MARK: - Volume

/// Reads the phone's volume and changes it through the system's (invisible) volume view.
final class SystemVolume: ObservableObject {
    @Published var value = AVAudioSession.sharedInstance().outputVolume
    let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 100, height: 30))
    private var observation: NSKeyValueObservation?

    init() {
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
            DispatchQueue.main.async { self?.value = session.outputVolume }
        }
    }

    func set(_ volume: Float) {
        value = volume
        guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return }
        slider.value = volume
        slider.sendActions(for: .valueChanged)
    }
}

/// Keeps the system volume view on screen (but unseen), which it needs in order to work.
private struct HiddenVolumeView: UIViewRepresentable {
    let view: MPVolumeView
    func makeUIView(context: Context) -> MPVolumeView {
        view.alpha = 0.011
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// Thick Apple-style volume bar without a knob; the two speaker icons sit level with it.
struct PlayerVolumeBar: View {
    @StateObject private var volume = SystemVolume()
    @State private var startValue: Float? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "speaker.fill")
                .frame(width: 22, height: 30, alignment: .trailing)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Color.primary.opacity(0.18)
                    Color.primary.opacity(startValue == nil ? 0.7 : 1)
                        .frame(width: g.size.width * CGFloat(volume.value))
                }
                .frame(height: startValue == nil ? 6 : 12)
                .clipShape(Capsule())
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let start = startValue ?? volume.value
                        startValue = start
                        let change = Float(v.translation.width / max(g.size.width, 1))
                        volume.set(min(1, max(0, start + change)))
                    }
                    .onEnded { _ in startValue = nil })
                .animation(.easeOut(duration: 0.15), value: startValue == nil)
            }
            .frame(height: 30)
            Image(systemName: "speaker.wave.3.fill")
                .frame(width: 22, height: 30, alignment: .leading)
        }
        .font(.system(size: 13))
        .foregroundColor(.secondary)
        .background(HiddenVolumeView(view: volume.view).frame(width: 1, height: 1).clipped())
    }
}

// MARK: - Scrubber

/// Apple-style progress bar: grows while touched and seeks when released.
struct PlayerScrubber: View {
    @ObservedObject var clock: PlayerClock
    private let pm = PlayerManager.shared
    @State private var dragValue: Double? = nil

    private var value: Double { dragValue ?? clock.current }
    private var fraction: CGFloat { clock.duration > 0 ? CGFloat(min(1, max(0, value / clock.duration))) : 0 }

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Color.primary.opacity(0.18)
                    Color.primary.frame(width: g.size.width * fraction)
                }
                .frame(height: dragValue == nil ? 6 : 12)
                .clipShape(Capsule())
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard clock.duration > 0, g.size.width > 0 else { return }
                        dragValue = Double(min(1, max(0, v.location.x / g.size.width))) * clock.duration
                    }
                    .onEnded { _ in
                        if let d = dragValue { pm.seek(to: d) }
                        dragValue = nil
                    })
                .animation(.easeOut(duration: 0.15), value: dragValue == nil)
            }
            .frame(height: 24)

            HStack {
                Text(time(value))
                Spacer()
                Text("-" + time(max(0, clock.duration - value)))
            }
            .font(.caption.monospacedDigit())
            .foregroundColor(.secondary)
        }
    }

    private func time(_ s: Double) -> String {
        guard s.isFinite else { return "0:00" }
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }
}
