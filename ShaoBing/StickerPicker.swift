import SwiftUI

enum StickerScope: String, CaseIterable, Identifiable {
    case recent
    case system
    case mine

    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "最近"
        case .system: "社区"
        case .mine: "我的"
        }
    }
}

struct StickerItem: Identifiable, Hashable {
    let id: String
    let title: String
    let url: URL
    let markdown: String

    var isVideo: Bool {
        url.pathExtension.lowercased() == "webm"
    }
}

struct StickerPage {
    let items: [StickerItem]
    let more: Bool
}

enum StickerService {
    static func load(forumID: Int, scope: StickerScope, query: String, page: Int) async throws -> StickerPage {
        var components = URLComponents(url: Community.url("/sticker_pack_picker"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "forum_id", value: String(max(1, forumID))),
            URLQueryItem(name: "scope", value: scope.rawValue),
            URLQueryItem(name: "q", value: query.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "p", value: String(max(1, page)))
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        let (data, _) = try await Community.loadHTML(url)
        struct RawItem: Decodable {
            let id: String
            let title: String
            let url: String
            let markdown: String
        }
        struct RawResponse: Decodable {
            let items: [RawItem]
            let more: Bool?
        }
        let decoded = try NativeHTML.decodeJSON(RawResponse.self, from: data)
        let mapped = decoded.items.compactMap { raw -> StickerItem? in
            guard let imgURL = URL(string: raw.url), imgURL.scheme?.lowercased() == "https" else { return nil }
            return StickerItem(id: raw.id, title: raw.title, url: imgURL, markdown: raw.markdown)
        }
        return StickerPage(items: mapped, more: decoded.more ?? false)
    }

    static func resolve(forumID: Int, ids: [String]) async throws -> [String: StickerItem] {
        let unique = Array(Set(ids.filter { !$0.isEmpty })).prefix(50)
        guard !unique.isEmpty else { return [:] }
        var components = URLComponents(url: Community.url("/sticker_pack_picker"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "forum_id", value: String(max(1, forumID))),
            URLQueryItem(name: "ids", value: unique.joined(separator: ","))
        ]
        guard let url = components?.url else { return [:] }
        let (data, _) = try await Community.loadHTML(url)
        struct RawItem: Decodable {
            let id: String
            let title: String
            let url: String
            let markdown: String
        }
        struct RawResponse: Decodable {
            let items: [RawItem]
        }
        let decoded = try NativeHTML.decodeJSON(RawResponse.self, from: data)
        var result: [String: StickerItem] = [:]
        for raw in decoded.items {
            guard let imgURL = URL(string: raw.url), imgURL.scheme?.lowercased() == "https" else { continue }
            result[raw.id] = StickerItem(id: raw.id, title: raw.title, url: imgURL, markdown: raw.markdown)
        }
        return result
    }
}

struct StickerPickerSheet: View {
    let forumID: Int
    let onSelect: (StickerItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var scope: StickerScope = .system
    @State private var searchText = ""
    @State private var appliedQuery = ""
    @State private var items: [StickerItem] = []
    @State private var page = 1
    @State private var hasMore = false
    @State private var loading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("分类", selection: $scope) {
                    ForEach(StickerScope.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("搜索表情名称", text: $searchText)
                        .submitLabel(.search)
                        .onSubmit {
                            appliedQuery = searchText
                            Task { await load(reset: true) }
                        }
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                            appliedQuery = ""
                            Task { await load(reset: true) }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 14)

                ScrollView {
                    if let errorMessage, items.isEmpty {
                        ContentUnavailableView {
                            Label("表情包加载失败", systemImage: "face.smiling")
                        } description: {
                            Text(errorMessage)
                        } actions: {
                            Button("重试") { Task { await load(reset: true) } }
                                .buttonStyle(.bordered)
                        }
                        .padding(.top, 24)
                    } else if items.isEmpty && !loading {
                        ContentUnavailableView(
                            scope == .mine ? "暂无自定义表情" : (scope == .recent ? "暂无最近使用" : "未找到表情"),
                            systemImage: "face.smiling"
                        )
                        .padding(.top, 24)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 10)], spacing: 10) {
                            ForEach(items) { sticker in
                                Button {
                                    onSelect(sticker)
                                    dismiss()
                                } label: {
                                    StickerThumb(item: sticker)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(sticker.title)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)

                        if loading {
                            ProgressView().padding(.vertical, 12)
                        } else if hasMore {
                            Button("加载更多") {
                                Task { await load(reset: false) }
                            }
                            .buttonStyle(.bordered)
                            .padding(.bottom, 16)
                        }
                    }
                }
            }
            .padding(.top, 8)
            .background(Color.paper)
            .navigationTitle("表情包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: scope) {
                await load(reset: true)
            }
            .tint(.biscuit)
        }
    }

    @MainActor private func load(reset: Bool) async {
        let targetPage = reset ? 1 : page + 1
        let targetScope = scope
        let targetQuery = appliedQuery
        loading = true
        if reset { errorMessage = nil }
        defer { loading = false }
        do {
            let result = try await StickerService.load(forumID: forumID, scope: targetScope, query: targetQuery, page: targetPage)
            guard !Task.isCancelled, scope == targetScope, appliedQuery == targetQuery else { return }
            if reset {
                items = result.items
            } else {
                let existing = Set(items.map(\.id))
                items.append(contentsOf: result.items.filter { !existing.contains($0.id) })
            }
            page = targetPage
            hasMore = result.more
            errorMessage = nil
        } catch {
            guard !Task.isCancelled, scope == targetScope else { return }
            if reset { items = [] }
            errorMessage = error.localizedDescription
        }
    }
}

private struct StickerThumb: View {
    let item: StickerItem
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                if item.isVideo {
                    Image(systemName: "play.rectangle.fill")
                        .foregroundStyle(.secondary)
                } else if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
            .frame(width: 58, height: 58)
            Text(item.title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .task(id: item.url) {
            guard !item.isVideo else { return }
            image = await PostImageStore.shared.loadStickerThumbnail(item.url, maxPixels: 128)
        }
    }
}

struct PreviewFlow: Layout {
    var spacing: CGFloat = 4
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil))
            let isFullWidth = size.width >= maxWidth * 0.9
            if isFullWidth || (x > 0 && x + spacing + size.width > maxWidth) {
                if x > 0 {
                    y += rowHeight + rowSpacing
                }
                x = 0
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            if isFullWidth {
                y += rowHeight + rowSpacing
                x = 0
                rowHeight = 0
            } else {
                x += (x > 0 ? spacing : 0) + size.width
            }
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let isFullWidth = size.width >= bounds.width * 0.9
            if isFullWidth || (x > bounds.minX && x + spacing + size.width > bounds.maxX) {
                if x > bounds.minX {
                    y += rowHeight + rowSpacing
                }
                x = bounds.minX
                rowHeight = 0
            }
            let drawY = y + max(0, (rowHeight - size.height) / 2)
            subview.place(at: CGPoint(x: x, y: drawY), proposal: ProposedViewSize(width: bounds.width, height: size.height))
            rowHeight = max(rowHeight, size.height)
            if isFullWidth {
                y += rowHeight + rowSpacing
                x = bounds.minX
                rowHeight = 0
            } else {
                x += spacing + size.width
            }
        }
    }
}

struct PreviewStickerView: View {
    let item: StickerItem
    @State private var image: UIImage?

    var body: some View {
        Group {
            if item.isVideo {
                Label(item.title, systemImage: "play.rectangle.fill")
                    .font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 8))
            } else if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 44, height: 44)
            } else {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 44, height: 44)
            }
        }
        .accessibilityLabel(item.title)
        .task(id: item.url) {
            guard !item.isVideo else { return }
            image = await PostImageStore.shared.loadStickerThumbnail(item.url, maxPixels: 128)
        }
    }
}

struct PreviewImageView: View {
    let url: URL
    let alt: String
    var initialImage: UIImage? = nil
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        let display = image ?? initialImage
        Group {
            if let display {
                Image(uiImage: display)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 240, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if failed {
                Label(alt.isEmpty ? "图片预览失败" : alt, systemImage: "photo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(alt.isEmpty ? "正在加载图片…" : alt)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .task(id: url) {
            guard initialImage == nil else { return }
            if let loaded = await PostImageStore.shared.loadDisplayImage(url, maxPixels: 1000)?.image {
                image = loaded
                return
            }
            if !Task.isCancelled { failed = true }
        }
    }
}
