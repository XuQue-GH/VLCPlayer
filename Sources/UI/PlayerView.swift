import SwiftUI
import UIKit
import MobileVLCKit

enum PlayerLoopMode: String, CaseIterable {
    case off
    case all
    case one

    var icon: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    var isActive: Bool { self != .off }
}

private enum DragAxis {
    case horizontal
    case vertical
}

private enum VerticalSide {
    case left
    case right
}

private struct PlayerHUD: Equatable {
    let icon: String
    let text: String
}

struct PlayerScreen: View {
    let items: [VideoItem]
    @State private var index: Int
    let chromeState: ChromeState
    let onClose: () -> Void

    init(items: [VideoItem], startIndex: Int, chromeState: ChromeState, onClose: @escaping () -> Void) {
        self.items = items
        self.chromeState = chromeState
        self.onClose = onClose
        _index = State(initialValue: min(max(0, startIndex), max(0, items.count - 1)))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !items.isEmpty {
                PlayerStage(
                    item: items[index],
                    playlist: items,
                    index: index,
                    chromeState: chromeState,
                    onClose: onClose,
                    onSelect: { next in index = next },
                    onNext: {
                        guard items.count > 1 else { return }
                        index = (index + 1) % items.count
                    },
                    onPrevious: {
                        guard items.count > 1 else { return }
                        index = (index - 1 + items.count) % items.count
                    }
                )
                .id(items[index].id)
            }
        }
    }
}

struct PlayerStage: View {
    let item: VideoItem
    let playlist: [VideoItem]
    let index: Int
    let chromeState: ChromeState
    let onClose: () -> Void
    let onSelect: (Int) -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var engine: PlayerEngine
    @StateObject private var scrubPreview: ScrubPreviewStore
    @State private var controlsVisible = true
    @State private var locked = false
    @State private var showPlaylist = false
    @State private var hud: PlayerHUD?
    @State private var hideTask: DispatchWorkItem?
    @State private var hudTask: DispatchWorkItem?

    @State private var dragAxis: DragAxis?
    @State private var dragSide: VerticalSide = .right
    @State private var dragStartTime: Double = 0
    @State private var dragStartVolume: Double = 100
    @State private var dragStartBrightness: CGFloat = 0.5
    @State private var dragPreview: Double?

    @AppStorage("vlcplayer.loopMode") private var loopRaw = PlayerLoopMode.off.rawValue
    @AppStorage("vlcplayer.fitMode") private var fitRaw = PlayerFitMode.fit.rawValue

    init(
        item: VideoItem,
        playlist: [VideoItem],
        index: Int,
        chromeState: ChromeState,
        onClose: @escaping () -> Void,
        onSelect: @escaping (Int) -> Void,
        onNext: @escaping () -> Void,
        onPrevious: @escaping () -> Void
    ) {
        self.item = item
        self.playlist = playlist
        self.index = index
        self.chromeState = chromeState
        self.onClose = onClose
        self.onSelect = onSelect
        self.onNext = onNext
        self.onPrevious = onPrevious
        _engine = StateObject(
            wrappedValue: PlayerEngine(url: item.url, fallbackDuration: item.duration)
        )
        _scrubPreview = StateObject(wrappedValue: ScrubPreviewStore(url: item.url))
    }

    private var loopMode: PlayerLoopMode {
        PlayerLoopMode(rawValue: loopRaw) ?? .off
    }

    private var displayDuration: Double {
        engine.duration > 0 ? engine.duration : (item.duration ?? 0)
    }

    private var displayTime: Double {
        dragPreview ?? engine.currentTime
    }

    private var progress: Double {
        guard displayDuration > 0 else { return 0 }
        return min(max(displayTime / displayDuration, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                VLCVideoSurface(engine: engine)
                    .ignoresSafeArea()

                if !locked {
                    gestureLayer(size: proxy.size)
                }

                if engine.isBuffering, engine.status != .failed {
                    loadingView
                }

                if engine.status == .failed {
                    failureView
                }

                if engine.status == .ended, loopMode == .off {
                    endedView
                }

                if locked {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { flash("lock.fill", "已锁定 · 点顶部解锁") }
                    lockedPill
                } else if controlsVisible {
                    chrome
                        .transition(.opacity)
                }

                if let hud {
                    PlayerHUDView(hud: hud)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(Color.black)
        .onChange(of: controlsVisible) { visible in
            chromeState.hidden = !visible
            StatusBarCenter.shared.set(hidden: !visible, hideHomeIndicator: true)
        }
        .onAppear {
            chromeState.hidden = !controlsVisible
            StatusBarCenter.shared.set(hidden: !controlsVisible, hideHomeIndicator: true)
            probeTogglesIfNeeded()
            engine.onEnd = { handleEnd() }
            engine.fitMode = PlayerFitMode(rawValue: fitRaw) ?? .fit
            engine.start()
            scrubPreview.prepare(duration: displayDuration)
            scheduleHide()
        }
        .onDisappear {
            chromeState.hidden = false
            StatusBarCenter.shared.reset()
            cancelHide()
            hudTask?.cancel()
            engine.onEnd = nil
            engine.stop()
        }
        .onChange(of: engine.isPlaying) { playing in
            if playing {
                if !locked { scheduleHide() }
            } else {
                cancelHide()
                if !locked {
                    withAnimation(.easeOut(duration: 0.18)) { controlsVisible = true }
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .background:
                engine.pauseForBackground()
                if !locked {
                    cancelHide()
                    withAnimation(.easeOut(duration: 0.18)) { controlsVisible = true }
                }
            case .active:
                engine.reactivateAudio()
            default:
                break
            }
        }
        .onChange(of: engine.duration) { newDuration in
            scrubPreview.prepare(duration: newDuration > 0 ? newDuration : displayDuration)
        }
        .onChange(of: engine.status) { newStatus in
            if newStatus == .ended || newStatus == .failed {
                cancelHide()
                if !locked {
                    withAnimation(.easeOut(duration: 0.18)) { controlsVisible = true }
                }
            }
        }
        .sheet(isPresented: $showPlaylist) {
            PlaylistSheet(items: playlist, currentIndex: index) { selected in
                showPlaylist = false
                onSelect(selected)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
    }

    // MARK: - Chrome

    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(.black.opacity(0.34)))
            }
            .buttonStyle(.plain)

            Text(item.displayName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)

            Spacer(minLength: 8)

            Button {
                setLocked(true)
            } label: {
                Image(systemName: "lock.open")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(.black.opacity(0.34)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 28)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.72), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 18)
                .onEnded { value in
                    guard value.translation.height > 75,
                          abs(value.translation.height) > abs(value.translation.width) * 1.2 else { return }
                    onClose()
                }
        )
    }

    private var bottomBar: some View {
        VStack(spacing: 7) {
            HStack {
                Text(VLCTheme.clock(displayTime))
                Spacer()
                Text("-\(VLCTheme.clock(max(0, displayDuration - displayTime)))")
                    .foregroundStyle(VLCTheme.textDim)
            }
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white.opacity(0.82))
            .padding(.horizontal, 4)

            ScrubBar(
                progress: progress,
                enabled: displayDuration > 0,
                previewImage: scrubPreview.image,
                previewTime: VLCTheme.clock(displayTime),
                onScrub: { ratio in
                    let target = ratio * displayDuration
                    dragPreview = target
                    cancelHide()
                    scrubPreview.update(time: target, duration: displayDuration)
                },
                onCommit: { ratio in
                    let target = ratio * displayDuration
                    engine.seek(to: target)
                    dragPreview = nil
                    scrubPreview.endScrub()
                    bump()
                }
            )

            HStack(spacing: 28) {
                controlButton("gobackward.10", size: 23) {
                    engine.skip(-10)
                    flash("gobackward.10", "−10 秒")
                    bump()
                }

                Button {
                    engine.togglePlay()
                    bump()
                } label: {
                    ZStack {
                        Circle()
                            .fill(.white)
                            .frame(width: 62, height: 62)
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.black)
                    }
                }
                .buttonStyle(.plain)

                controlButton("goforward.10", size: 23) {
                    engine.skip(10)
                    flash("goforward.10", "+10 秒")
                    bump()
                }
            }
            .padding(.vertical, 8)

            HStack(spacing: 0) {
                utilityButton {
                    engine.cycleSpeed()
                    flash("speedometer", "\(speedLabel)")
                    bump()
                } label: {
                    VStack(spacing: 4) {
                        Text(speedLabel)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                        Text("倍速")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(VLCTheme.textDim)
                    }
                    .foregroundStyle(.white.opacity(0.88))
                }

                utilityButton {
                    engine.toggleFit()
                    fitRaw = engine.fitMode.rawValue
                    flash(engine.fitMode == .fit ? "rectangle.arrowtriangle.2.inward" : "rectangle.arrowtriangle.2.outward",
                          engine.fitMode == .fit ? "适应画面" : "填充画面")
                    bump()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: engine.fitMode == .fit
                              ? "arrow.down.right.and.arrow.up.left"
                              : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 15, weight: .semibold))
                        Text("画面")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(VLCTheme.textDim)
                    }
                    .foregroundStyle(.white.opacity(0.88))
                }

                utilityButton {
                    cycleLoop()
                    bump()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: loopMode.icon)
                            .font(.system(size: 15, weight: .semibold))
                        Text(loopMode == .one ? "单个" : loopMode == .all ? "列表" : "关闭")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(VLCTheme.textDim)
                    }
                    .foregroundStyle(loopMode.isActive ? VLCTheme.orange : .white.opacity(0.88))
                }

                utilityButton {
                    engine.toggleMute()
                    flash(soundIsMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                          soundIsMuted ? "已静音" : "已取消静音")
                    bump()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: soundIsMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text("声音")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(VLCTheme.textDim)
                    }
                    .foregroundStyle(.white.opacity(0.88))
                }

                utilityButton {
                    showPlaylist = true
                    bump()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 15, weight: .semibold))
                        Text("列表")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(VLCTheme.textDim)
                    }
                    .foregroundStyle(.white.opacity(0.88))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 7)
        .background(
            LinearGradient(
                colors: [.clear, .black.opacity(0.92)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var speedLabel: String {
        switch engine.speed {
        case 0.5: return "0.5×"
        case 0.75: return "0.75×"
        case 1.0: return "1×"
        case 1.25: return "1.25×"
        case 1.5: return "1.5×"
        case 2.0: return "2×"
        default: return String(format: "%.2f×", engine.speed)
        }
    }

    private var soundIsMuted: Bool {
        engine.isMuted || engine.volume == 0
    }

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(VLCTheme.orange)
                .scaleEffect(1.25)
            Text("正在打开…")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(VLCTheme.textDim)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(.black.opacity(0.46))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var failureView: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(VLCTheme.orange)
            Text("VLC 打不开这个文件")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
            Text(engine.errorText ?? "文件可能损坏，或者包含当前版本不支持的编码。")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(VLCTheme.textDim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
            Button {
                engine.retry()
                bump()
            } label: {
                Text("重试")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(VLCTheme.orange)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(24)
        .background(.black.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var endedView: some View {
        VStack(spacing: 14) {
            Button {
                engine.replay()
                bump()
            } label: {
                ZStack {
                    Circle().fill(.white).frame(width: 66, height: 66)
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.black)
                }
            }
            .buttonStyle(.plain)

            Text("播放结束")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.82))

            if playlist.count > 1 {
                Button {
                    onNext()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "forward.end.fill")
                        Text("下一个")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VLCTheme.orange)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .background(.black.opacity(0.52))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var lockedPill: some View {
        VStack {
            Button {
                setLocked(false)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text("已锁定")
                        .font(.system(size: 12, weight: .semibold))
                    Text("解锁")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(VLCTheme.orange)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .contentShape(Capsule())
            .padding(.top, 12)
            Spacer()
        }
    }

    @ViewBuilder
    private func controlButton(_ icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func utilityButton<Content: View>(action: @escaping () -> Void, @ViewBuilder label: () -> Content) -> some View {
        Button(action: action) {
            label()
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Gestures

    private func gestureLayer(size: CGSize) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(count: 2)
                    .exclusively(before: SpatialTapGesture(count: 1))
                    .onEnded { value in
                        switch value {
                        case .first(let tap):
                            handleDoubleTap(at: tap.location, size: size)
                        case .second:
                            toggleControls()
                        }
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .local)
                    .onChanged { value in dragChanged(value, size: size) }
                    .onEnded { value in dragEnded(value, size: size) }
            )
    }

    private func probeTogglesIfNeeded() {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-probeToggle") else { return }
        loopRaw = PlayerLoopMode.one.rawValue
        for step in stride(from: 6.0, through: 40.0, by: 6.0) {
            DispatchQueue.main.asyncAfter(deadline: .now() + step) { toggleControls() }
        }
        #endif
    }

    private func toggleControls() {
        guard !locked else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            controlsVisible.toggle()
        }
        if controlsVisible { scheduleHide() } else { cancelHide() }
    }

    private func handleDoubleTap(at point: CGPoint, size: CGSize) {
        let delta: Double = point.x < size.width / 2 ? -10 : 10
        engine.skip(delta)
        flash(delta < 0 ? "gobackward.10" : "goforward.10", delta < 0 ? "−10 秒" : "+10 秒")
        revealForInteraction()
    }

    private func dragChanged(_ value: DragGesture.Value, size: CGSize) {
        if dragAxis == nil {
            let translation = value.translation
            guard hypot(translation.width, translation.height) > 14 else { return }
            if abs(translation.width) > abs(translation.height) {
                dragAxis = .horizontal
                dragStartTime = engine.currentTime
            } else {
                dragAxis = .vertical
                dragStartVolume = Double(engine.volume)
                dragStartBrightness = UIScreen.main.brightness
                dragSide = value.startLocation.x < size.width / 2 ? .left : .right
            }
            cancelHide()
        }

        guard let axis = dragAxis else { return }

        if axis == .horizontal {
            let range = min(max(displayDuration, 60), 480)
            let delta = Double(value.translation.width / max(size.width, 1)) * range
            let target = min(max(0, dragStartTime + delta), max(displayDuration, 0))
            dragPreview = target
            showHUD(
                icon: "arrow.left.and.right",
                text: "\(VLCTheme.clock(target))  \(VLCTheme.signedClock(delta))"
            )
        } else {
            let delta = Double(value.translation.height / max(size.height, 1))
            if dragSide == .left {
                let brightness = min(max(Double(dragStartBrightness) - delta, 0), 1)
                UIScreen.main.brightness = CGFloat(brightness)
                showHUD(icon: "sun.max.fill", text: "亮度 \(Int(brightness * 100))%")
            } else {
                let volume = min(max(dragStartVolume - delta * 100, 0), 100)
                engine.setVolume(volume)
                showHUD(
                    icon: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    text: "音量 \(Int(volume))%"
                )
            }
        }
    }

    private func dragEnded(_ value: DragGesture.Value, size: CGSize) {
        if dragAxis == .horizontal, let target = dragPreview {
            engine.seek(to: target)
        }
        dragAxis = nil
        dragPreview = nil
        scheduleHUDHide(after: 0.55)
        bump()
    }

    // MARK: - End / loop / lock

    private func handleEnd() {
        switch loopMode {
        case .one:
            engine.replay()
        case .all:
            if playlist.count > 1 {
                onNext()
            } else {
                engine.replay()
            }
        case .off:
            cancelHide()
            if !locked {
                withAnimation(.easeOut(duration: 0.2)) { controlsVisible = true }
            }
        }
    }

    private func cycleLoop() {
        switch loopMode {
        case .off:
            loopRaw = PlayerLoopMode.all.rawValue
        case .all:
            loopRaw = PlayerLoopMode.one.rawValue
        case .one:
            loopRaw = PlayerLoopMode.off.rawValue
        }
    }

    private func setLocked(_ next: Bool) {
        withAnimation(.easeOut(duration: 0.2)) {
            locked = next
            controlsVisible = !next
        }
        cancelHide()
        if !next { bump() }
    }

    // MARK: - Auto hide / HUD

    private func revealForInteraction() {
        withAnimation(.easeOut(duration: 0.18)) { controlsVisible = true }
        scheduleHide()
    }

    private func bump() {
        withAnimation(.easeOut(duration: 0.18)) { controlsVisible = true }
        scheduleHide()
    }

    private func scheduleHide(after seconds: Double = 5) {
        hideTask?.cancel()
        guard !locked, engine.isPlaying else { return }
        let task = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.24)) {
                controlsVisible = false
            }
        }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }

    private func cancelHide() {
        hideTask?.cancel()
        hideTask = nil
    }

    private func showHUD(icon: String, text: String) {
        hudTask?.cancel()
        hud = PlayerHUD(icon: icon, text: text)
    }

    private func flash(_ icon: String, _ text: String) {
        showHUD(icon: icon, text: text)
        scheduleHUDHide(after: 0.7)
    }

    private func scheduleHUDHide(after seconds: Double) {
        hudTask?.cancel()
        let task = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.18)) { hud = nil }
        }
        hudTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }
}

private struct PlayerHUDView: View {
    let hud: PlayerHUD

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: hud.icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(VLCTheme.orange)
            Text(hud.text)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.black.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .allowsHitTesting(false)
    }
}

struct VLCVideoSurface: UIViewRepresentable {
    let engine: PlayerEngine

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        engine.attach(view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // The VLC drawable is attached once in makeUIView. Reassigning it on every
        // SwiftUI update would recreate the video output layer.
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: ()) {
        // The engine owns the player; the view is detached in PlayerStage.onDisappear.
    }
}

struct PlaylistSheet: View {
    let items: [VideoItem]
    let currentIndex: Int
    let onSelect: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            VLCTheme.bg.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("播放列表")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("\(items.count)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(VLCTheme.textFaint)
                }

                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                            Button {
                                onSelect(offset)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        Circle()
                                            .fill(offset == currentIndex ? VLCTheme.orange.opacity(0.18) : .white.opacity(0.05))
                                            .frame(width: 36, height: 36)
                                        if offset == currentIndex {
                                            Image(systemName: "waveform")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(VLCTheme.orange)
                                        } else {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(VLCTheme.textFaint)
                                        }
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.displayName)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(offset == currentIndex ? .white : .white.opacity(0.78))
                                            .lineLimit(1)
                                        Text(item.subtitle)
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundStyle(VLCTheme.textFaint)
                                    }

                                    Spacer()

                                    if offset == currentIndex {
                                        Text("正在播放")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(VLCTheme.orange)
                                    }
                                }
                                .padding(10)
                                .background(offset == currentIndex ? VLCTheme.cardStrong : VLCTheme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 10)
        }
    }
}
