import SwiftUI

struct ReplyPreviewView: View {
    let text: String
    let forumID: Int
    @Binding var knownStickers: [String: StickerItem]
    let localImages: [String: UIImage]
    let remove: (NSRange) -> Void
    @State private var pendingRemoval: ComposerMarkdown.Photo?
    @State private var viewer: ImageViewerState?

    var body: some View {
        let document = ComposerMarkdown(text)
        let missing = document.stickerIDs.filter { knownStickers[$0] == nil }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if document.blocks.isEmpty {
                    Text("暂无预览内容").foregroundStyle(.tertiary)
                }
                ForEach(document.blocks.indices, id: \.self) { index in
                    block(document.blocks[index])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .fullScreenCover(item: $viewer) { state in
            FullscreenImageViewer(urls: state.urls, initialIndex: state.index, previews: localImages)
        }
        .alert("从正文中移除图片？", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }), presenting: pendingRemoval) { target in
            Button("移除图片", role: .destructive) {
                if document.images.contains(where: { $0.range == target.range && $0.url == target.url }) { remove(target.range) }
            }
            Button("取消", role: .cancel) {}
        }
        .task(id: "\(forumID)-" + missing.joined(separator: ",")) {
            guard !missing.isEmpty, let resolved = try? await StickerService.resolve(forumID: forumID, ids: missing), !Task.isCancelled else { return }
            knownStickers.merge(resolved) { current, _ in current }
        }
    }

    @ViewBuilder private func block(_ block: ComposerMarkdown.Block) -> some View {
        switch block.kind {
        case .paragraph:
            inline(block.cells[0])
        case .heading(let level):
            inline(block.cells[0])
                .font(level == 1 ? .title : level == 2 ? .title2 : level == 3 ? .title3 : .headline)
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
        case .quote:
            inline(block.cells[0])
                .foregroundStyle(.secondary)
                .padding(.vertical, 5).padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(Color.biscuit).frame(width: 3) }
        case .list(let marker):
            HStack(alignment: .top, spacing: 8) {
                Text(marker).foregroundStyle(.secondary).monospacedDigit()
                inline(block.cells[0])
            }
        case .code:
            if case .code(let value) = block.cells[0].first {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(verbatim: value).font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled).padding(12)
                }
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
            }
        case .table:
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 1, verticalSpacing: 1) {
                    ForEach(0..<(block.cells.count / block.columns), id: \.self) { row in
                        GridRow {
                            ForEach(0..<block.columns, id: \.self) { column in
                                inline(block.cells[row * block.columns + column])
                                    .fontWeight(row == 0 ? .semibold : .regular)
                                    .frame(width: 136, alignment: .leading)
                                    .padding(8)
                            }
                        }
                        .background(row == 0 ? Color.biscuit.opacity(0.14) : Color(uiColor: .tertiarySystemFill))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        case .divider:
            Divider().padding(.vertical, 5)
        }
    }

    private func inline(_ parts: [ComposerMarkdown.Inline]) -> some View {
        PreviewFlow(spacing: 3, rowSpacing: 4) {
            ForEach(parts.indices, id: \.self) { index in
                switch parts[index] {
                case .text(let raw):
                    if let attr = try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                        Text(attr)
                    } else { Text(verbatim: raw) }
                case .code(let raw):
                    Text(verbatim: raw).monospaced().padding(.horizontal, 3)
                        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 4))
                case .sticker(let id):
                    if let sticker = knownStickers[id] {
                        PreviewStickerView(item: sticker).id(sticker.url)
                    } else { Text("[表情:\(id)]").font(.footnote).foregroundStyle(.secondary) }
                case .image(let photo):
                    image(photo)
                }
            }
        }
    }

    private func image(_ photo: ComposerMarkdown.Photo) -> some View {
        let url = photo.url
        let cached = localImages[url.absoluteString] ?? localImages[url.path] ?? localImages[photo.alt]
        return ZStack(alignment: .topTrailing) {
            Button {
                let images = ComposerMarkdown(text).images
                viewer = ImageViewerState(urls: images.map(\.url), index: images.firstIndex { $0.id == photo.id } ?? 0)
            } label: {
                PreviewImageView(url: url, alt: photo.alt, initialImage: cached).id(url)
            }
            .accessibilityLabel("放大图片")
            Button { pendingRemoval = photo } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2).symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.62))
                    .frame(width: 42, height: 42).contentShape(Rectangle())
            }
            .accessibilityLabel("移除图片")
        }
        .buttonStyle(.plain)
    }
}
