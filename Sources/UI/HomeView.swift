import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct PlaylistRequest: Identifiable {
    let id = UUID()
    let items: [VideoItem]
    let startIndex: Int
}

struct HomeView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var showImporter = false
    @State private var photoSelections: [PhotosPickerItem] = []
    @State private var playerRequest: PlaylistRequest?
    @State private var importing = false

    var body: some View {
        ZStack(alignment: .top) {
            VLCTheme.bg.ignoresSafeArea()

            RadialGradient(
                colors: [VLCTheme.orange.opacity(0.16), .clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 480
            )
            .frame(height: 500)
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    header
                    importCards
                    recentSection
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 34)
                .frame(maxWidth: 760, alignment: .leading)
            }
        }
        .overlay {
            if importing {
                importingOverlay
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: importContentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                guard !urls.isEmpty else { return }
                importing = true
                Task {
                    let items = await library.importURLs(urls)
                    importing = false
                    if !items.isEmpty {
                        playerRequest = PlaylistRequest(items: items, startIndex: 0)
                    }
                }
            case .failure(let error):
                library.errorMessage = "打开文件失败：\(error.localizedDescription)"
            }
        }
        .onChange(of: photoSelections) { selections in
            guard !selections.isEmpty else { return }
            importPhotos(selections)
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active, !importing else { return }
            Task { await library.refresh() }
        }
        .onChange(of: playerRequest?.id) { _ in
            guard let request = playerRequest else { return }
            PlayerPresenter.shared.present(request: request) {
                playerRequest = nil
            }
        }
        .onAppear {
            DispatchQueue.main.async { RootInstaller.installIfNeeded() }
            if ProcessInfo.processInfo.arguments.contains("-smokePlayer") {
                openSample()
            }
        }
        .onOpenURL { url in
            Task {
                if let item = await library.importSingle(url) {
                    playerRequest = PlaylistRequest(items: [item], startIndex: 0)
                }
            }
        }
        .alert(
            "出了点问题",
            isPresented: Binding(
                get: { library.errorMessage != nil },
                set: { if !$0 { library.errorMessage = nil } }
            )
        ) {
            Button("知道了", role: .cancel) { library.errorMessage = nil }
        } message: {
            Text(library.errorMessage ?? "")
        }
        .statusBarHidden(false)
        .persistentSystemOverlays(.automatic)
    }

    private var importContentTypes: [UTType] {
        var types: [UTType] = [.audiovisualContent]
        for ext in ["mkv", "webm"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(VLCTheme.orange)
                Text("VLC ENGINE")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .tracking(2.4)
                    .foregroundStyle(VLCTheme.orange)
            }

            Text("播放器")
                .font(.system(size: 42, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text("把视频丢进来，剩下的交给 VLC。")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(VLCTheme.textDim)
        }
    }

    private var importCards: some View {
        VStack(spacing: 12) {
            Button {
                showImporter = true
            } label: {
                HStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(.black.opacity(0.18))
                            .frame(width: 46, height: 46)
                        Image(systemName: "plus")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.black)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("打开视频")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.black)
                        Text("从「文件」导入，支持 MKV、AVI、HEVC 等")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.black.opacity(0.62))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.black.opacity(0.55))
                }
                .padding(18)
                .background(
                    LinearGradient(
                        colors: [VLCTheme.orangeSoft, VLCTheme.orange],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)

            PhotosPicker(
                selection: $photoSelections,
                maxSelectionCount: 9,
                matching: .videos
            ) {
                HStack(spacing: 14) {
                    Image(systemName: "photo.stack.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(VLCTheme.orange)
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(VLCTheme.orange.opacity(0.12)))

                    VStack(alignment: .leading, spacing: 3) {
                        Text("从相册导入")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("选照片里的视频，支持一次选多个")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(VLCTheme.textDim)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(VLCTheme.textFaint)
                }
                .padding(16)
                .background(VLCTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                openSample()
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "play.rectangle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(VLCTheme.orange)
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(VLCTheme.orange.opacity(0.12)))

                    VStack(alignment: .leading, spacing: 3) {
                        Text("先试一段")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("内置 10 秒测试片段，不导入也能播")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(VLCTheme.textDim)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(VLCTheme.textFaint)
                }
                .padding(16)
                .background(VLCTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("最近添加")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Text(library.videos.isEmpty ? "等待第一个视频" : "\(library.videos.count) 个视频")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(VLCTheme.textFaint)
            }

            if library.videos.isEmpty {
                emptyState
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(library.videos) { item in
                        VideoRow(item: item) {
                            playerRequest = PlaylistRequest(
                                items: library.videos,
                                startIndex: library.videos.firstIndex(of: item) ?? 0
                            )
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                library.delete(item)
                            } label: {
                                Label("删除视频", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(VLCTheme.orange)
                Text("还没有视频")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text("点上面的「打开视频」或「从相册导入」；也可以在「文件」App 里把视频拖进「VLC 播放器」文件夹。")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(VLCTheme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VLCTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 11, weight: .semibold))
            Text("本地播放 · 不上传 · VLCKit 3.7.5")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
            Spacer()
        }
        .foregroundStyle(VLCTheme.textFaint)
        .padding(.top, 6)
    }

    private var importingOverlay: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .tint(VLCTheme.orange)
                    .scaleEffect(1.2)
                Text("正在导入…")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func importPhotos(_ selections: [PhotosPickerItem]) {
        importing = true
        Task {
            var tempURLs: [URL] = []
            for selection in selections {
                if let movie = try? await selection.loadTransferable(type: PhotoMovie.self) {
                    tempURLs.append(movie.url)
                }
            }

            let items = await library.importURLs(tempURLs, moveTemporaryFiles: true)
            for url in tempURLs {
                try? FileManager.default.removeItem(at: url)
            }

            importing = false
            photoSelections = []

            if !items.isEmpty {
                playerRequest = PlaylistRequest(items: items, startIndex: 0)
            } else {
                library.errorMessage = "相册里的视频没有读出来。可能是 iCloud 视频还没下载到本机，或格式不受支持。"
            }
        }
    }

    private func openSample() {
        Task {
            guard let sample = await library.sampleItem() else {
                library.errorMessage = "内置示例视频没有打进安装包。"
                return
            }
            playerRequest = PlaylistRequest(items: [sample], startIndex: 0)
        }
    }
}


private struct PhotoMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("vlc-photo-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return Self(url: destination)
        }
    }
}
