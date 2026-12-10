import Foundation
import AVFoundation
import UIKit

struct VideoItem: Identifiable, Hashable {
    let url: URL
    var displayName: String
    let fileExtension: String
    let byteCount: Int64
    let duration: Double?
    let modifiedAt: Date?

    var id: String { url.standardizedFileURL.path }

    var subtitle: String {
        var pieces: [String] = []
        if byteCount > 0 {
            pieces.append(ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file))
        }
        if let duration, duration > 0 {
            pieces.append(VLCTheme.clock(duration))
        }
        if !fileExtension.isEmpty {
            pieces.append(fileExtension.uppercased())
        }
        return pieces.joined(separator: " · ")
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var videos: [VideoItem] = []
    @Published var errorMessage: String?

    let folderURL: URL
    private let fileManager = FileManager.default

    init() {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        folderURL = documents.appendingPathComponent("Videos", isDirectory: true)
        try? fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        Task { await refresh() }
    }

    func refresh() async {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            videos = []
            return
        }

        var found: [VideoItem] = []
        for url in urls {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            found.append(await makeItem(url))
        }
        videos = found.sorted {
            ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast)
        }
    }

    func importURLs(_ urls: [URL], moveTemporaryFiles: Bool = false) async -> [VideoItem] {
        var imported: [VideoItem] = []
        let folder = folderURL

        for source in urls {
            do {
                let destination = try await Task.detached(priority: .userInitiated) {
                    try Self.placeFile(source, in: folder, move: moveTemporaryFiles)
                }.value
                imported.append(await makeItem(destination))
            } catch {
                errorMessage = "导入失败：\(error.localizedDescription)"
            }
        }

        await refresh()
        return imported
    }

    func importSingle(_ url: URL) async -> VideoItem? {
        let items = await importURLs([url])
        return items.first
    }

    func delete(_ item: VideoItem) {
        do {
            try fileManager.removeItem(at: item.url)
            Task { await refresh() }
        } catch {
            errorMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    func sampleItem() async -> VideoItem? {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "mp4") else { return nil }
        var item = await makeItem(url)
        item.displayName = "VLC 示例片段"
        return item
    }

    private func makeItem(_ url: URL) async -> VideoItem {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values?.fileSize ?? 0)
        let modified = values?.contentModificationDate

        var duration: Double?
        let asset = AVURLAsset(url: url)
        if let loaded = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(loaded)
            if seconds.isFinite, seconds > 0 {
                duration = seconds
            }
        }

        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        return VideoItem(
            url: url,
            displayName: base.isEmpty ? "未命名视频" : base,
            fileExtension: ext,
            byteCount: size,
            duration: duration,
            modifiedAt: modified
        )
    }

    private nonisolated static func placeFile(
        _ source: URL,
        in folder: URL,
        move: Bool
    ) throws -> URL {
        let fileManager = FileManager.default
        let access = source.startAccessingSecurityScopedResource()
        defer {
            if access { source.stopAccessingSecurityScopedResource() }
        }

        let sourceURL = source.resolvingSymlinksInPath().standardizedFileURL
        let folderURL = folder.resolvingSymlinksInPath().standardizedFileURL

        if sourceURL.deletingLastPathComponent() == folderURL,
           fileManager.fileExists(atPath: sourceURL.path) {
            return sourceURL
        }

        let clean = sourceURL.lastPathComponent.isEmpty ? "video" : sourceURL.lastPathComponent
        let nsName = clean as NSString
        let base = nsName.deletingPathExtension
        let ext = nsName.pathExtension
        var destination = folderURL.appendingPathComponent(clean)
        var index = 2
        while fileManager.fileExists(atPath: destination.path) {
            let nextName = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            destination = folderURL.appendingPathComponent(nextName)
            index += 1
        }

        if move {
            do {
                try fileManager.moveItem(at: sourceURL, to: destination)
            } catch {
                try fileManager.copyItem(at: sourceURL, to: destination)
            }
        } else {
            try fileManager.copyItem(at: sourceURL, to: destination)
        }
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
        return destination
    }
}

@MainActor
final class ThumbnailLoader: ObservableObject {
    @Published var image: UIImage?
    private var task: Task<Void, Never>?

    func load(url: URL) {
        task?.cancel()
        task = Task { [weak self] in
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 360)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

            var seconds = 0.0
            if let duration = try? await asset.load(.duration) {
                let total = CMTimeGetSeconds(duration)
                if total.isFinite, total > 0 {
                    seconds = min(1.0, total / 2)
                }
            }
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            if let result = try? await generator.image(at: time) {
                guard !Task.isCancelled else { return }
                self?.image = UIImage(cgImage: result.image)
            }
        }
    }

    deinit {
        task?.cancel()
    }
}
