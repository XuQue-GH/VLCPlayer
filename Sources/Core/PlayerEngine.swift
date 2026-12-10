import Foundation
import UIKit
import AVFoundation
import MobileVLCKit

enum PlayerFitMode: String, CaseIterable {
    case fit
    case fill
}

final class PlayerEngine: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    enum Status: Equatable {
        case idle
        case opening
        case playing
        case paused
        case ended
        case failed
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var isSeekable = true
    @Published private(set) var errorText: String?
    @Published private(set) var videoSize: CGSize = .zero

    @Published var isMuted = false {
        didSet { player.audio?.isMuted = isMuted }
    }
    @Published var volume: Int = 100 {
        didSet { player.audio?.volume = Int32(max(0, min(100, volume))) }
    }
    @Published var speed: Float = 1.0 {
        didSet {
            player.rate = speed
            UserDefaults.standard.set(Double(speed), forKey: Self.speedKey)
        }
    }
    @Published var fitMode: PlayerFitMode = .fit {
        didSet { applyFitMode() }
    }

    var onEnd: (() -> Void)?

    let player = VLCMediaPlayer()
    private let url: URL
    private var timer: Timer?
    private var started = false
    private var stopping = false
    private var timeLockUntil: Date?
    private var lastPosition: Double = 0
    private var wasPlaying = false
    private var lastAudibleVolume = 100
    private var interruptionObserver: NSObjectProtocol?

    private static let speedKey = "vlcplayer.speed"

    init(url: URL, fallbackDuration: Double? = nil) {
        self.url = url
        duration = max(0, fallbackDuration ?? 0)
        super.init()

        let savedSpeed = UserDefaults.standard.double(forKey: Self.speedKey)
        if savedSpeed >= 0.5, savedSpeed <= 2.0 {
            speed = Float(savedSpeed)
        }

        player.delegate = self
        player.scaleFactor = 0
        player.media = VLCMedia(url: url)
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let raw = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            switch type {
            case .began:
                self.pauseForBackground()
            case .ended:
                self.reactivateAudio()
            @unknown default:
                break
            }
        }
    }

    deinit {
        timer?.invalidate()
        stopping = true
        player.stop()
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
    }

    func start() {
        guard !started else {
            player.play()
            return
        }
        started = true
        stopping = false
        errorText = nil
        status = .opening
        isBuffering = true
        activateAudio()
        UIApplication.shared.isIdleTimerDisabled = true
        applyFitMode()
        player.play()
        startTimer()
    }

    func stop() {
        stopping = true
        timer?.invalidate()
        timer = nil
        player.stop()
        player.drawable = nil
        UIApplication.shared.isIdleTimerDisabled = false
        deactivateAudio()
    }

    func retry() {
        stopping = false
        errorText = nil
        status = .opening
        isBuffering = true
        player.media = VLCMedia(url: url)
        player.play()
        startTimer()
    }

    func togglePlay() {
        if status == .failed {
            retry()
            return
        }
        if status == .ended {
            replay()
            return
        }
        if player.isPlaying {
            player.pause()
            status = .paused
            isPlaying = false
        } else {
            player.play()
            status = .playing
            isPlaying = true
        }
    }

    func replay() {
        // VLC 播放结束后直接 play() 不一定会重新开始，必须重建 media。
        stopping = true
        player.stop()
        player.media = VLCMedia(url: url)

        stopping = false
        errorText = nil
        currentTime = 0
        lastPosition = 0
        wasPlaying = false
        isPlaying = true
        isBuffering = true
        status = .opening

        player.rate = speed
        applyFitMode()
        player.play()
        if timer == nil {
            startTimer()
        }
    }

    func skip(_ seconds: Double) {
        guard duration > 0 else {
            if seconds < 0 {
                player.jumpBackward(Int32((-seconds).rounded()))
            } else {
                player.jumpForward(Int32(seconds.rounded()))
            }
            return
        }
        seek(to: currentTime + seconds)
    }

    func seek(to seconds: Double) {
        let target: Double
        if duration > 0 {
            target = min(max(0, seconds), duration)
        } else {
            target = max(0, seconds)
        }

        // 播放结束后 VLC 处于 ended 状态，直接赋 time 会被忽略，
        // 下一次 tick 又把 currentTime 拉回末尾，表现为拖动进度条没反应。
        // 处理方式与重播一致：重建 media，开始播放后再定位，定位成功即继续播放。
        if status == .ended {
            seekFromEnded(to: target)
            return
        }

        player.time = VLCTime(int: Int32(target * 1000))
        currentTime = target
    }

    private func seekFromEnded(to target: Double) {
        stopping = true
        player.stop()
        player.media = VLCMedia(url: url)
        stopping = false

        errorText = nil
        status = .opening
        isBuffering = true
        currentTime = target
        lastPosition = duration > 0 ? min(max(target / duration, 0), 1) : 0
        isPlaying = true

        player.rate = speed
        applyFitMode()
        player.play()
        if timer == nil {
            startTimer()
        }
        timeLockUntil = Date().addingTimeInterval(1.2)

        // VLC 只有在开始播放后才接受定位，定位两次保证生效。
        // 定位成功后保持播放（不暂停），与播完后点播放键的体验一致。
        let applySeek = { [weak self] in
            guard let self else { return }
            self.player.time = VLCTime(int: Int32(target * 1000))
            self.currentTime = target
            self.lastPosition = self.duration > 0 ? min(max(target / self.duration, 0), 1) : 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: applySeek)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            self.player.time = VLCTime(int: Int32(target * 1000))
            self.currentTime = target
            self.lastPosition = self.duration > 0 ? min(max(target / self.duration, 0), 1) : 0
            if !self.stopping, self.player.isPlaying {
                self.status = .playing
                self.isPlaying = true
            }
            self.isBuffering = false
        }
    }

    func setVolume(_ value: Double) {
        let next = Int(max(0, min(100, value)))
        volume = next
        player.audio?.volume = Int32(next)
        if next > 0 {
            lastAudibleVolume = next
            if isMuted { isMuted = false }
        }
    }

    func toggleMute() {
        if isMuted || volume == 0 {
            isMuted = false
            if volume == 0 {
                volume = lastAudibleVolume > 0 ? lastAudibleVolume : 80
            }
        } else {
            lastAudibleVolume = volume
            isMuted = true
        }
    }

    func pauseForBackground() {
        guard player.isPlaying else { return }
        player.pause()
        status = .paused
        isPlaying = false
        isBuffering = false
    }

    func reactivateAudio() {
        activateAudio()
    }

    func cycleSpeed() {
        let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        let index = speeds.firstIndex(where: { abs($0 - speed) < 0.01 }) ?? 2
        speed = speeds[(index + 1) % speeds.count]
    }

    func toggleFit() {
        fitMode = fitMode == .fit ? .fill : .fit
    }

    func attach(_ view: UIView) {
        view.backgroundColor = .black
        view.clipsToBounds = true
        drawableView = view
        player.drawable = view
        applyFitMode()
    }

    func detach(_ view: UIView) {
        if let current = player.drawable as? UIView, current === view {
            player.drawable = nil
        }
        if drawableView === view {
            drawableView = nil
        }
    }

    // MARK: - VLCMediaPlayerDelegate

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch self.player.state {
            case .opening:
                self.status = .opening
                self.isBuffering = true
            case .playing:
                self.status = .playing
                self.isPlaying = true
                self.isBuffering = false
                self.errorText = nil
                self.applyPlaybackPreferences()
            case .paused:
                self.status = .paused
                self.isPlaying = false
                self.isBuffering = false
            case .stopped:
                self.isPlaying = false
                self.isBuffering = false
                guard !self.stopping else { return }
                if self.lastPosition >= 0.97 || self.player.position >= 0.97 {
                    self.finish()
                }
            case .error:
                self.status = .failed
                self.isPlaying = false
                self.isBuffering = false
                self.errorText = "VLC 无法打开这个文件。可能是文件损坏，或少见的编码组合。"
            default:
                break
            }
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // 结束态拖动会重建媒体，重建瞬间 VLC 会先报 0，这里忽略，避免画面跳回开头。
            if let lock = self.timeLockUntil {
                if Date() < lock { return }
                self.timeLockUntil = nil
            }
            let time = Double(self.player.time.intValue) / 1000
            if time.isFinite, time >= 0 {
                self.currentTime = time
            }
        }
    }

    // MARK: - Private

    private func startTimer() {
        timer?.invalidate()
        let next = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.tick()
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func tick() {
        let locked = timeLockUntil.map { Date() < $0 } ?? false
        if !locked {
            timeLockUntil = nil
            let seconds = Double(player.time.intValue) / 1000
            if seconds.isFinite, seconds >= 0 {
                currentTime = seconds
            }
        }

        let length = Double(player.media?.length.intValue ?? 0) / 1000
        if length.isFinite, length > 0 {
            duration = length
        }

        videoSize = player.videoSize
        if fitMode == .fill {
            applyFitMode()
        }
        isPlaying = player.isPlaying
        isSeekable = player.isSeekable
        lastPosition = Double(player.position)

        if player.isPlaying {
            if status == .opening || status == .paused {
                status = .playing
            }
            isBuffering = false
        } else if wasPlaying, status == .playing {
            if lastPosition >= 0.97 || (duration > 0 && currentTime >= duration - 1) {
                finish()
            }
        }
        wasPlaying = player.isPlaying
    }

    private func finish() {
        guard !stopping, status != .ended else { return }
        status = .ended
        isPlaying = false
        isBuffering = false
        onEnd?()
    }

    private var drawableView: UIView?

    private func applyFitMode() {
        guard let view = drawableView, videoSize.width > 0, videoSize.height > 0 else {
            player.scaleFactor = 0
            return
        }
        if fitMode == .fit {
            player.scaleFactor = 0
            return
        }
        let screenScale = view.window?.screen.scale ?? UIScreen.main.scale
        let widthScale = (view.bounds.width * screenScale) / videoSize.width
        let heightScale = (view.bounds.height * screenScale) / videoSize.height
        player.scaleFactor = Float(max(widthScale, heightScale))
    }

    private func applyPlaybackPreferences() {
        player.rate = speed
        player.audio?.volume = Int32(max(0, min(100, volume)))
        player.audio?.isMuted = isMuted
    }

    private func activateAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    private func deactivateAudio() {
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
}
