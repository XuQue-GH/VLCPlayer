import SwiftUI
import AVFoundation
import UIKit

struct VideoRow: View {
    let item: VideoItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                ThumbnailView(item: item)
                    .frame(width: 112, height: 63)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(.white.opacity(0.10), lineWidth: 0.5)
                    }

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(VLCTheme.textDim)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                ZStack {
                    Circle()
                        .fill(VLCTheme.orange.opacity(0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(VLCTheme.orange)
                }
            }
            .padding(12)
            .background(VLCTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct ThumbnailView: View {
    let item: VideoItem
    @StateObject private var loader = ThumbnailLoader()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.16), Color(white: 0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                VStack(spacing: 5) {
                    Image(systemName: "film.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(VLCTheme.orange.opacity(0.78))
                    Text(item.fileExtension.isEmpty ? "VIDEO" : item.fileExtension.uppercased())
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(VLCTheme.textFaint)
                }
            }
        }
        .clipped()
        .onAppear {
            loader.load(url: item.url)
        }
    }
}

struct ScrubBar: View {
    let progress: Double
    let enabled: Bool
    let previewImage: UIImage?
    let previewTime: String
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void

    @State private var dragging = false
    @State private var localValue: Double = 0

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let shown = max(0, min(1, dragging ? localValue : progress))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .frame(height: 4)
                Capsule()
                    .fill(VLCTheme.orange)
                    .frame(width: width * shown, height: 4)

                Circle()
                    .fill(.white)
                    .frame(width: dragging ? 16 : 12, height: dragging ? 16 : 12)
                    .overlay {
                        Circle().stroke(.black.opacity(0.20), lineWidth: 0.5)
                    }
                    .position(x: width * shown, y: proxy.size.height / 2)
                    .shadow(color: .black.opacity(0.28), radius: 3, y: 1)

                if dragging {
                    ScrubPreviewBubble(image: previewImage, timeText: previewTime)
                        .position(
                            x: min(max(width * shown, min(96, width / 2)), width - min(96, width / 2)),
                            y: -70
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.90, anchor: .bottom)))
                        .allowsHitTesting(false)
                        .zIndex(4)
                }
            }
            .animation(.easeOut(duration: 0.12), value: dragging)
            .frame(height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard enabled else { return }
                        if !dragging {
                            dragging = true
                            localValue = progress
                        }
                        let next = max(0, min(1, value.location.x / width))
                        localValue = next
                        onScrub(next)
                    }
                    .onEnded { value in
                        guard enabled else { return }
                        let next = max(0, min(1, value.location.x / width))
                        dragging = false
                        onCommit(next)
                    }
            )
        }
        .frame(height: 26)
        .opacity(enabled ? 1 : 0.45)
    }
}


private struct ScrubPreviewBubble: View {
    let image: UIImage?
    let timeText: String

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Color.black

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    LinearGradient(
                        colors: [Color(white: 0.16), Color(white: 0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "film.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(VLCTheme.orange.opacity(0.65))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                LinearGradient(
                    colors: [.clear, .black.opacity(0.72)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 34)
                .frame(maxHeight: .infinity, alignment: .bottom)

                Text(timeText)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.black.opacity(0.58)))
                    .padding(7)
            }
            .frame(width: 176, height: 99)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(.white.opacity(0.18), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.45), radius: 12, y: 5)

            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.black.opacity(0.82))
                .offset(y: -1)
        }
        .frame(width: 184)
    }
}

@MainActor
final class ScrubPreviewStore: ObservableObject {
    @Published private(set) var image: UIImage?

    private let url: URL
    private var coarseGenerator: AVAssetImageGenerator?
    private var exactGenerator: AVAssetImageGenerator?
    private var coarseCache: [Int: UIImage] = [:]
    private var exactCache: [Int: UIImage] = [:]
    private var exactOrder: [Int] = []
    private let exactLimit = 28
    private var warmTask: Task<Void, Never>?
    private var exactTask: Task<Void, Never>?
    private var latestKey: Int?
    private var prepared = false
    private var warmStarted = false
    private var preparedDuration: Double = 0

    init(url: URL) {
        self.url = url
    }

    deinit {
        warmTask?.cancel()
        exactTask?.cancel()
    }

    func prepare(duration: Double) {
        guard !prepared, duration.isFinite, duration > 0 else { return }
        prepared = true

        preparedDuration = duration
        let asset = AVURLAsset(url: url)
        coarseGenerator = Self.makeGenerator(asset: asset)
        exactGenerator = Self.makeGenerator(asset: asset)
    }

    func update(time: Double, duration: Double) {
        guard duration.isFinite, duration > 0 else { return }
        let key = min(1000, max(0, Int((time / duration * 1000).rounded())))
        latestKey = key

        if let exact = exactCache[key] {
            image = exact
            return
        }
        if let coarse = nearestCoarse(for: key) {
            image = coarse
        }

        exactTask?.cancel()
        guard prepared, let exactGenerator else { return }

        if !warmStarted {
            warmStarted = true
            startWarm()
        }

        exactGenerator.cancelAllCGImageGeneration()
        let seconds = min(max(0, time), max(0, duration - 0.05))
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        exactTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard !Task.isCancelled, let self else { return }
            guard let result = try? await exactGenerator.image(at: target) else { return }
            guard !Task.isCancelled else { return }
            let frame = UIImage(cgImage: result.image)
            self.storeExact(frame, for: key)
            if self.latestKey == key {
                self.image = frame
            }
        }
    }

    func endScrub() {
        exactTask?.cancel()
        exactTask = nil
        latestKey = nil
    }

    private func startWarm() {
        guard let coarseGenerator, preparedDuration > 0 else { return }
        let duration = preparedDuration
        warmTask = Task(priority: .utility) { [weak self] in
            for bucket in stride(from: 0, through: 100, by: 5) {
                guard !Task.isCancelled else { return }
                guard let self else { return }
                let seconds = min(duration * Double(bucket) / 100.0, max(0, duration - 0.05))
                let time = CMTime(seconds: seconds, preferredTimescale: 600)
                guard let result = try? await coarseGenerator.image(at: time) else { continue }
                guard !Task.isCancelled else { return }
                self.coarseCache[bucket] = UIImage(cgImage: result.image)
                self.publishNearest()
            }
        }
    }

    private func storeExact(_ frame: UIImage, for key: Int) {
        if exactCache.updateValue(frame, forKey: key) == nil {
            exactOrder.append(key)
        }
        while exactOrder.count > exactLimit {
            let oldest = exactOrder.removeFirst()
            exactCache.removeValue(forKey: oldest)
        }
    }

    private func publishNearest() {
        guard let latestKey else { return }
        if let exact = exactCache[latestKey] {
            image = exact
        } else if let coarse = nearestCoarse(for: latestKey) {
            image = coarse
        }
    }

    private func nearestCoarse(for key: Int) -> UIImage? {
        guard !coarseCache.isEmpty else { return nil }
        let bucket = min(100, max(0, Int((Double(key) / 10.0).rounded())))
        let nearest = coarseCache.keys.min { abs($0 - bucket) < abs($1 - bucket) }
        return nearest.flatMap { coarseCache[$0] }
    }

    private static func makeGenerator(asset: AVAsset) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 360)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.35, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.35, preferredTimescale: 600)
        return generator
    }
}
