import XCTest
@testable import MyClipCore

/// The two pipelines: the batch records the day, the hourly digest turns it into knowledge.
@MainActor
final class PipelinePromptTests: XCTestCase {
    func testRealTimePipelineOnlyWritesDaily() {
        let prompt = DayPrompt.daily(captures: [])
        XCTAssertTrue(prompt.contains("Daily/YYYY/MM/DD/YYYY-MM-DD-HH-主题.md"))
        XCTAssertTrue(prompt.contains("不要修改 Wiki/ 下的任何页面、Memory.md、Profile.md、Now.md"))
        XCTAssertTrue(prompt.contains("不要调用看板或日历工具"))
        XCTAssertFalse(prompt.contains("{\"tasks\""), "The batch no longer returns task JSON")
        XCTAssertFalse(prompt.contains("calendar_add"))
        XCTAssertTrue(prompt.contains("来源：`ID`"), "Facts still cite their source IDs")
    }

    func testOCRTextIsEmbeddedDirectlyInDailyPrompt() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let capture = ClipCapture(id: UUID(), appName: "Safari", bundleID: "com.apple.Safari", windowTitle: "Search",
                                  windowID: 1, reason: .enter, date: Date(timeIntervalSince1970: 1_793_000_000),
                                  imageID: "text-only", imageURL: root.appendingPathComponent("text-only.png"), width: 2560, height: 1658)
        let prompt = DayPrompt.daily(captures: [capture], ocrTexts: [capture.id: "第一行\n\"引用\""])
        XCTAssertTrue(prompt.contains("content=ocr"))
        XCTAssertTrue(prompt.contains("OCR 文本（JSON 字符串）"))
        XCTAssertTrue(prompt.contains("第一行\\n\\\"引用\\\""))
        XCTAssertFalse(prompt.contains("content=image"))
        XCTAssertFalse(prompt.contains("图片附件 1"))
    }

    func testMixedBatchKeepsImageAttachmentNumbersAligned() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let textCapture = ClipCapture(id: UUID(), appName: "Notes", bundleID: "com.apple.Notes", windowTitle: "Text",
                                      windowID: 1, reason: .enter, date: Date(timeIntervalSince1970: 1_793_000_000),
                                      imageID: "text", imageURL: root.appendingPathComponent("text.png"), width: 100, height: 100)
        let imageCapture = ClipCapture(id: UUID(), appName: "Safari", bundleID: "com.apple.Safari", windowTitle: "Image",
                                       windowID: 2, reason: .enter, date: Date(timeIntervalSince1970: 1_793_000_100),
                                       imageID: "image", imageURL: root.appendingPathComponent("image.png"), width: 100, height: 100)
        let prompt = DayPrompt.daily(captures: [textCapture, imageCapture], ocrTexts: [textCapture.id: "text body"],
                                     imageAttachmentNumbers: [imageCapture.id: 1])
        XCTAssertTrue(prompt.contains("content=ocr"))
        XCTAssertTrue(prompt.contains("content=image · 图片附件 1"))
        XCTAssertFalse(prompt.contains("content=image · 图片附件 2"))
    }

    func testDigestPipelineWritesKnowledgeAndCallsBothTools() {
        let card = WorkTask(id: UUID(), title: "准备评审材料", project: "MyClip", status: .todo,
                            createdAt: Date(), updatedAt: Date(), confirmedAt: nil, completedAt: nil,
                            waitingReason: "", statusObservedAt: nil, evidence: [])
        let event = CalendarEvent(id: UUID(), title: "周会", notes: "", location: "会议室", project: "",
                                  kind: .meeting, start: Date(timeIntervalSince1970: 1_793_000_000),
                                  end: Date(timeIntervalSince1970: 1_793_003_600), isAllDay: false, origin: .memory)
        let prompt = DayPrompt.digest(dailies: ["Daily/2026/11/16/2026-11-16-15-周会.md", "Daily/2026/11/16/2026-11-16-18-发布.md"],
                                      board: [card], calendar: [event])
        XCTAssertTrue(prompt.contains("- Daily/2026/11/16/2026-11-16-15-周会.md"))
        XCTAssertTrue(prompt.contains("- Daily/2026/11/16/2026-11-16-18-发布.md"))
        XCTAssertTrue(prompt.contains("Wiki/Projects"))
        XCTAssertTrue(prompt.contains("Memory.md"))
        XCTAssertTrue(prompt.contains("Profile.md：记录用户的个人信息"))
        for tool in ["board_list", "board_add", "board_update", "board_delete",
                     "calendar_list", "calendar_add", "calendar_update", "calendar_delete"] {
            XCTAssertTrue(prompt.contains(tool), tool)
        }
        XCTAssertTrue(prompt.contains("只在这条整理链路里出现"), "Only the digest touches the board and the calendar")
        XCTAssertTrue(prompt.contains("只写不读"))
        XCTAssertTrue(prompt.contains(card.id.uuidString), "Existing cards arrive with the prompt, so no list call is needed")
        XCTAssertTrue(prompt.contains(event.id.uuidString), "Existing events arrive with the prompt")
        XCTAssertTrue(prompt.contains("周会"))
        XCTAssertTrue(prompt.contains("myclip-event"), "It is told not to double-annotate a line it put on the calendar")
        for commitment in ["赶飞机", "赶火车", "面试", "会议", "不要拿聊天或截图发生的时刻代替"] {
            XCTAssertTrue(prompt.contains(commitment), commitment)
        }
    }

    func testDiaryPlanRunsASingleDigestTurn() {
        let plan = ConsolidationPlan(changed: [], neighbours: [], weekly: nil, dailies: ["Daily/2026/11/16/2026-11-16-15-周会.md"])
        let turns = MemoryPrompt.dreamTurns(plan: plan, handoff: nil)
        XCTAssertEqual(turns.count, 1, "A digest owns its dailies and never runs the review turns")
        XCTAssertTrue(turns[0].text.contains("board_add"))
        XCTAssertFalse(turns[0].text.contains("巡检"), "No patrol in a digest")
    }

    func testDreamPlanWithoutDailiesKeepsTheReviewTurns() {
        let plan = ConsolidationPlan(changed: ["Wiki/Projects/MyClip.md"], neighbours: [], weekly: nil)
        let turns = MemoryPrompt.dreamTurns(plan: plan, handoff: nil)
        XCTAssertEqual(turns.count, 1)
        XCTAssertTrue(turns[0].text.contains("你在帮助 MyClip 做梦"))
    }
}
