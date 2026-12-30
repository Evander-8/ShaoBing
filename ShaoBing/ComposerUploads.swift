import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

enum ComposerQuality: String, CaseIterable {
    case compact = "省流量", standard = "标准", high = "高清", original = "原图"

    var compression: (pixels: Int, quality: CGFloat)? {
        switch self {
        case .compact: (1280, 0.65)
        case .standard: (2048, 0.82)
        case .high: (4096, 0.93)
        case .original: nil
        }
    }
}

struct ComposerPhoto {
    let data: Data
    let mime: String
    let ext: String
    let preview: UIImage
    let original: Bool

    enum Failure: LocalizedError {
        case invalid, dimensions, tooLarge(Int)

        var errorDescription: String? {
            switch self {
            case .invalid: "图片损坏或格式不支持，请重新选择"
            case .dimensions: "图片长边需在 16384 像素以内，总像素不能超过 1 亿"
            case .tooLarge(let mb): "图片超过 \(mb) MB，请降低画质或更换图片"
            }
        }
    }

    static func validate(width: Int, height: Int, bytes: Int, maxMB: Int) throws {
        guard (1...16384).contains(width), (1...16384).contains(height), width * height <= 100_000_000 else {
            throw Failure.dimensions
        }
        guard bytes > 0 else { throw Failure.invalid }
        guard maxMB > 0, (bytes - 1) / 1_048_576 < maxMB else { throw Failure.tooLarge(maxMB) }
    }

    static func prepare(_ data: Data, quality: ComposerQuality, maxMB: Int) throws -> Self {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String),
              type.conforms(to: .image), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { throw Failure.invalid }
        let compression = CGImageSourceGetCount(source) == 1 ? quality.compression : nil
        try validate(width: width, height: height, bytes: data.count, maxMB: compression == nil ? maxMB : Int.max)
        let output: Data
        let format: UTType
        if let compression {
            guard let cg = AvatarStore.thumbnail(data, pixels: min(max(width, height), compression.pixels)),
                  let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: compression.quality) else { throw Failure.invalid }
            output = jpeg
            format = .jpeg
        } else {
            output = data
            format = type
        }
        try validate(width: width, height: height, bytes: output.count, maxMB: maxMB)
        guard let thumbnail = AvatarStore.thumbnail(output, pixels: 1000),
              let mime = format.preferredMIMEType, let ext = format.preferredFilenameExtension else { throw Failure.invalid }
        return Self(data: output, mime: mime, ext: ext, preview: UIImage(cgImage: thumbnail), original: compression == nil)
    }

    func upload(config: TopicComposerConfig, prefix: String) async throws -> UploadedAttachmentResult {
        try await TopicComposerService.uploadAttachment(config: config, data: data, filename: "\(prefix)-\(UUID().uuidString).\(ext)", mimeType: mime, original: original)
    }
}

enum ComposerPhotoSource {
    case picker(PhotosPickerItem)
    case data(Data)
    case paste(NSItemProvider)

    func prepare(quality: ComposerQuality, maxMB: Int) async throws -> ComposerPhoto {
        let bytes: Data
        switch self {
        case .picker(let item):
            guard let data = try await item.loadTransferable(type: Data.self) else { throw ComposerPhoto.Failure.invalid }
            bytes = data
        case .data(let data): bytes = data
        case .paste(let provider):
            guard let type = provider.registeredContentTypes.first(where: { $0.conforms(to: .image) }) else { throw ComposerPhoto.Failure.invalid }
            bytes = try await withCheckedThrowingContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                    if let data { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? ComposerPhoto.Failure.invalid) }
                }
            }
        }
        try Task.checkCancellation()
        return try ComposerPhoto.prepare(bytes, quality: quality, maxMB: maxMB)
    }
}

@MainActor @Observable final class ComposerUploads {
    struct Item: Identifiable {
        let id = UUID()
        let batch: UUID
        let number: Int
        var source: ComposerPhotoSource?
        var status = "等待上传"
        var thumbnail: UIImage?
        var error: String?
        var markdown: String?
    }

    private var items: [Item] = []
    private var activeIDs: Set<UUID> = []
    private(set) var previews: [String: UIImage] = [:]
    private(set) var completed = 0
    var total: Int { activeIDs.count }
    var activeItems: [Item] { items.filter { activeIDs.contains($0.id) } }
    var failures: [Item] { items.filter { $0.error != nil } }

    func enqueue(_ sources: [ComposerPhotoSource]) -> [UUID] {
        let batch = UUID()
        let added = sources.enumerated().map { Item(batch: batch, number: $0.offset + 1, source: $0.element) }
        items.append(contentsOf: added)
        return added.map(\.id)
    }

    func dismiss(_ id: UUID) {
        items.removeAll { $0.id == id && $0.error != nil }
        discardFinishedBatches()
    }

    private func discardFinishedBatches() {
        let pending = Set(items.filter { $0.source != nil }.map(\.batch))
        items.removeAll { !pending.contains($0.batch) }
    }

    func run(_ ids: [UUID], quality: ComposerQuality, maxMB: Int,
             send: (ComposerPhoto) async throws -> UploadedAttachmentResult,
             insert: (String, String?, String?) -> Void) async {
        completed = 0
        activeIDs = Set(ids)
        defer { discardFinishedBatches() }
        for id in ids {
            guard let index = items.firstIndex(where: { $0.id == id }), let source = items[index].source else { continue }
            let batch = items[index].batch
            items[index].error = nil
            items[index].status = "读取中"
            do {
                let photo = try await source.prepare(quality: quality, maxMB: maxMB)
                items[index].thumbnail = photo.preview
                items[index].status = "上传中"
                let result = try await send(photo)
                if !result.url.isEmpty, let url = URL(string: result.url, relativeTo: Community.home)?.absoluteURL {
                    previews[url.absoluteString] = photo.preview
                }
                if let image = ComposerMarkdown(result.markdown).images.first {
                    previews[image.url.absoluteString] = photo.preview
                }
                let previous = items[..<index].last { $0.batch == batch && $0.markdown != nil }
                let next = items[(index + 1)...].first { $0.batch == batch && $0.markdown != nil }
                insert(result.markdown, previous?.markdown, next?.markdown)
                items[index].markdown = result.markdown
                items[index].status = "已上传"
                items[index].source = nil
            } catch {
                items[index].error = Community.friendlyError(error)
                items[index].status = "上传失败"
            }
            completed += 1
        }
    }
}

enum PhotoUploadHelper {
    static func upload(items: [PhotosPickerItem], config: TopicComposerConfig, prefix: String, original: Bool) async throws -> (markdowns: [String], previews: [String: UIImage], count: Int) {
        var markdowns: [String] = []
        var previews: [String: UIImage] = [:]
        for item in items {
            let photo = try await ComposerPhotoSource.picker(item).prepare(quality: original ? .original : .standard, maxMB: config.maxUploadMB)
            let result = try await photo.upload(config: config, prefix: prefix)
            if !result.url.isEmpty, let resolved = URL(string: result.url, relativeTo: Community.home)?.absoluteURL {
                previews[result.url] = photo.preview
                previews[resolved.absoluteString] = photo.preview
            }
            if let image = ComposerMarkdown(result.markdown).images.first { previews[image.alt] = photo.preview }
            markdowns.append(result.markdown)
        }
        return (markdowns, previews, markdowns.count)
    }
}
