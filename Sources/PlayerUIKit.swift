import UIKit
import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer
import Combine
import CoreImage

// The full-screen player, written in UIKit.
//
// Why UIKit: while you drag, only a ready-made layer (position) is moved by the GPU, nothing is laid
// out again, and one number (0 closed ... 1 open) drives both opening and closing, so the movement
// can be stopped half way and reversed, exactly like Apple's player.

// MARK: - Progress / volume bar (same look and behaviour for both)

final class ScrubBar: UIControl {
    var value: CGFloat = 0 { didSet { setNeedsLayout() } }
    var onBegin: (() -> Void)?
    var onChange: ((CGFloat) -> Void)?
    var onEnd: ((CGFloat) -> Void)?
    private(set) var isDragging = false

    private let track = UIView()
    private let fill = UIView()
    private var thickness: CGFloat = 6 { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        track.isUserInteractionEnabled = false
        fill.isUserInteractionEnabled = false
        track.backgroundColor = UIColor.label.withAlphaComponent(0.18)
        fill.backgroundColor = UIColor.label.withAlphaComponent(0.7)
        addSubview(track)
        addSubview(fill)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 28) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let y = (bounds.height - thickness) / 2
        track.frame = CGRect(x: 0, y: y, width: bounds.width, height: thickness)
        track.layer.cornerRadius = thickness / 2
        let w = bounds.width * min(max(value, 0), 1)
        fill.frame = CGRect(x: 0, y: y, width: w, height: thickness)
        fill.layer.cornerRadius = thickness / 2
    }

    private func valueFor(_ touch: UITouch) -> CGFloat {
        min(max(touch.location(in: self).x / max(bounds.width, 1), 0), 1)
    }

    private func animateThickness(_ t: CGFloat, alpha: CGFloat) {
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.thickness = t
            self.fill.backgroundColor = UIColor.label.withAlphaComponent(alpha)
            self.layoutIfNeeded()
        }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        isDragging = true
        animateThickness(12, alpha: 0.95)
        let v = valueFor(touch)
        value = v
        onBegin?()
        onChange?(v)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let v = valueFor(touch)
        value = v
        onChange?(v)
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        let v = touch.map { valueFor($0) } ?? value
        value = v
        isDragging = false
        animateThickness(6, alpha: 0.7)
        onEnd?(v)
    }

    override func cancelTracking(with event: UIEvent?) {
        isDragging = false
        animateThickness(6, alpha: 0.7)
        onEnd?(value)
    }
}

// MARK: - System volume (so the volume bar can look like the progress bar)

final class VolumeBridge: NSObject {
    private let volumeView = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private var observation: NSKeyValueObservation?
    var onSystemChange: ((Float) -> Void)?

    var current: Float { AVAudioSession.sharedInstance().outputVolume }

    /// The hidden system slider must be in the view tree, otherwise the system volume overlay would pop up.
    func install(in host: UIView) {
        volumeView.alpha = 0.011
        volumeView.isUserInteractionEnabled = false
        host.addSubview(volumeView)
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let v = change.newValue else { return }
            DispatchQueue.main.async { self?.onSystemChange?(v) }
        }
    }

    func set(_ value: Float) {
        let v = min(max(value, 0), 1)
        let slider = volumeView.subviews.compactMap { $0 as? UISlider }.first
        DispatchQueue.main.async { slider?.value = v }
    }
}

// MARK: - Soft blurred picture behind the player (computed once, not live)

enum PlayerBackdrop {
    private static let context = CIContext(options: nil)

    static func blurred(from image: UIImage, completion: @escaping (UIImage?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let side: CGFloat = 48
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
            let small = renderer.image { _ in
                let iw = max(image.size.width, 1), ih = max(image.size.height, 1)
                let scale = max(side / iw, side / ih)
                let w = iw * scale, h = ih * scale
                image.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
            }
            var result: UIImage? = nil
            if let ci = CIImage(image: small) {
                let blurred = ci.clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 5])
                    .cropped(to: ci.extent)
                if let cg = context.createCGImage(blurred, from: ci.extent) { result = UIImage(cgImage: cg) }
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

// MARK: - The player screen

final class PlayerViewController: UIViewController, UIGestureRecognizerDelegate {
    private let pm = PlayerManager.shared
    private var bag = Set<AnyCancellable>()
    private var accent: UIColor { PlayerPresenter.accentColor }
    private let compact = UIScreen.main.bounds.height < 700

    // background
    private let backdrop = UIImageView()
    private let backdropTint = UIView()
    private let gradient = CAGradientLayer()

    // layout
    private let content = UIView()
    private let areaGuide = UILayoutGuide()
    private let grabber = UIButton(type: .custom)
    private let grabberPill = UIView()

    // cover / video
    private let artShadow = UIView()
    private let artClip = UIView()
    private let artImage = UIImageView()
    private let artIcon = UIImageView()
    private var videoView: PlayerLayerUIView?

    // info
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let moreButton = UIButton(type: .system)

    // bars
    private let seekBar = ScrubBar()
    private let elapsedLabel = UILabel()
    private let remainingLabel = UILabel()
    private let volumeBar = ScrubBar()
    private let volumeBridge = VolumeBridge()

    // transport
    private var back15Button = UIButton(type: .system)
    private var prevButton = UIButton(type: .system)
    private var playButton = UIButton(type: .system)
    private var nextButton = UIButton(type: .system)
    private var fwd15Button = UIButton(type: .system)

    // bottom row
    private var shuffleButton = UIButton(type: .system)
    private var repeatButton = UIButton(type: .system)
    private var sleepButton = UIButton(type: .system)
    private var speedButton = UIButton(type: .system)
    private var pipButton = UIButton(type: .system)
    private var queueButton = UIButton(type: .system)
    private let airplay = AVRoutePickerView()
    private let sleepTimeLabel = UILabel()
    private var sleepTicker: Timer?

    private var grabberTop: NSLayoutConstraint!
    private var controlsBottom: NSLayoutConstraint!

    private var item: PlayerItem?
    private var isActive = false
    private var lastPlaying: Bool? = nil
    // @Published publishers fire before the property itself changes, so we keep the values we are handed
    private var curTime: Double = 0
    private var durTime: Double = 0
    private var playingNow = false
    private var sleepEnd: Date?

    // MARK: life cycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.layer.cornerCurve = .continuous
        view.layer.masksToBounds = true

        buildBackground()
        buildArtwork()
        buildContent()
        buildControls()
        volumeBridge.install(in: view)
        volumeBridge.onSystemChange = { [weak self] v in
            guard let self = self, !self.volumeBar.isDragging else { return }
            self.volumeBar.value = CGFloat(v)
        }
        volumeBar.value = CGFloat(volumeBridge.current)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)

        bind()
        refreshAll()
    }

    /// The notch / home-indicator margins come from the window (which never moves), not from this view,
    /// because this view is moved up and down while you drag and its own safe area would change on the way.
    private func updateInsets() {
        let ins = view.window?.safeAreaInsets ?? UIEdgeInsets(top: 44, left: 0, bottom: 0, right: 0)
        let top = max(ins.top, 20)
        let bottom = -(ins.bottom + 8)
        if grabberTop.constant != top { grabberTop.constant = top }
        if controlsBottom.constant != bottom { controlsBottom.constant = bottom }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateInsets()
        gradient.frame = view.bounds
        layoutArtwork()
        PlayerPresenter.shared.reapplyIfIdle()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateGradientColors()
    }

    // MARK: build

    private func buildBackground() {
        backdrop.contentMode = .scaleAspectFill
        backdrop.clipsToBounds = true
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdropTint.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.3)
        backdropTint.translatesAutoresizingMaskIntoConstraints = false
        view.layer.insertSublayer(gradient, at: 0)
        view.addSubview(backdrop)
        view.addSubview(backdropTint)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdropTint.topAnchor.constraint(equalTo: view.topAnchor),
            backdropTint.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdropTint.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropTint.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        updateGradientColors()
    }

    private func updateGradientColors() {
        gradient.colors = [accent.withAlphaComponent(0.35).resolvedColor(with: traitCollection).cgColor,
                           UIColor.systemBackground.resolvedColor(with: traitCollection).cgColor]
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
    }

    private func buildArtwork() {
        artShadow.layer.shadowColor = UIColor.black.cgColor
        artShadow.layer.shadowOffset = CGSize(width: 0, height: 12)
        artShadow.layer.shadowOpacity = 0.15
        artShadow.layer.shadowRadius = 8
        artClip.layer.cornerCurve = .continuous
        artClip.layer.masksToBounds = true
        artClip.backgroundColor = accent
        artImage.contentMode = .scaleAspectFill
        artImage.clipsToBounds = true
        artIcon.contentMode = .center
        artIcon.tintColor = UIColor.white.withAlphaComponent(0.9)
        artIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 56, weight: .regular)
        artShadow.addSubview(artClip)
        artClip.addSubview(artImage)
        artClip.addSubview(artIcon)
        view.addSubview(artShadow)
    }

    private func buildContent() {
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        content.addLayoutGuide(areaGuide)

        let leading = content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24)
        let trailing = content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        leading.priority = UILayoutPriority(750)
        trailing.priority = UILayoutPriority(750)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            leading, trailing
        ])

        // grabber (tap = close)
        grabber.translatesAutoresizingMaskIntoConstraints = false
        grabberPill.isUserInteractionEnabled = false
        grabberPill.backgroundColor = UIColor.label.withAlphaComponent(0.3)
        grabberPill.layer.cornerRadius = 2.5
        grabberPill.translatesAutoresizingMaskIntoConstraints = false
        grabber.addSubview(grabberPill)
        grabber.addAction(UIAction { _ in PlayerPresenter.shared.close() }, for: .touchUpInside)
        content.addSubview(grabber)
        grabberTop = grabber.topAnchor.constraint(equalTo: view.topAnchor, constant: 44)
        NSLayoutConstraint.activate([
            grabberTop,
            grabber.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            grabber.widthAnchor.constraint(equalToConstant: 96),
            grabber.heightAnchor.constraint(equalToConstant: 30),
            grabberPill.centerXAnchor.constraint(equalTo: grabber.centerXAnchor),
            grabberPill.centerYAnchor.constraint(equalTo: grabber.centerYAnchor),
            grabberPill.widthAnchor.constraint(equalToConstant: 40),
            grabberPill.heightAnchor.constraint(equalToConstant: 5)
        ])
    }

    // MARK: controls

    private func press(_ b: UIButton) {
        b.addTarget(self, action: #selector(pressDown(_:)), for: [.touchDown, .touchDragEnter])
        b.addTarget(self, action: #selector(pressUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    @objc private func pressDown(_ b: UIButton) {
        UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            b.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
            b.alpha = 0.7
        }
    }

    @objc private func pressUp(_ b: UIButton) {
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            b.transform = .identity
            b.alpha = 1
        }
    }

    private func configure(_ b: UIButton, symbol: String, size: CGFloat, weight: UIImage.SymbolWeight = .regular,
                           width: CGFloat, height: CGFloat, action: (() -> Void)? = nil) {
        let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        b.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        b.tintColor = .label
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: width).isActive = true
        b.heightAnchor.constraint(equalToConstant: height).isActive = true
        press(b)
        if let action = action {
            b.addAction(UIAction { _ in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                action()
            }, for: .touchUpInside)
        }
    }

    private func buildControls() {
        // info row
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.85
        subtitleLabel.font = .systemFont(ofSize: 20, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        let labels = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        labels.axis = .vertical
        labels.spacing = 2
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)

        moreButton.tintColor = .label
        moreButton.backgroundColor = UIColor.label.withAlphaComponent(0.12)
        moreButton.layer.cornerRadius = 17
        moreButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold)), for: .normal)
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.widthAnchor.constraint(equalToConstant: 34).isActive = true
        moreButton.heightAnchor.constraint(equalToConstant: 34).isActive = true
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.menu = UIMenu(children: [
            UIAction(title: "stop_player".localized(), image: UIImage(systemName: "stop.circle"), attributes: .destructive) { [weak self] _ in
                self?.pm.stop()
            }
        ])
        let infoRow = UIStackView(arrangedSubviews: [labels, moreButton])
        infoRow.axis = .horizontal
        infoRow.spacing = 12
        infoRow.alignment = .center

        // seek bar + times
        seekBar.onChange = { [weak self] v in
            guard let self = self else { return }
            self.updateTimes(current: Double(v) * self.durTime)
        }
        seekBar.onEnd = { [weak self] v in
            guard let self = self else { return }
            self.pm.seek(to: Double(v) * self.durTime)
        }
        for l in [elapsedLabel, remainingLabel] {
            l.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            l.textColor = .secondaryLabel
        }
        remainingLabel.textAlignment = .right
        let times = UIStackView(arrangedSubviews: [elapsedLabel, remainingLabel])
        times.distribution = .fillEqually
        let seekGroup = UIStackView(arrangedSubviews: [seekBar, times])
        seekGroup.axis = .vertical
        seekGroup.spacing = 0

        // transport
        configure(back15Button, symbol: "gobackward.15", size: 24, width: 48, height: 48) { [weak self] in self?.pm.skip(by: -15) }
        configure(prevButton, symbol: "backward.fill", size: 34, width: 56, height: 56) { [weak self] in self?.pm.previous() }
        configure(playButton, symbol: "play.fill", size: 52, width: 76, height: 76) { [weak self] in self?.pm.toggle() }
        configure(nextButton, symbol: "forward.fill", size: 34, width: 56, height: 56) { [weak self] in self?.pm.next() }
        configure(fwd15Button, symbol: "goforward.15", size: 24, width: 48, height: 48) { [weak self] in self?.pm.skip(by: 15) }
        let transport = UIStackView(arrangedSubviews: [back15Button, prevButton, playButton, nextButton, fwd15Button])
        transport.distribution = .equalSpacing
        transport.alignment = .center

        // volume: same bar, equal icons left and right
        volumeBar.onChange = { [weak self] v in self?.volumeBridge.set(Float(v)) }
        let low = UIImageView(image: UIImage(systemName: "speaker.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .regular)))
        let high = UIImageView(image: UIImage(systemName: "speaker.wave.3.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .regular)))
        for icon in [low, high] {
            icon.tintColor = .secondaryLabel
            icon.contentMode = .center
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        }
        let volumeRow = UIStackView(arrangedSubviews: [low, volumeBar, high])
        volumeRow.axis = .horizontal
        volumeRow.spacing = 10
        volumeRow.alignment = .center

        // bottom row
        configure(shuffleButton, symbol: "shuffle", size: 17, weight: .semibold, width: 42, height: 42) { [weak self] in
            guard let self = self else { return }
            self.pm.shuffle.toggle()
        }
        configure(repeatButton, symbol: "repeat", size: 17, weight: .semibold, width: 42, height: 42) { [weak self] in self?.pm.cycleRepeat() }
        configure(sleepButton, symbol: "moon.zzz", size: 17, weight: .semibold, width: 42, height: 42)
        sleepButton.showsMenuAsPrimaryAction = true
        sleepTimeLabel.font = .monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        sleepTimeLabel.textAlignment = .center
        sleepTimeLabel.isUserInteractionEnabled = false
        sleepTimeLabel.translatesAutoresizingMaskIntoConstraints = false
        sleepButton.addSubview(sleepTimeLabel)
        NSLayoutConstraint.activate([
            sleepTimeLabel.centerXAnchor.constraint(equalTo: sleepButton.centerXAnchor),
            sleepTimeLabel.bottomAnchor.constraint(equalTo: sleepButton.bottomAnchor, constant: -3)
        ])
        configure(speedButton, symbol: "gauge", size: 17, weight: .semibold, width: 42, height: 42)
        speedButton.setImage(nil, for: .normal)
        speedButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .bold)
        speedButton.showsMenuAsPrimaryAction = true
        airplay.tintColor = .label
        airplay.prioritizesVideoDevices = false
        airplay.translatesAutoresizingMaskIntoConstraints = false
        airplay.widthAnchor.constraint(equalToConstant: 42).isActive = true
        airplay.heightAnchor.constraint(equalToConstant: 42).isActive = true
        configure(pipButton, symbol: "pip.enter", size: 17, weight: .semibold, width: 42, height: 42) { [weak self] in self?.pm.togglePiP() }
        configure(queueButton, symbol: "list.bullet", size: 17, weight: .semibold, width: 42, height: 42) { [weak self] in self?.showQueue() }
        for b in [shuffleButton, repeatButton, sleepButton, speedButton, pipButton, queueButton] {
            b.layer.cornerRadius = 11
            b.layer.cornerCurve = .continuous
        }
        let bottom = UIStackView(arrangedSubviews: [shuffleButton, repeatButton, sleepButton, speedButton, airplay, pipButton, queueButton])
        bottom.distribution = .equalSpacing
        bottom.alignment = .center

        // everything at the bottom of the screen
        let controls = UIStackView(arrangedSubviews: [infoRow, seekGroup, transport, volumeRow, bottom])
        controls.axis = .vertical
        controls.spacing = compact ? 10 : 16
        controls.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(controls)
        controlsBottom = controls.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            controlsBottom,
            areaGuide.topAnchor.constraint(equalTo: grabber.bottomAnchor),
            areaGuide.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -12),
            areaGuide.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            areaGuide.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
    }

    // MARK: observing the player

    private func bind() {
        pm.$current.sink { [weak self] cur in self?.applyProgress(current: cur, duration: nil) }.store(in: &bag)
        pm.$duration.sink { [weak self] dur in self?.applyProgress(current: nil, duration: dur) }.store(in: &bag)
        pm.$isPlaying.sink { [weak self] playing in self?.applyPlaying(playing, animated: true) }.store(in: &bag)
        pm.$artwork.sink { [weak self] img in self?.applyArtwork(img) }.store(in: &bag)
        pm.$videoAspect.sink { [weak self] _ in self?.view.setNeedsLayout() }.store(in: &bag)
        pm.$queue.combineLatest(pm.$index).sink { [weak self] queue, idx in
            self?.applyItem(queue.indices.contains(idx) ? queue[idx] : nil)
        }.store(in: &bag)
        pm.$repeatMode.sink { [weak self] mode in self?.applyRepeat(mode) }.store(in: &bag)
        pm.$shuffle.sink { [weak self] on in self?.style(self?.shuffleButton, on: on) }.store(in: &bag)
        pm.$rate.sink { [weak self] r in self?.applyRate(r) }.store(in: &bag)
        pm.$sleepEndsAt.combineLatest(pm.$sleepAtTrackEnd).sink { [weak self] end, atEnd in
            self?.applySleep(endsAt: end, atTrackEnd: atEnd)
        }.store(in: &bag)
        pm.$pipActive.sink { [weak self] on in self?.applyPiP(on) }.store(in: &bag)
    }

    private func refreshAll() {
        curTime = pm.current
        durTime = pm.duration
        applyItem(pm.currentItem)
        applyArtwork(pm.artwork)
        applyProgress(current: pm.current, duration: pm.duration)
        applyPlaying(pm.isPlaying, animated: false)
        applyRepeat(pm.repeatMode)
        style(shuffleButton, on: pm.shuffle)
        applyRate(pm.rate)
        applySleep(endsAt: pm.sleepEndsAt, atTrackEnd: pm.sleepAtTrackEnd)
        applyPiP(pm.pipActive)
    }

    private func style(_ b: UIButton?, on: Bool) {
        guard let b = b else { return }
        b.tintColor = on ? accent : UIColor.label.withAlphaComponent(0.8)
        b.setTitleColor(b.tintColor, for: .normal)
        b.backgroundColor = on ? accent.withAlphaComponent(0.18) : .clear
    }

    private func applyProgress(current: Double?, duration: Double?) {
        if let c = current { curTime = c }
        if let d = duration { durTime = d }
        if !seekBar.isDragging {
            seekBar.value = durTime > 0 ? CGFloat(min(1, max(0, curTime / durTime))) : 0
            updateTimes(current: curTime)
        }
    }

    private func updateTimes(current: Double) {
        elapsedLabel.text = timeString(current)
        remainingLabel.text = "-" + timeString(max(0, durTime - current))
    }

    private func timeString(_ s: Double) -> String {
        guard s.isFinite, s >= 0 else { return "0:00" }
        let t = Int(s)
        let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    private func applyPlaying(_ playing: Bool, animated: Bool) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 52, weight: .regular)
        let img = UIImage(systemName: playing ? "pause.fill" : "play.fill", withConfiguration: cfg)
        if animated {
            UIView.transition(with: playButton, duration: 0.15, options: .transitionCrossDissolve) {
                self.playButton.setImage(img, for: .normal)
            }
        } else {
            playButton.setImage(img, for: .normal)
        }
        playingNow = playing
        guard lastPlaying != playing else { return }
        lastPlaying = playing
        updateArtworkScale(animated: animated)
    }

    private func updateArtworkScale(animated: Bool) {
        let playing = playingNow
        let isVideo = item?.isVideo ?? false
        let scale: CGFloat = playing ? 1 : (isVideo ? 0.94 : 0.88)
        let changes = {
            self.artShadow.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.artShadow.layer.shadowOpacity = playing ? 0.38 : 0.15
            self.artShadow.layer.shadowRadius = playing ? 24 : 8
        }
        if animated {
            UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.75, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
        } else {
            changes()
        }
    }

    private func applyArtwork(_ img: UIImage?) {
        artImage.image = img
        artImage.isHidden = img == nil
        artIcon.isHidden = img != nil
        if let img = img {
            PlayerBackdrop.blurred(from: img) { [weak self] blurred in self?.setBackdrop(blurred) }
        } else {
            setBackdrop(nil)
        }
        view.setNeedsLayout()
    }

    private func setBackdrop(_ img: UIImage?) {
        UIView.transition(with: backdrop, duration: 0.3, options: .transitionCrossDissolve) {
            self.backdrop.image = img
        }
        gradient.isHidden = img != nil
    }

    private func applyItem(_ newItem: PlayerItem?) {
        item = newItem
        titleLabel.text = newItem?.title ?? ""
        subtitleLabel.text = newItem?.subtitle ?? ""
        artIcon.image = UIImage(systemName: (newItem?.isVideo ?? false) ? "film" : "music.note")
        artClip.backgroundColor = accent
        pipButton.isHidden = !((newItem?.isVideo ?? false) && AVPictureInPictureController.isPictureInPictureSupported())
        if isActive { syncVideoView() }
        updateArtworkScale(animated: false)
        view.setNeedsLayout()
    }

    private func applyRepeat(_ mode: RepeatMode) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        repeatButton.setImage(UIImage(systemName: mode == .one ? "repeat.1" : "repeat", withConfiguration: cfg), for: .normal)
        style(repeatButton, on: mode != .off)
        repeatButton.accessibilityLabel = (mode == .off ? "repeat_off" : mode == .all ? "repeat_all" : "repeat_one").localized()
    }

    private func applyRate(_ r: Float) {
        speedButton.setTitle(String(format: "%g×", Double(r)), for: .normal)
        style(speedButton, on: r != 1.0)
        let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        speedButton.menu = UIMenu(children: speeds.map { s in
            UIAction(title: String(format: "%g×", Double(s)), state: r == s ? .on : .off) { [weak self] _ in self?.pm.setRate(s) }
        })
    }

    private func applySleep(endsAt: Date?, atTrackEnd: Bool) {
        let active = endsAt != nil || atTrackEnd
        let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        sleepButton.setImage(UIImage(systemName: active ? "moon.zzz.fill" : "moon.zzz", withConfiguration: cfg), for: .normal)
        style(sleepButton, on: active)
        sleepTimeLabel.textColor = accent

        var items: [UIMenuElement] = [15, 30, 45, 60].map { m in
            UIAction(title: "\(m) " + "minutes_short".localized()) { [weak self] _ in self?.pm.setSleepTimer(minutes: m) }
        }
        items.append(UIAction(title: "sleep_end_track".localized(), state: atTrackEnd ? .on : .off) { [weak self] _ in
            self?.pm.setSleepAtEndOfTrack()
        })
        if active {
            items.append(UIAction(title: "sleep_off".localized(), image: UIImage(systemName: "moon.zzz"), attributes: .destructive) { [weak self] _ in
                self?.pm.setSleepTimer(minutes: nil)
            })
        }
        sleepButton.menu = UIMenu(title: "sleep_timer".localized(), children: items)

        sleepEnd = endsAt
        sleepTicker?.invalidate()
        sleepTicker = nil
        if endsAt != nil {
            tickSleep()
            sleepTicker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tickSleep() }
        } else {
            sleepTimeLabel.text = nil
        }
    }

    private func tickSleep() {
        guard let end = sleepEnd else { sleepTimeLabel.text = nil; return }
        sleepTimeLabel.text = timeString(max(0, end.timeIntervalSinceNow))
    }

    private func applyPiP(_ on: Bool) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        pipButton.setImage(UIImage(systemName: on ? "pip.exit" : "pip.enter", withConfiguration: cfg), for: .normal)
        style(pipButton, on: on)
    }

    private func showQueue() {
        let root = QueueView()
            .environment(\.appColor, Color(accent))
            .environmentObject(Localizer.shared)
        let host = UIHostingController(rootView: root)
        present(host, animated: true)
    }

    // MARK: cover / video placement

    private func currentAspect() -> CGFloat {
        if item?.isVideo == true {
            let a = pm.videoAspect
            return a.isFinite && a > 0 ? min(max(a, 0.4), 2.4) : 16.0 / 9.0
        }
        if let img = pm.artwork, img.size.height > 0 {
            return min(max(img.size.width / img.size.height, 0.6), 1.8)
        }
        return 1
    }

    private func layoutArtwork() {
        let area = content.convert(areaGuide.layoutFrame, to: view).insetBy(dx: 6, dy: 6)
        guard area.width > 10, area.height > 10 else { return }
        let ar = currentAspect()
        var w = area.width
        var h = w / ar
        if h > area.height { h = area.height; w = h * ar }
        artShadow.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        artShadow.center = CGPoint(x: area.midX, y: area.midY)
        artClip.frame = artShadow.bounds
        let radius = min(max(min(w, h) * 0.03, 8), 12)     // small, soft corners like Apple's
        artClip.layer.cornerRadius = radius
        artShadow.layer.shadowPath = UIBezierPath(roundedRect: artShadow.bounds, cornerRadius: radius).cgPath
        artImage.frame = artClip.bounds
        videoView?.frame = artClip.bounds
        artIcon.frame = artClip.bounds
    }

    // MARK: video surface (only while the player is on screen)

    private func syncVideoView() {
        if item?.isVideo == true {
            if videoView == nil {
                let v = PlayerLayerUIView()
                v.player = pm.player
                v.frame = artClip.bounds
                artClip.addSubview(v)
                videoView = v
                pm.attach(layer: v.playerLayer)
            }
        } else if let v = videoView {
            v.removeFromSuperview()
            videoView = nil
            pm.detachLayer()
        }
    }

    /// Called by the presenter when the player starts to appear / has fully gone.
    func setActive(_ on: Bool) {
        guard isActive != on else { return }
        isActive = on
        if on {
            syncVideoView()
            volumeBar.value = CGFloat(volumeBridge.current)
            view.setNeedsLayout()
        } else if let v = videoView {
            v.removeFromSuperview()
            videoView = nil
            pm.detachLayer()
        }
    }

    // MARK: pull down

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: view.window ?? view)
        guard abs(v.y) > abs(v.x) else { return false }
        return v.y > 0 || PlayerPresenter.shared.currentProgress < 0.999
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is ScrubBar)
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        // measured in the window, which never moves (the player itself does)
        let space: UIView = view.window ?? view
        switch g.state {
        case .began:
            PlayerPresenter.shared.beginInteractive()
        case .changed:
            PlayerPresenter.shared.updateInteractive(translationY: g.translation(in: space).y)
        case .ended:
            PlayerPresenter.shared.endInteractive(velocityY: g.velocity(in: space).y)
        case .cancelled, .failed:
            PlayerPresenter.shared.endInteractive(velocityY: 0)
        default:
            break
        }
    }

    func refreshAccent() {
        updateGradientColors()
        artClip.backgroundColor = accent
        refreshAll()
    }
}

// MARK: - Presenter: puts the player over the whole app and drives it with one number (0...1)

final class PlayerPresenter: NSObject {
    static let shared = PlayerPresenter()

    static var accentColor: UIColor {
        let raw = UserDefaults.standard.string(forKey: "appColor") ?? AppColor.original.rawValue
        return UIColor(AppColor(rawValue: raw)?.color ?? .orange)
    }

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }

    private var vc: PlayerViewController?
    private var animator: UIViewPropertyAnimator?
    private var bag = Set<AnyCancellable>()
    private var installed = false
    private var isOpen = false          // where the player is heading (or resting)
    private var dragging = false
    private var dragStart: CGFloat = 0

    // MARK: setup

    func install() {
        guard !installed else { return }
        guard let window = PlayerPresenter.keyWindow, let root = window.rootViewController else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.install() }
            return
        }
        installed = true
        let v = PlayerViewController()
        root.addChild(v)
        v.view.frame = window.bounds
        v.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(v.view)
        v.didMove(toParent: root)
        v.view.isHidden = true
        vc = v
        setProgress(0)
        applyTheme()

        PlayerManager.shared.$showFull
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] show in self?.syncWithModel(show) }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyTheme() }
            .store(in: &bag)
    }

    private func applyTheme() {
        guard let v = vc else { return }
        switch UserDefaults.standard.string(forKey: "appTheme") ?? "system" {
        case "light": v.overrideUserInterfaceStyle = .light
        case "dark": v.overrideUserInterfaceStyle = .dark
        default: v.overrideUserInterfaceStyle = .unspecified
        }
        v.refreshAccent()
    }

    private func syncWithModel(_ show: Bool) {
        guard !dragging, show != isOpen else { return }
        animate(to: show, velocity: 0)
    }

    // MARK: the one number

    /// 0 = closed (below the screen), 1 = open (full screen)
    var currentProgress: CGFloat {
        guard let v = vc?.view, v.bounds.height > 0 else { return 0 }
        return 1 - v.transform.ty / v.bounds.height
    }

    private func setProgress(_ p: CGFloat) {
        guard let v = vc?.view else { return }
        let c = min(max(p, 0), 1)
        v.transform = CGAffineTransform(translationX: 0, y: v.bounds.height * (1 - c))
        v.layer.cornerRadius = 38 * min(1, (1 - c) * 8)      // round corners while it is not fully open
    }

    /// After a rotation or a size change: keep the player where it was.
    func reapplyIfIdle() {
        guard animator?.isRunning != true, !dragging else { return }
        setProgress(isOpen ? 1 : 0)
    }

    // MARK: finger

    /// Stops a running animation where it is, so the view really is at that position (not at its destination).
    private func settleAnimator() {
        if let a = animator, a.state == .active {
            a.stopAnimation(false)
            a.finishAnimation(at: .current)
        }
        animator = nil
    }

    func beginInteractive() {
        guard let v = vc?.view else { return }
        settleAnimator()
        v.isHidden = false
        vc?.setActive(true)
        dragStart = currentProgress
        dragging = true
    }

    func updateInteractive(translationY ty: CGFloat) {
        guard dragging, let v = vc?.view else { return }
        setProgress(dragStart - ty / max(v.bounds.height, 1))
    }

    func endInteractive(velocityY: CGFloat) {
        guard dragging else { return }
        dragging = false
        let p = currentProgress
        let open: Bool
        if velocityY > 700 { open = false }
        else if velocityY < -700 { open = true }
        else { open = p > 0.5 }
        animate(to: open, velocity: velocityY)
    }

    // pulling the mini player up (from SwiftUI)
    func miniDragChanged(dy: CGFloat) {
        if !dragging {
            guard dy < 0, !isOpen else { return }
            beginInteractive()
        }
        updateInteractive(translationY: dy)
    }

    func miniDragEnded(dy: CGFloat, predictedDy: CGFloat) {
        guard dragging else { return }
        let velocity = max(-4000, min(4000, (predictedDy - dy) * 2))
        endInteractive(velocityY: velocity)
    }

    func close() { animate(to: false, velocity: 0) }

    // MARK: animation (spring that starts with the speed of your finger)

    private func animate(to open: Bool, velocity: CGFloat) {
        guard let v = vc?.view else { return }
        isOpen = open
        if PlayerManager.shared.showFull != open { PlayerManager.shared.showFull = open }
        settleAnimator()
        v.isHidden = false
        vc?.setActive(true)

        let height = max(v.bounds.height, 1)
        let target: CGFloat = open ? 1 : 0
        let distance = abs(target - currentProgress) * height
        let along = open ? -velocity : velocity
        let dy = distance > 1 ? max(-6, min(6, along / distance)) : 0
        let timing = UISpringTimingParameters(dampingRatio: 0.88, initialVelocity: CGVector(dx: 0, dy: dy))
        let a = UIViewPropertyAnimator(duration: 0.55, timingParameters: timing)
        a.addAnimations { [weak self] in self?.setProgress(target) }
        a.addCompletion { [weak self] position in
            guard let self = self, position == .end else { return }
            if !open {
                self.vc?.view.isHidden = true
                self.vc?.setActive(false)
            }
        }
        animator = a
        a.startAnimation()
    }
}
