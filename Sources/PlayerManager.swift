import Foundation
import AVFoundation
import AVKit
import MediaPlayer
import Combine
import UIKit

/// One entry in the play queue (a finished audio or video download).
struct PlayerItem: Identifiable, Equatable {
    let id: String          // download record id
    let url: URL
    let title: String
    let subtitle: String    // artist / channel / platform
    let isVideo: Bool
    let thumb: String?
}

enum RepeatMode { case off, all, one }

/// Playback time. Kept apart from the manager because it changes twice a second.
final class PlayerClock: ObservableObject {
    @Published var current: Double = 0
    @Published var duration: Double = 0
}

/// The app's own player: queue, lock-screen controls, background playback (audio and video),
/// Picture in Picture, speed, sleep timer. Needs the "audio" background mode (already in Info.plist).
final class PlayerManager: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    static let shared = PlayerManager()

    @Published private(set) var queue: [PlayerItem] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    let clock = PlayerClock()
    private(set) var current: Double {
        get { clock.current }
        set { clock.current = newValue }
    }
    private(set) var duration: Double {
        get { clock.duration }
        set { clock.duration = newValue }
    }
    @Published private(set) var artwork: UIImage? = nil
    @Published private(set) var videoAspect: CGFloat = 16.0 / 9.0
    @Published private(set) var sleepEndsAt: Date? = nil
    @Published private(set) var sleepAtTrackEnd = false
    @Published private(set) var pipActive = false
    @Published var rate: Float = 1.0
    @Published var showFull = false
    @Published var repeatMode: RepeatMode = .off
    @Published var shuffle = false

    let player = AVPlayer()
    var pipController: AVPictureInPictureController?
    /// True from the moment the user (or a remote control) starts playback until they pause it. System interruptions do not change it.
    private(set) var userWantsPlaying = false

    var currentItem: PlayerItem? { queue.indices.contains(index) ? queue[index] : nil }
    /// KeepAlive must not touch the audio session while this is true.
    var isSessionBusy: Bool { isPlaying }

    private var timeObserver: Any?
    private var statusObserver: AnyCancellable?
    private var sleepTimer: Timer?
    private var artworkToken = 0

    private override init() {
        super.init()
        player.allowsExternalPlayback = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            self?.tick(t)
        }
        statusObserver = player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] st in self?.statusChanged(st) }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(itemEnded(_:)), name: .AVPlayerItemDidPlayToEndTime, object: nil)
        nc.addObserver(self, selector: #selector(interruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(routeChange(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        setupRemote()
    }

    // MARK: Queue

    /// Starts playing `items[startAt]` and opens the full player.
    func play(items: [PlayerItem], startAt: Int) {
        guard items.indices.contains(startAt) else { return }
        if let c = currentItem, c.id == items[startAt].id {      // already loaded: just show it
            queue = items; index = startAt
            showFull = true
            return
        }
        queue = items
        load(startAt)
        showFull = true
    }

    func jump(to i: Int) { load(i) }

    /// A download was deleted: drop it from the queue (stop if it is the one playing).
    func itemDeleted(_ id: String) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        if i == index { stop(); return }
        queue.remove(at: i)
        if i < index { index -= 1 }
    }

    func stop() {
        userWantsPlaying = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue = []; index = 0; current = 0; duration = 0; artwork = nil
        showFull = false
        setSleepTimer(minutes: nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func load(_ i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        let item = queue[i]
        let pi = AVPlayerItem(url: item.url)
        pi.audioTimePitchAlgorithm = .timeDomain
        player.replaceCurrentItem(with: pi)
        current = 0; duration = 0; artwork = nil
        videoAspect = 16.0 / 9.0
        loadArtwork(for: item)
        play()
        updateNowPlaying()
    }

    // MARK: Transport

    func play() {
        userWantsPlaying = true
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setActive(true)
        if duration > 0, current >= duration - 0.5 { seek(to: 0) }
        player.playImmediately(atRate: rate)
    }

    func pause() {
        userWantsPlaying = false
        player.pause()
    }

    func toggle() { isPlaying ? pause() : play() }

    func seek(to seconds: Double) {
        let t = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in self?.updateNowPlaying() }
        current = max(0, seconds)
    }

    func skip(by seconds: Double) {
        let target = current + seconds
        seek(to: duration > 0 ? min(max(0, target), duration) : max(0, target))
    }

    func next() {
        guard !queue.isEmpty else { return }
        if shuffle, queue.count > 1 {
            var n = index
            while n == index { n = Int.random(in: 0..<queue.count) }
            load(n)
        } else if index + 1 < queue.count {
            load(index + 1)
        } else if repeatMode == .all {
            load(0)
        } else {
            pause(); seek(to: 0)
        }
    }

    func previous() {
        if current > 3 || index == 0 { seek(to: 0); return }
        load(index - 1)
    }

    func setRate(_ r: Float) {
        rate = r
        if isPlaying { player.rate = r }
        updateNowPlaying()
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    /// Pauses when the track that is playing now ends.
    func setSleepAtEndOfTrack() {
        setSleepTimer(minutes: nil)
        sleepAtTrackEnd = true
    }

    func setSleepTimer(minutes: Int?) {
        sleepTimer?.invalidate(); sleepTimer = nil; sleepEndsAt = nil; sleepAtTrackEnd = false
        guard let m = minutes else { return }
        let seconds = Double(m) * 60
        sleepEndsAt = Date().addingTimeInterval(seconds)
        sleepTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.pause()
            self?.sleepEndsAt = nil
            self?.sleepTimer = nil
        }
    }

    // MARK: Observers

    private func tick(_ t: CMTime) {
        let s = t.seconds
        if s.isFinite, s >= 0 { current = s }
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0, abs(d - duration) > 0.2 { duration = d }
        if let sz = player.currentItem?.presentationSize, sz.width > 0, sz.height > 0 {
            let a = sz.width / sz.height
            if abs(a - videoAspect) > 0.01 { videoAspect = a }
        }
    }

    private func statusChanged(_ st: AVPlayer.TimeControlStatus) {
        isPlaying = (st != .paused)
        updateNowPlaying()
    }

    @objc private func itemEnded(_ n: Notification) {
        guard let it = n.object as? AVPlayerItem, it === player.currentItem else { return }
        DispatchQueue.main.async {
            if self.sleepAtTrackEnd {            // sleep timer set to "end of track"
                self.sleepAtTrackEnd = false
                self.pause()
                self.updateNowPlaying()
                return
            }
            if self.repeatMode == .one { self.seek(to: 0); self.play(); return }
            if !self.shuffle, self.index + 1 >= self.queue.count, self.repeatMode == .off {
                self.userWantsPlaying = false      // end of the queue: stay on the last item, paused
                self.updateNowPlaying()
                return
            }
            self.next()
        }
    }

    @objc private func interruption(_ n: Notification) {
        guard let v = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: v) else { return }
        if type == .ended,
           let o = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
           AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume),
           userWantsPlaying {
            DispatchQueue.main.async { self.play() }
        }
    }

    @objc private func routeChange(_ n: Notification) {
        guard let v = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: v) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async { self.pause() }      // headphones unplugged
    }

    // MARK: Lock screen / control centre

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        func main(_ f: @escaping (PlayerManager) -> Void) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
            return { [weak self] _ in
                DispatchQueue.main.async { if let s = self { f(s) } }
                return .success
            }
        }
        c.playCommand.addTarget(handler: main { $0.play() })
        c.pauseCommand.addTarget(handler: main { $0.pause() })
        c.togglePlayPauseCommand.addTarget(handler: main { $0.toggle() })
        c.nextTrackCommand.addTarget(handler: main { $0.next() })
        c.previousTrackCommand.addTarget(handler: main { $0.previous() })
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            if let e = e as? MPChangePlaybackPositionCommandEvent {
                DispatchQueue.main.async { self?.seek(to: e.positionTime) }
            }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let item = currentItem else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.subtitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: current,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let img = artwork { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: Cover picture

    /// Cover from the file itself (the tags we write), else the saved thumbnail, else a frame of the video.
    private func loadArtwork(for item: PlayerItem) {
        artworkToken += 1
        let token = artworkToken
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var img: UIImage? = nil
            let asset = AVURLAsset(url: item.url)
            if let md = asset.commonMetadata.first(where: { $0.commonKey == .commonKeyArtwork }), let d = md.dataValue {
                img = UIImage(data: d)
            }
            if img == nil, let t = item.thumb, t.hasPrefix("http"), let d = MediaTagger.fetch(t) {
                img = UIImage(data: d)
            }
            if img == nil, item.isVideo {
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 800, height: 800)
                if let cg = try? gen.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil) {
                    img = UIImage(cgImage: cg)
                }
            }
            DispatchQueue.main.async {
                guard let self = self, token == self.artworkToken else { return }
                self.artwork = img
                self.updateNowPlaying()
            }
        }
    }

    // MARK: Video in the background / Picture in Picture

    func attach(layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let c = AVPictureInPictureController(playerLayer: layer)
        c?.delegate = self
        if #available(iOS 14.2, *) {
            c?.canStartPictureInPictureAutomaticallyFromInline = false   // only from the button
        }
        pipController = c
    }

    func detachLayer() {
        if pipController?.isPictureInPictureActive != true { pipController = nil }
    }

    func togglePiP() {
        guard let c = pipController else { return }
        if c.isPictureInPictureActive { c.stopPictureInPicture() } else { c.startPictureInPicture() }
    }

    /// The video layer was detached (app went to the background): keep the sound going.
    func resumeAfterDetach() {
        guard userWantsPlaying else { return }
        DispatchQueue.main.async { self.player.playImmediately(atRate: self.rate) }
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        pipActive = true
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        pipActive = false
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        showFull = true
        completionHandler(true)
    }
}
