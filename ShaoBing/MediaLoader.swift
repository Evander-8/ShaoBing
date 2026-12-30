import UIKit
import ImageIO

struct LoadedImageInfo {
    let image: UIImage
    let pixelWidth: Int
    let pixelHeight: Int
    let byteCount: Int

    var summary: String {
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
        return "\(pixelWidth)×\(pixelHeight) · \(sizeText)"
    }
}

actor MediaLoader {
    private final class Decoded {
        let info: LoadedImageInfo
        init(_ info: LoadedImageInfo) { self.info = info }
    }

    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        var subscribers: [UUID: CheckedContinuation<Data?, Never>]
    }

    private let kind: MediaKind
    private let disk: MediaDiskCache
    private let download: @Sendable (URL, Int) async -> Data?
    private let originals = NSCache<NSURL, NSData>()
    private let images = NSCache<NSString, Decoded>()
    private var flights: [URL: Flight] = [:]
    private var generation = 0

    init(kind: MediaKind, disk: MediaDiskCache = .shared,
         download: @escaping @Sendable (URL, Int) async -> Data? = { await MediaDownloader.fetch($0, limit: $1) }) {
        self.kind = kind
        self.disk = disk
        self.download = download
        let megabyte = 1024 * 1024
        switch kind {
        case .avatar:
            originals.totalCostLimit = megabyte
            images.totalCostLimit = 3 * megabyte
            images.countLimit = 120
        case .sticker:
            originals.totalCostLimit = 2 * megabyte
            images.totalCostLimit = 4 * megabyte
            images.countLimit = 64
        case .post:
            originals.totalCostLimit = 16 * megabyte
            images.totalCostLimit = 24 * megabyte
            images.countLimit = 32
        }
        originals.countLimit = 24
    }

    func clearMemory() {
        originals.removeAllObjects()
        images.removeAllObjects()
    }

    @discardableResult func clear() async -> Bool {
        generation += 1
        clearMemory()
        for flight in flights.values {
            flight.task.cancel()
            for subscriber in flight.subscribers.values { subscriber.resume(returning: nil) }
        }
        flights.removeAll()
        return await disk.clear(kind)
    }

    func subscriberCount(for url: URL) -> Int {
        flights[url]?.subscribers.count ?? 0
    }

    private func cancel(_ subscriber: UUID, url: URL) {
        guard let waiter = flights[url]?.subscribers.removeValue(forKey: subscriber) else { return }
        if subscriberCount(for: url) == 0 { flights.removeValue(forKey: url)?.task.cancel() }
        waiter.resume(returning: nil)
    }

    func data(_ url: URL, cacheOnly: Bool = false) async -> Data? {
        guard !Task.isCancelled else { return nil }
        if let hit = originals.object(forKey: url as NSURL) { return hit as Data }
        if cacheOnly { return await disk.read(url, kind: kind) }
        let subscriber = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(returning: nil) }
                if flights[url] != nil {
                    flights[url]?.subscribers[subscriber] = continuation
                    return
                }
                let id = UUID()
                let task = Task {
                    let result = await fetch(url)
                    guard flights[url]?.id == id, let flight = flights.removeValue(forKey: url) else { return }
                    if let result {
                        originals.setObject(result as NSData, forKey: url as NSURL, cost: result.count)
                    }
                    for waiter in flight.subscribers.values { waiter.resume(returning: result) }
                }
                flights[url] = Flight(id: id, task: task, subscribers: [subscriber: continuation])
            }
        } onCancel: {
            Task { await self.cancel(subscriber, url: url) }
        }
    }

    private func fetch(_ url: URL) async -> Data? {
        if let data = await disk.read(url, kind: kind), Self.isImage(data) { return data }
        if kind == .avatar {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return nil }
        }
        guard !Task.isCancelled, let data = await download(url, kind.downloadLimit),
              !Task.isCancelled, data.count <= kind.downloadLimit, Self.isImage(data) else { return nil }
        await disk.write(data, for: url, kind: kind)
        return data
    }

    private static func isImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetStatus(source) == .statusComplete && CGImageSourceGetCount(source) > 0
    }

    func image(_ url: URL, pixels: Int, cacheOnly: Bool = false) async -> LoadedImageInfo? {
        guard !Task.isCancelled else { return nil }
        let edge = max(1, min(2400, pixels))
        let key = "\(url.absoluteString)#\(edge)" as NSString
        if let hit = images.object(forKey: key) { return hit.info }
        let revision = generation
        guard let bytes = await data(url, cacheOnly: cacheOnly), !Task.isCancelled, revision == generation else { return nil }
        // A subscriber resumed before us may already have decoded this size on the actor.
        if let hit = images.object(forKey: key) { return hit.info }
        guard let info = Self.decode(bytes, pixels: edge), let cg = info.image.cgImage else { return nil }
        images.setObject(Decoded(info), forKey: key, cost: cg.bytesPerRow * cg.height)
        return info
    }

    func stickerThumbnail(_ url: URL, pixels: Int, conserving: Bool, requested: Bool) async -> UIImage? {
        if conserving {
            if let hit = await image(url, pixels: pixels, cacheOnly: true) { return hit.image }
            guard requested else { return nil }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return nil }
        }
        return await image(url, pixels: pixels)?.image
    }

    static func decode(_ data: Data, pixels: Int) -> LoadedImageInfo? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return LoadedImageInfo(image: UIImage(cgImage: cg),
                               pixelWidth: props?[kCGImagePropertyPixelWidth] as? Int ?? cg.width,
                               pixelHeight: props?[kCGImagePropertyPixelHeight] as? Int ?? cg.height,
                               byteCount: data.count)
    }
}
