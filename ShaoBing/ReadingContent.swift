import SwiftUI

struct ContentBlockView: View {
    let block: ContentBlock
    let onTapImage: (URL) -> Void

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(text)
                .font(level <= 2 ? .title3.bold() : .headline)
                .padding(.top, 4)
        case .paragraph(let attr):
            Text(attr)
                .font(.callout)
                .lineSpacing(5)
                .tint(Color.unreadDot)
                .textSelection(.enabled)
        case .quote(let attr):
            Text(attr)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
                .padding(.leading, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.pillTrack.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.biscuit.opacity(0.6)).frame(width: 3)
                }
        case .code(let code):
            CodeBlockView(code: code)
        case .image(let url, let alt):
            InlinePostImage(url: url, alt: alt) {
                onTapImage(url)
            }
            .id(url)
        }
    }
}

private struct CodeBlockView: View {
    let code: String
    @State private var copied = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 12)
                    .padding(.trailing, 42)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                UIPasteboard.general.string = code
                copied = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(copied ? Color.green : Color.secondary)
                    .frame(width: 30, height: 30)
                    .background(Color.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.borderless)
            .padding(6)
            .accessibilityLabel(copied ? "已复制代码" : "复制代码")
        }
        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct InlinePostImage: View {
    let url: URL
    let alt: String
    let onTap: () -> Void
    @Environment(\.displayScale) private var scale
    @Environment(\.conservePower) private var conservePower
    @Environment(\.autoLoadPostImages) private var autoLoadPostImages
    @State private var image: UIImage?
    @State private var failed = false
    @State private var requestedManually = false
    @State private var retryID = 0

    private var isSticker: Bool {
        url.path.lowercased().contains("/sticker_pack/")
    }

    private var shouldLoad: Bool {
        isSticker || requestedManually || autoLoadPostImages
    }

    var body: some View {
        if isSticker {
            stickerView
        } else {
            regularImageView
        }
    }

    private var stickerView: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 64, maxHeight: 64, alignment: .leading)
            } else if failed {
                Text(alt.isEmpty ? "[表情]" : alt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 48, height: 48)
            }
        }
        .accessibilityLabel(alt.isEmpty ? "表情" : alt)
        .task(id: "\(url.absoluteString)#\(conservePower)#\(retryID)") {
            guard image == nil else { return }
            failed = false
            let maxPx = max(128, Int((64 * scale).rounded(.up)))
            if let loaded = await PostImageStore.shared.loadThumbnail(url, maxPixels: maxPx) {
                if !Task.isCancelled { image = loaded }
            } else if !Task.isCancelled {
                failed = true
            }
        }
    }

    private var regularImageView: some View {
        Button {
            if image != nil {
                onTap()
            } else if !shouldLoad || failed {
                failed = false
                requestedManually = true
                retryID += 1
            }
        } label: {
            ZStack(alignment: .bottomTrailing) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 380)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.pillTrack)
                        .frame(maxWidth: .infinity)
                        .frame(height: 150)
                        .overlay {
                            if failed {
                                VStack(spacing: 6) {
                                    Image(systemName: "photo")
                                        .font(.title3)
                                        .foregroundStyle(.secondary)
                                    Text(alt.isEmpty ? "图片加载失败，点击重试" : alt)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            } else if !shouldLoad {
                                VStack(spacing: 6) {
                                    Image(systemName: "photo.badge.arrow.down")
                                        .font(.title3)
                                        .foregroundStyle(.secondary)
                                    Text(alt.isEmpty ? "点击加载图片" : "\(alt)（点击加载）")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                }
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if shouldLoad && !failed {
                                ProgressView()
                                    .padding(10)
                            }
                        }
                }
            }
        }
        .buttonStyle(.borderless)
        .task(id: shouldLoad ? "\(url.absoluteString)#\(retryID)" : nil) {
            guard shouldLoad, image == nil else { return }
            failed = false
            let screenWidth = activeScreenBounds.width
            let maxPx = Int((screenWidth * scale).rounded(.up))
            if let loaded = await PostImageStore.shared.loadThumbnail(url, maxPixels: max(600, maxPx)) {
                if !Task.isCancelled { image = loaded }
            } else if !Task.isCancelled {
                failed = true
            }
        }
        .onDisappear {
            if conservePower { image = nil }
        }
    }
}
