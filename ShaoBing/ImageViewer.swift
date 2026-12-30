import SwiftUI
import Photos

struct ImageViewerState: Identifiable {
    let id = UUID()
    let urls: [URL]
    let index: Int
}

struct FullscreenImageViewer: View {
    let urls: [URL]
    let initialIndex: Int
    let previews: [String: UIImage]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.conservePower) private var conservePower
    @Environment(\.autoLoadPostImages) private var autoLoadPostImages
    @Environment(\.scenePhase) private var phase
    @State private var selection: Int
    @State private var currentInfo: (index: Int, info: LoadedImageInfo)?
    @State private var saveToast: String?
    @State private var saving = false

    init(urls: [URL], initialIndex: Int, previews: [String: UIImage] = [:]) {
        self.previews = previews
        self.urls = urls
        self.initialIndex = initialIndex
        _selection = State(initialValue: initialIndex)
    }

    private var nextURL: URL? {
        guard phase == .active, autoLoadPostImages, currentInfo?.index == selection,
              let next = PostImageStore.prefetchURL(in: urls, after: selection, conserving: conservePower),
              previews[next.absoluteString] == nil, previews[next.path] == nil else { return nil }
        return next
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $selection) {
                ForEach(urls.indices, id: \.self) { idx in
                    ZoomableImagePage(url: urls[idx], isActive: selection == idx, preview: previews[urls[idx].absoluteString] ?? previews[urls[idx].path]) { info in
                        if selection == idx {
                            currentInfo = (idx, info)
                        }
                    }
                    .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .onChange(of: selection) { _, newValue in
                if currentInfo?.index != newValue {
                    currentInfo = nil
                }
            }

            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    Spacer()
                    Text("\(selection + 1) / \(urls.count)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)

                Spacer()

                VStack(spacing: 10) {
                    if let saveToast {
                        Text(saveToast)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }

                    if let info = currentInfo, info.index == selection {
                        Text(info.info.summary)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                            .monospacedDigit()
                    }

                    HStack(spacing: 32) {
                        ShareLink(item: urls[selection]) {
                            Label("分享", systemImage: "square.and.arrow.up")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.white)
                        }

                        Button {
                            guard !saving else { return }
                            Task { await saveToPhotos(url: urls[selection]) }
                        } label: {
                            Label(saving ? "保存中…" : "保存到相册", systemImage: "square.and.arrow.down")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.white)
                        }
                        .disabled(saving)
                    }
                }
                .padding(.bottom, 26)
            }
        }
        .statusBarHidden(true)
        .task(id: nextURL, priority: .background) { [nextURL] in
            guard let nextURL else { return }
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            await PostImageStore.shared.prefetch(nextURL)
        }
    }

    private func saveToPhotos(url: URL) async {
        saving = true
        defer { saving = false }
        guard let data = await PostImageStore.shared.originalData(url) else {
            showToast("原图获取失败")
            return
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            showToast("请在系统设置中允许访问相册")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }
            showToast("已保存到相册")
        } catch {
            showToast("保存失败")
        }
    }

    @MainActor private func showToast(_ text: String) {
        saveToast = text
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if saveToast == text { saveToast = nil }
        }
    }
}

private struct ZoomableImagePage: View {
    let url: URL
    let isActive: Bool
    let preview: UIImage?
    let onLoaded: (LoadedImageInfo) -> Void
    @Environment(\.displayScale) private var displayScale
    @State private var info: LoadedImageInfo?
    @State private var failed = false
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private func clampOffset(_ proposed: CGSize, scale: CGFloat, in container: CGSize) -> CGSize {
        guard scale > 1.01 else { return .zero }
        let maxX = max(0, (container.width * (scale - 1)) / 2)
        let maxY = max(0, (container.height * (scale - 1)) / 2)
        return CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
    }

    var body: some View {
        GeometryReader { geo in
            let edge = max(geo.size.width, geo.size.height)
            let maxPx = min(2400, Int((edge * displayScale).rounded(.up)))
            ZStack {
                if let image = info?.image ?? preview {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .offset(offset)
                        .gesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    scale = max(1, min(4, lastScale * value.magnification))
                                    if scale <= 1.01 {
                                        offset = .zero
                                        lastOffset = .zero
                                    } else {
                                        offset = clampOffset(lastOffset, scale: scale, in: geo.size)
                                    }
                                }
                                .onEnded { _ in
                                    lastScale = scale
                                    lastOffset = clampOffset(offset, scale: scale, in: geo.size)
                                    offset = lastOffset
                                }
                        )
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 8)
                                .onChanged { value in
                                    guard scale > 1.01 else { return }
                                    let proposed = CGSize(
                                        width: lastOffset.width + value.translation.width,
                                        height: lastOffset.height + value.translation.height
                                    )
                                    offset = clampOffset(proposed, scale: scale, in: geo.size)
                                }
                                .onEnded { _ in
                                    guard scale > 1.01 else {
                                        offset = .zero
                                        lastOffset = .zero
                                        return
                                    }
                                    lastOffset = offset
                                },
                            including: scale > 1.01 ? .all : .none
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                if scale > 1.2 {
                                    scale = 1
                                    lastScale = 1
                                    offset = .zero
                                    lastOffset = .zero
                                } else {
                                    scale = 2.2
                                    lastScale = 2.2
                                }
                            }
                        }
                } else if failed {
                    Text("图片加载失败").foregroundStyle(.white.opacity(0.75))
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: isActive ? "\(url.absoluteString)#\(maxPx)" : nil) {
                guard isActive, maxPx > 0 else { return }
                failed = false
                if let loaded = await PostImageStore.shared.loadDisplayImage(url, maxPixels: maxPx) {
                    guard !Task.isCancelled else { return }
                    info = loaded
                    onLoaded(loaded)
                } else if !Task.isCancelled {
                    failed = true
                }
            }
            .onChange(of: isActive) { _, active in
                if !active {
                    info = nil
                    scale = 1
                    lastScale = 1
                    offset = .zero
                    lastOffset = .zero
                }
            }
        }
    }
}
