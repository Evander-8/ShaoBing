import XCTest
import UIKit
@testable import ShaoBing

final class ComposerTests: XCTestCase {
    func testBlocksAndMediaKeepUTF16SourceRanges() throws {
        let source = "## 标题\r\n> 引用 [表情:12]\r\n- 一\r\n2. 二\r\n---\r\n| 甲 | 乙 |\r\n| :--- | ---: |\r\n| `a|b` | 👩🏽‍💻![图](/x(a).jpg \"说明\")[表情:3] |"
        let doc = ComposerMarkdown(source)
        XCTAssertEqual(doc.blocks.map(\.kind), [.heading(2), .quote, .list("•"), .list("2."), .divider, .table])
        XCTAssertEqual(doc.blocks.last?.columns, 2)
        XCTAssertEqual(doc.blocks.last?.cells.count, 4)
        XCTAssertEqual(doc.stickerIDs, ["12", "3"])
        let photo = try XCTUnwrap(doc.images.first)
        XCTAssertEqual(photo.url.path, "/x(a).jpg")
        XCTAssertEqual((source as NSString).substring(with: photo.range), "![图](/x(a).jpg \"说明\")")
        XCTAssertTrue((source as NSString).replacingCharacters(in: photo.range, with: "").hasSuffix("👩🏽‍💻[表情:3] |"))
    }

    func testCodeAndEscapesNeverCreateAttachments() {
        let source = #"""
        `` `![x](/inline)` [表情:1] `` [表情:2]
        ````swift
        ```
        ![x](/block)[表情:3]
        ````
        \![x](/escaped) \[表情:4] ![yes](/show)
        ~~~
        [表情:5] ![x](/unfinished)
        """#
        let doc = ComposerMarkdown(source)
        XCTAssertEqual(doc.images.map(\.alt), ["yes"])
        XCTAssertEqual(doc.stickerIDs, ["2"])
        XCTAssertEqual(doc.blocks.map(\.kind), [.paragraph, .code, .paragraph, .code])
    }

    func testCodeAcrossLinesAndCodeFormattingWithBackticks() {
        let inline = ComposerFormat.code.insertion(for: "`[表情:7]`", atLineStart: true)
        let block = ComposerFormat.block.insertion(for: "```\n![x](/inside)", atLineStart: true)
        let doc = ComposerMarkdown("`start\n![x](/hidden)` \(inline.replacement)\n\(block.replacement)[表情:9]")
        XCTAssertEqual(doc.stickerIDs, ["9"])
        XCTAssertTrue(doc.images.isEmpty)
        XCTAssertEqual((inline.replacement as NSString).substring(with: inline.selection), "`[表情:7]`")
    }

    func testSameLineTripleTicksAndIndentedCode() {
        let doc = ComposerMarkdown("```![x](/hidden)``` [表情:6]\n\n    [表情:1] ![x](/code)\n\t![x](/indented)\n![real](/ok)")
        XCTAssertEqual(doc.images.map(\.alt), ["real"])
        XCTAssertEqual(doc.stickerIDs, ["6"])
        XCTAssertEqual(doc.blocks.map(\.kind), [.paragraph, .code, .paragraph])
    }

    func testMovingImagesOnlyRotatesRealMarkdownTokens() throws {
        let source = "🥯![A](/a) 中间 `![x](/code)` ![B](/b)\n![A](/a) 尾"
        let edit = try XCTUnwrap(ComposerMarkdown(source).moveImage(from: 2, to: 0))
        let moved = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        XCTAssertEqual(moved, "🥯![A](/a) 中间 `![x](/code)` ![A](/a)\n![B](/b) 尾")
        let inverse = try XCTUnwrap(ComposerMarkdown(moved).moveImage(from: 0, to: 2))
        XCTAssertEqual((moved as NSString).replacingCharacters(in: inverse.range, with: inverse.replacement), source)
        XCTAssertNil(ComposerMarkdown(source).moveImage(from: -1, to: 0))
    }

    @MainActor func testRemovingImageIsUndoableAndRedoable() throws {
        let view = ComposerTextView()
        let input = ComposerInput()
        input.view = view
        let source = "汉字🥯![图](/a)尾"
        view.text = source
        view.undoManager?.beginUndoGrouping()
        input.replace(try XCTUnwrap(ComposerMarkdown(source).images.first?.range), with: "")
        view.undoManager?.endUndoGrouping()
        XCTAssertEqual(view.text, "汉字🥯尾")
        input.undo(redo: false)
        XCTAssertEqual(view.text, source)
        input.undo(redo: true)
        XCTAssertEqual(view.text, "汉字🥯尾")
    }

    @MainActor func testRetryInsertsBeforeNextImageAfterTextChanges() {
        let view = ComposerTextView()
        let input = ComposerInput()
        input.view = view
        view.text = "前🥯\n![](/a)\n正文\n![](/c)\n尾"
        input.insertPhoto("![](/b)", previous: "![](/a)", next: "![](/c)")
        XCTAssertEqual(view.text, "前🥯\n![](/a)\n正文\n![](/b)\n![](/c)\n尾")
    }

    func testEnforcePixelAndRequestByteLimits() throws {
        XCTAssertThrowsError(try ComposerPhoto.validate(width: 0, height: 8, bytes: 1, maxMB: 1))
        XCTAssertThrowsError(try ComposerPhoto.validate(width: Int.max, height: Int.max, bytes: 1, maxMB: 1))
        XCTAssertThrowsError(try ComposerPhoto.validate(width: 32, height: 32, bytes: 1_048_577, maxMB: 1))
        XCTAssertNoThrow(try ComposerPhoto.validate(width: 32, height: 32, bytes: 1_048_576, maxMB: 1))
        XCTAssertThrowsError(try ComposerPhoto.prepare(Data([1, 2, 3]), quality: .original, maxMB: 1))
    }

    @MainActor func testCompressionAndOriginal() throws {
        let data = samplePhoto()
        let original = try ComposerPhoto.prepare(data, quality: .original, maxMB: 1)
        XCTAssertEqual(original.data, data)
        XCTAssertEqual(original.mime, "image/png")
        let compressed = try ComposerPhoto.prepare(data, quality: .standard, maxMB: 1)
        XCTAssertEqual(compressed.mime, "image/jpeg")
        XCTAssertNotNil(UIImage(data: compressed.data))
    }

    @MainActor func testPasteProviderKeepsOriginalPNG() async throws {
        let data = samplePhoto()
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        let photo = try await ComposerPhotoSource.paste(provider).prepare(quality: .original, maxMB: 1)
        XCTAssertEqual(photo.data, data)
        XCTAssertEqual(photo.mime, "image/png")
    }

    @MainActor func testPartialFailureRetriesOnlyFailedItem() async throws {
        let queue = ComposerUploads()
        let ids = queue.enqueue(Array(repeating: .data(samplePhoto()), count: 3))
        var attempts = 0
        var inserted: [String] = []
        func send(_ photo: ComposerPhoto) async throws -> UploadedAttachmentResult {
            attempts += 1
            XCTAssertEqual(queue.activeItems.map(\.id), attempts == 4 ? [ids[1]] : ids)
            XCTAssertEqual(queue.completed, attempts == 4 ? 0 : attempts - 1)
            if attempts == 2 { throw URLError(.timedOut) }
            return UploadedAttachmentResult(url: "/\(attempts)", markdown: "![](/\(attempts))")
        }
        await queue.run(ids, quality: .standard, maxMB: 1, send: send) { markdown, _, _ in inserted.append(markdown) }
        XCTAssertEqual(queue.completed, 3)
        XCTAssertEqual(queue.failures.map(\.id), [ids[1]])
        XCTAssertEqual(inserted, ["![](/1)", "![](/3)"])
        await queue.run([ids[1]], quality: .standard, maxMB: 1, send: send) { markdown, previous, next in
            XCTAssertEqual(previous, "![](/1)")
            XCTAssertEqual(next, "![](/3)")
            inserted.insert(markdown, at: 1)
        }
        XCTAssertEqual(attempts, 4)
        XCTAssertTrue(queue.failures.isEmpty)
        XCTAssertEqual(inserted, ["![](/1)", "![](/4)", "![](/3)"])
    }

    @MainActor private func samplePhoto() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
    }
}
