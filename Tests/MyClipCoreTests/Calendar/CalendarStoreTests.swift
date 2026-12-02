import XCTest
@testable import MyClipCore

/// Manual scheduling and the shared helpers. Agent-written events are covered by MCPWriteToolTests.
final class CalendarStoreTests: XCTestCase {
    var root: URL!
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()
    let now = ISO8601DateFormatter().date(from: "2026-11-16T12:00:00Z")!

    override func setUp() async throws { root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    func testManualAllDayRangeIsNormalizedAndValidated() async throws {
        let store = try LibraryStore(root: root)
        let sameDay = try await store.createCalendarEvent(CalendarEventDraft(
            title: "出差", kind: .travel, start: date("2026-11-20T08:00:00Z"), end: date("2026-11-20T09:00:00Z"),
            isAllDay: true), calendar: calendar)
        let createdEvents = try await store.calendarEvents()
        let event = try XCTUnwrap(createdEvents.first { $0.id == sameDay })
        XCTAssertTrue(event.isAllDay)
        XCTAssertEqual(event.start, date("2026-11-20T00:00:00Z"))
        XCTAssertEqual(event.end, date("2026-11-21T00:00:00Z"))

        do {
            _ = try await store.createCalendarEvent(CalendarEventDraft(title: "", start: now, end: now.addingTimeInterval(60)), calendar: calendar)
            XCTFail("An empty title must be rejected")
        } catch {}
        do {
            _ = try await store.createCalendarEvent(CalendarEventDraft(title: "倒序", start: now, end: now.addingTimeInterval(-60)), calendar: calendar)
            XCTFail("An end before the start must be rejected")
        } catch {}
    }

    func testCalendarTitleStripsPresentationAndKeepsFirstSentence() {
        XCTAssertEqual(LibraryStore.calendarTitle(from: "- **客户电话**。明天上午10点。来源：截图 `ABC`", fallback: "备份"), "客户电话")
        XCTAssertEqual(LibraryStore.calendarTitle(from: "## 同步 [[Wiki/Projects/客户协作|客户]] 交付", fallback: "备份"), "同步 客户 交付")
        XCTAssertEqual(LibraryStore.calendarTitle(from: "<!---->", fallback: "备份"), "备份")
        XCTAssertEqual(LibraryStore.calendarTitle(from: "", fallback: "备份"), "备份")
    }

    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }
}
