import SwiftUI

struct Avatar: View {
    let url: URL?
    let name: String
    let tint: Color
    var size: CGFloat = 19
    @Environment(\.displayScale) private var scale
    @Environment(\.loadAvatars) private var loadAvatars
    @State private var thumbnail: CGImage?

    var body: some View {
        let activeURL = loadAvatars ? url : nil
        let pixels = Int((size * scale).rounded(.up))
        ZStack {
            if let thumbnail {
                Image(decorative: thumbnail, scale: scale).resizable().scaledToFill()
            } else {
                Circle().fill(tint.opacity(0.14)).overlay {
                    Text(name.prefix(1))
                        .font(.system(size: max(9, size * 0.5), weight: .bold))
                        .foregroundStyle(tint)
                }
            }
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
        .task(id: activeURL.map { "\($0.absoluteString)#\(pixels)" }, priority: .utility) {
            thumbnail = nil
            guard let activeURL, activeURL.pathExtension.lowercased() != "svg" else { return }
            let image = await AvatarStore.shared.image(activeURL, pixels: pixels)
            if !Task.isCancelled { thumbnail = image }
        }
        .onDisappear { thumbnail = nil }
    }
}

actor AvatarStore {
    static let shared = AvatarStore()
    private let loader = MediaLoader(kind: .avatar)
    private init() {}

    func clearMemory() async { await loader.clearMemory() }
    func clear() async { _ = await clearCache() }
    fileprivate func clearCache() async -> Bool { await loader.clear() }

    func image(_ url: URL, pixels: Int) async -> CGImage? {
        await loader.image(url, pixels: max(16, min(256, pixels)))?.image.cgImage
    }

    static func thumbnail(_ data: Data, pixels: Int) -> CGImage? {
        MediaLoader.decode(data, pixels: pixels)?.image.cgImage
    }
}

actor PostImageStore {
    static let shared = PostImageStore()
    private let stickers = MediaLoader(kind: .sticker)
    private let posts = MediaLoader(kind: .post)
    private init() {}

    private func loader(_ url: URL) -> MediaLoader {
        MediaKind.postImage(url) == .sticker ? stickers : posts
    }

    func clearMemory() async {
        await stickers.clearMemory()
        await posts.clearMemory()
    }

    func clear() async {
        await stickers.clear()
        await posts.clear()
    }

    func clear(_ kind: MediaKind) async -> Bool {
        switch kind {
        case .avatar: await AvatarStore.shared.clearCache()
        case .sticker: await stickers.clear()
        case .post: await posts.clear()
        }
    }

    func loadThumbnail(_ url: URL, maxPixels: Int) async -> UIImage? {
        if MediaKind.postImage(url) == .sticker {
            return await loadStickerThumbnail(url, maxPixels: maxPixels, requested: false)
        }
        return await posts.image(url, pixels: maxPixels)?.image
    }

    func loadStickerThumbnail(_ url: URL, maxPixels: Int, requested: Bool = true) async -> UIImage? {
        let conserving = await MainActor.run { PowerPolicy.isConserving }
        return await stickers.stickerThumbnail(url, pixels: maxPixels, conserving: conserving, requested: requested)
    }

    func loadDisplayImage(_ url: URL, maxPixels: Int) async -> LoadedImageInfo? {
        await loader(url).image(url, pixels: maxPixels)
    }

    func originalData(_ url: URL) async -> Data? {
        await loader(url).data(url)
    }

    static func prefetchURL(in urls: [URL], after index: Int, conserving: Bool) -> URL? {
        guard !conserving, urls.indices.contains(index), urls.indices.contains(index + 1),
              urls[index + 1] != urls[index], MediaKind.postImage(urls[index + 1]) == .post else { return nil }
        return urls[index + 1]
    }

    func prefetch(_ url: URL) async {
        guard !Task.isCancelled, await MainActor.run(body: { !PowerPolicy.isConserving }) else { return }
        _ = await posts.data(url)
    }
}
