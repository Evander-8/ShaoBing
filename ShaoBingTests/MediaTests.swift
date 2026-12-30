import XCTest
import UIKit
@testable import ShaoBing

final class MediaTests: XCTestCase {
    private let url = URL(string: "https://example.invalid/image.png")!
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    private func png() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 320, height: 160), format: format).pngData { context in
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 320, height: 160))
        }
    }

    func testRejectsTooLargeHeaderAndStopsBeforeAppendingExcessBytes() {
        var buffer = MediaDownloadBuffer(limit: 4)
        XCTAssertFalse(buffer.accepts(status: 200, length: 5))
        XCTAssertFalse(buffer.accepts(status: 404, length: 1))
        XCTAssertTrue(buffer.accepts(status: 200, length: -1))
        XCTAssertTrue(buffer.append(Data([1, 2])))
        XCTAssertTrue(buffer.append(Data([3, 4])))
        XCTAssertFalse(buffer.append(Data([5])))
        XCTAssertEqual(buffer.data, Data([1, 2, 3, 4]))
    }

    func testCancellingOnlyLastSubscriberStopsTransfer() async throws {
        let started = expectation(description: "一次下载")
        let stopped = expectation(description: "最后一次取消中断下载")
        let loader = MediaLoader(kind: .post, disk: MediaDiskCache(root: root)) { _, _ in
            started.fulfill()
            do { try await Task.sleep(for: .seconds(10)) }
            catch { stopped.fulfill() }
            return nil
        }
        let first = Task { await loader.data(url) }
        await fulfillment(of: [started], timeout: 2)
        let second = Task { await loader.image(url, pixels: 128) }
        defer { first.cancel(); second.cancel() }
        let deadline = ContinuousClock.now + .seconds(2)
        while await loader.subscriberCount(for: url) != 2 {
            guard ContinuousClock.now < deadline else { return XCTFail("请求没有合并") }
            try await Task.sleep(for: .milliseconds(5))
        }
        first.cancel()
        let cancelled = await first.value
        XCTAssertNil(cancelled)
        let remaining = await loader.subscriberCount(for: url)
        XCTAssertEqual(remaining, 1)
        second.cancel()
        await fulfillment(of: [stopped], timeout: 2)
        let result = await second.value
        XCTAssertNil(result)
    }

    func testOneDecodePerSizeAndMemoryWarningKeepsDiskData() async throws {
        let bytes = png()
        let disk = MediaDiskCache(root: root)
        let started = expectation(description: "同一张图只下载一次")
        started.assertForOverFulfill = true
        let loader = MediaLoader(kind: .post, disk: disk) { _, _ in
            started.fulfill()
            return bytes
        }
        async let a = loader.image(url, pixels: 80)
        async let b = loader.image(url, pixels: 80)
        let pair = await (a, b)
        let info = try XCTUnwrap(pair.0)
        XCTAssertTrue(info.image === pair.1?.image)
        XCTAssertEqual(info.image.cgImage?.width, 80)
        XCTAssertEqual(info.image.cgImage?.height, 40)
        XCTAssertEqual(info.pixelWidth, 320)
        XCTAssertEqual(info.pixelHeight, 160)
        XCTAssertEqual(info.byteCount, bytes.count)
        let small = await loader.image(url, pixels: 32)
        XCTAssertEqual(small?.image.cgImage?.width, 32)
        await loader.clearMemory()
        let reloaded = await loader.image(url, pixels: 80)
        XCTAssertNotNil(reloaded)
        XCTAssertFalse(info.image === reloaded?.image)
        let saved = await disk.read(url, kind: .post)
        XCTAssertEqual(saved, bytes)
        await fulfillment(of: [started], timeout: 1)
    }

    func testCategoryLimitsAndClearAreIndependent() async {
        let disk = MediaDiskCache(root: root, limits: [.avatar: 6, .sticker: 8, .post: 10])
        for kind in MediaKind.allCases {
            await disk.write(Data([1, 2, 3, 4]), for: url, kind: kind)
        }
        let newer = url.appendingPathComponent("new")
        await disk.write(Data([5, 6, 7]), for: newer, kind: .avatar)
        let old = await disk.read(url, kind: .avatar)
        let retained = await disk.read(newer, kind: .avatar)
        XCTAssertNil(old)
        XCTAssertEqual(retained, Data([5, 6, 7]))
        await disk.clear(.sticker)
        let usage = await disk.usage()
        XCTAssertEqual(usage[.avatar], 3)
        XCTAssertEqual(usage[.sticker], 0)
        XCTAssertEqual(usage[.post], 4)
        let reopened = await MediaDiskCache(root: root).usage()
        XCTAssertEqual(usage, reopened)
    }

    func testDiskHitsDoNotRewriteModificationDate() async throws {
        let disk = MediaDiskCache(root: root)
        await disk.write(Data([42]), for: url, kind: .post)
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        let file = try XCTUnwrap((files?.allObjects as? [URL])?.first { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true })
        let date = Date(timeIntervalSince1970: 1000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let hit = await disk.read(url, kind: .post)
        XCTAssertEqual(hit, Data([42]))
        let modified = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        XCTAssertEqual(modified, date)
    }

    func testPowerSavingStickerThumbnailsOnlyReadCache() async {
        let sticker = URL(string: "https://example.invalid/STICKER_PACK/1.png")!
        XCTAssertEqual(MediaKind.postImage(sticker), .sticker)
        XCTAssertEqual(MediaKind.postImage(url), .post)
        let disk = MediaDiskCache(root: root)
        let loader = MediaLoader(kind: .sticker, disk: disk) { _, _ in
            XCTFail("省电模式的自动表情缩略图不应发起下载")
            return nil
        }
        let miss = await loader.stickerThumbnail(sticker, pixels: 64, conserving: true, requested: false)
        XCTAssertNil(miss)
        await disk.write(png(), for: sticker, kind: .sticker)
        let hit = await loader.stickerThumbnail(sticker, pixels: 64, conserving: true, requested: false)
        XCTAssertEqual(hit?.cgImage?.width, 64)
    }

    func testExplicitStickerRequestFallsBackToDownloadAfterCacheMiss() async {
        let bytes = png()
        let loader = MediaLoader(kind: .sticker, disk: MediaDiskCache(root: root)) { _, _ in bytes }
        let loaded = await loader.stickerThumbnail(url, pixels: 64, conserving: true, requested: true)
        XCTAssertEqual(loaded?.cgImage?.width, 64)
    }

    func testReopenedCacheCountsOverwritesAndExternallyPurgedFiles() async throws {
        let disk = MediaDiskCache(root: root)
        await disk.write(Data([1, 2, 3]), for: url, kind: .post)
        let reopened = MediaDiskCache(root: root)
        await reopened.write(Data([4, 5]), for: url, kind: .post)
        let totals = await reopened.usage()
        XCTAssertEqual(totals[.post], 2)
        try FileManager.default.removeItem(at: root.appendingPathComponent(MediaKind.post.rawValue))
        let refreshed = await reopened.usage()
        XCTAssertEqual(refreshed[.post], 0)
    }

    func testPrefetchPicksAtMostOneNeighbourAndHonorsPowerSaving() {
        let urls = [url, url.appendingPathComponent("2"), url.appendingPathComponent("3")]
        XCTAssertNil(PostImageStore.prefetchURL(in: urls, after: 0, conserving: true))
        XCTAssertNil(PostImageStore.prefetchURL(in: urls, after: 2, conserving: false))
        XCTAssertNil(PostImageStore.prefetchURL(in: [], after: 0, conserving: false))
        XCTAssertEqual(PostImageStore.prefetchURL(in: urls, after: 0, conserving: false), urls[1])
    }
}
