import XCTest
import AppKit
@testable import MyClipCore

@MainActor
final class CaptureTextRecognizerTests: XCTestCase {
    func testScreenshotDocumentIsRecognizedFromPixelsAndSearchable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try textImage()
        let store = try LibraryStore(root: root)
        let context = fixtureContext()
        try await store.record(image: image, context: context, agent: .codex, organize: false)
        let pending = try await store.nextImageForTextIndex()
        XCTAssertEqual(pending?.id, image.fingerprint)
        async let first = store.recognizeImageText(id: image.fingerprint)
        async let repeated = store.recognizeImageText(id: image.fingerprint)
        let (text, sharedText) = try await (first, repeated)
        XCTAssertEqual(text, sharedText)
        XCTAssertTrue(text.contains("MyClip"), text)
        XCTAssertTrue(text.contains("截图"), text)
        let captures = try await store.captures(ids: [context.id])
        let capture = try XCTUnwrap(captures.first)
        XCTAssertEqual(try String(contentsOf: capture.textURL, encoding: .utf8), text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: capture.imageURL.deletingPathExtension().appendingPathExtension("vision.json").path))
        let results = try await store.snapshot(query: "MyClip")
        XCTAssertEqual(results.captures.map(\.id), [context.id])
        let next = try await store.nextImageForTextIndex()
        XCTAssertNil(next)
    }

    func testFailedRecognitionCanRetryWithoutBlockingOtherImages() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        let image = try fixtureImage()
        let other = try fixtureImage(changed: true)
        try await store.record(image: image, context: fixtureContext(), agent: .codex, organize: false)
        try await store.record(image: other, context: fixtureContext(at: 200), agent: .codex, organize: false)
        let url = root.appendingPathComponent("Images/\(image.fingerprint).png")
        try Data("not an image".utf8).write(to: url)
        do {
            _ = try await store.recognizeImageText(id: image.fingerprint)
            XCTFail("Invalid pixels must fail rather than produce an empty document")
        } catch LibraryError.textRecognitionFailed { }
        let needsIndex = try await store.imageNeedsTextIndex(image.fingerprint)
        XCTAssertTrue(needsIndex)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension("txt").path))
        let next = try await store.nextImageForTextIndex(excluding: [image.fingerprint])
        XCTAssertEqual(next?.id, other.fingerprint)
        try image.pngData.write(to: url)
        let retried = try await store.recognizeImageText(id: image.fingerprint)
        XCTAssertEqual(retried, "")
    }

    func testCancellingOneWaiterKeepsSharedRecognitionAvailable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try textImage()
        let store = try LibraryStore(root: root)
        try await store.record(image: image, context: fixtureContext(), agent: .codex, organize: false)
        let first = Task { try await store.recognizeImageText(id: image.fingerprint) }
        for _ in 0..<50 {
            if await store.textRecognitionTasks[image.fingerprint] != nil { break }
            await Task.yield()
        }
        let second = Task { try await store.recognizeImageText(id: image.fingerprint) }
        first.cancel()
        let text = try await second.value
        XCTAssertTrue(text.contains("MyClip"))
        do {
            _ = try await first.value
            XCTFail("The cancelled waiter should stop waiting for its own result")
        } catch is CancellationError { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Images/\(image.fingerprint).vision.json").path))
    }

    func testTextOnlyCapturePersistsOCRWithoutImageAndCanRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        let image = try fixtureImage(changed: true)
        let legacyContext = fixtureContext(at: 90, windowID: 2)
        try await store.record(image: image, context: legacyContext, agent: .codex, organize: false)
        let context = fixtureContext()
        try await store.record(image: image, context: context, agent: .codex, organize: true,
                               extractedText: "Only OCR text", storeImage: false)
        let captures = try await store.captures(ids: [context.id])
        let capture = try XCTUnwrap(captures.first)
        let legacyCaptures = try await store.captures(ids: [legacyContext.id])
        let legacy = try XCTUnwrap(legacyCaptures.first)
        XCTAssertNotEqual(capture.imageID, legacy.imageID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.imageURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: capture.imageURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: capture.textURL.path))
        XCTAssertEqual(try String(contentsOf: capture.textURL, encoding: .utf8), "Only OCR text")
        let recognized = try await store.recognizeImageText(id: capture.imageID)
        XCTAssertEqual(recognized, "Only OCR text")
        let needsIndex = try await store.imageNeedsTextIndex(capture.imageID)
        XCTAssertFalse(needsIndex)

        let claimed = try await store.claimNextJob(immediately: true)
        let job = try XCTUnwrap(claimed)
        XCTAssertEqual(job.sourceIDs, [context.id])
        try await store.finishJob(id: job.id, state: .failed)
        try await store.retryJob(id: job.id)
        let retriedClaim = try await store.claimNextJob(immediately: true, jobID: job.id)
        let retried = try XCTUnwrap(retriedClaim)
        XCTAssertEqual(retried.sourceIDs, [context.id])
    }

    func testTextOnlyNearDuplicateKeepsChangedOCR() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        func frame(cursor: Bool) throws -> CapturedImage {
            let context = CGContext(data: nil, width: 320, height: 320, bitsPerComponent: 8, bytesPerRow: 1280,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(gray: 0.95, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 320))
            context.setFillColor(CGColor(gray: 0.15, alpha: 1))
            for y in stride(from: 40, to: 280, by: 20) { context.fill(CGRect(x: 20, y: y, width: 200, height: 8)) }
            if cursor { context.fill(CGRect(x: 240, y: 150, width: 2, height: 12)) }
            return try CapturedImage(image: XCTUnwrap(context.makeImage()))
        }
        try await store.record(image: frame(cursor: false), context: fixtureContext(at: 100), agent: .codex, organize: false,
                               extractedText: "before", storeImage: false)
        try await store.record(image: frame(cursor: true), context: fixtureContext(at: 130), agent: .codex, organize: false,
                               extractedText: "after", storeImage: false)
        let snapshot = try await store.snapshot()
        XCTAssertEqual(snapshot.captureCount, 2)
        XCTAssertEqual(snapshot.imageCount, 2)
        let texts = try await store.snapshot(query: "after")
        XCTAssertEqual(texts.captureCount, 1)
    }

    func testExpiredScreenshotDoesNotProduceDocument() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        let image = try fixtureImage()
        try await store.record(image: image, context: fixtureContext(), agent: .codex, organize: false)
        try await store.expireImages(before: Date(timeIntervalSince1970: 500))
        do {
            _ = try await store.recognizeImageText(id: image.fingerprint)
            XCTFail("Expired screenshots must stay expired")
        } catch LibraryError.missingSource { }
    }

    func testRecognizesChineseAndEnglishFromScreenshotPixels() throws {
        let pixels = try textImage()
        let text = try XCTUnwrap(CaptureTextRecognizer.recognize(pixels.pngData))
        XCTAssertTrue(text.contains("MyClip"), text)
        XCTAssertTrue(text.contains("截图"), text)
        let fast = try XCTUnwrap(CaptureTextRecognizer.recognize(pixels.pngData, level: .fast))
        // Fast Vision models vary by runner hardware and may omit the smaller CJK line.
        XCTAssertTrue(fast.contains("MyClip"), fast)
    }

    private func textImage() throws -> CapturedImage {
        let image = NSImage(size: NSSize(width: 800, height: 200), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("MyClip 中文截图检索" as NSString).draw(at: NSPoint(x: 40, y: 70), withAttributes: [
                .font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black
            ])
            return true
        }
        var rect = NSRect(x: 0, y: 0, width: 800, height: 200)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        return try CapturedImage(image: cgImage)
    }
}
