import XCTest
@testable import MyClipCore

@MainActor
final class MemoryRecallTests: XCTestCase {
    var root: URL!
    override func setUp() async throws { root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    private func writeMemory(path: String, title: String, body: String, updatedAt: TimeInterval = 100) throws -> UUID {
        let id = UUID()
        let url = root.appendingPathComponent("Memory/\(path)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try MemoryDocument.encode(id: id, title: title, body: body, revision: 1, agent: .codex, sourceIDs: [], path: path,
                                  updatedAt: Date(timeIntervalSince1970: updatedAt)).write(to: url, atomically: true, encoding: .utf8)
        return id
    }

    private func service(_ store: LibraryStore) async -> MemoryMCP {
        let service = MemoryMCP(store: store)
        _ = await service.respond("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\"}")
        return service
    }

    private func call(_ service: MemoryMCP, _ args: [String: Any], name: String) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": name, "arguments": args]])
        let reply = await service.respond(String(decoding: data, as: UTF8.self))
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(reply).utf8)) as? [String: Any])
        return try XCTUnwrap(envelope["result"] as? [String: Any])
    }

    private func results(_ result: [String: Any]) throws -> [[String: Any]] {
        XCTAssertEqual(result["isError"] as? Bool, false, "\(result)")
        return try XCTUnwrap((result["structuredContent"] as? [String: Any])?["results"] as? [[String: Any]])
    }

    func testRecallAnnotationsAreParsedAndNeverEnterTheSearchIndex() async throws {
        let store = try LibraryStore(root: root)
        let id = try writeMemory(path: "Memory.md", title: "Memory",
                                 body: "# Memory\n\n<!-- trigger: 发布流程, release checklist -->\n- 发布前先跑 benchmark。 <!-- importance: 9 -->")
        let entry = try await store.readMemory(id)
        let passage = try XCTUnwrap(MemoryPassage.parse(entry.body, sourceIDs: []).first { $0.text.contains("发布前") })
        XCTAssertEqual(passage.importance, 9)
        XCTAssertEqual(passage.triggers, ["发布流程", "release checklist"])
        XCTAssertFalse(passage.text.contains("trigger"), passage.text)
        XCTAssertFalse(passage.text.contains("importance"), passage.text)
        for word in ["trigger", "importance", "release"] {
            let found = try await store.searchMemories(query: word)
            XCTAssertFalse(found.contains { $0.id == id }, "Annotation text stays out of the index: \(word)")
        }
    }

    func testTriggerRecallMatchesCJKAndLatinButOnlyCuratedRoots() async throws {
        let store = try LibraryStore(root: root)
        let memory = try writeMemory(path: "Memory.md", title: "Memory",
                                     body: "<!-- trigger: 发布流程, release checklist -->\n- 发布前先跑 benchmark。 <!-- importance: 9 -->")
        try writeMemory(path: "Wiki/Topics/Release.md", title: "Release",
                        body: "<!-- trigger: 发布流程 -->\n- Wiki 页面的发布说明。")
        let chinese = try await store.triggerRecall(message: "我们什么时候走发布流程？")
        XCTAssertEqual(chinese.map(\.memory.id), [memory], "Only the curated root tier is recalled")
        XCTAssertEqual(chinese.first?.fact.text.trimmingCharacters(in: .whitespacesAndNewlines), "- 发布前先跑 benchmark。")
        XCTAssertEqual(chinese.first?.importance, 9)
        let english = try await store.triggerRecall(message: "what is on the release checklist?")
        XCTAssertEqual(english.map(\.memory.id), [memory], "Latin trigger phrases match whole words")
        let unrelated = try await store.triggerRecall(message: "完全无关的一句话")
        XCTAssertTrue(unrelated.isEmpty)
    }

    func testRecallToolReturnsCompactFactsWithoutAnnotations() async throws {
        let store = try LibraryStore(root: root)
        try writeMemory(path: "Now.md", title: "Now",
                        body: "## 当前项目\n\n<!-- trigger: 发布流程 -->\n- 发布前先跑 benchmark 和 lint。 <!-- importance: 8 -->")
        let service = await service(store)
        let found = try results(await call(service, ["message": "发布流程到哪一步了"], name: "memory_recall"))
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?["path"] as? String, "Now.md")
        XCTAssertEqual(found.first?["trigger"] as? String, "发布流程")
        XCTAssertEqual(found.first?["importance"] as? Int, 8)
        XCTAssertEqual(found.first?["fact"] as? String, "- 发布前先跑 benchmark 和 lint。")
        let rejected = try await call(service, ["message": "发布", "query": "发布"], name: "memory_recall")
        XCTAssertEqual(rejected["isError"] as? Bool, true, "Unknown arguments are rejected")
    }

    func testDailyNotesDecayWithAgeWhileCuratedPagesStayEvergreen() async throws {
        let store = try LibraryStore(root: root)
        let old = try writeMemory(path: "Daily/2026/01/01/2026-01-01-10-route.md", title: "旧记录",
                                  body: "路由复盘：连接超时的原因。")
        let recent = try writeMemory(path: "Daily/2026/11/20/2026-11-20-10-route.md", title: "新记录",
                                     body: "路由复盘：连接超时的原因。")
        let wiki = try writeMemory(path: "Wiki/Topics/Router.md", title: "Router", body: "路由复盘：连接超时的原因。")
        let found = try await store.searchMemories(query: "路由复盘")
        XCTAssertEqual(found.first?.id, wiki, "A curated Wiki page does not decay")
        let daily = found.filter { $0.relativePath.hasPrefix("Daily/") }
        XCTAssertEqual(daily.map(\.id), [recent, old], "The older daily note loses weight")
        let oldWeight = MemoryRanking.recency(path: "Daily/2026/01/01/2026-01-01-10-route.md", observedAt: nil, updatedAt: Date())
        let recentWeight = MemoryRanking.recency(path: "Daily/2026/11/20/2026-11-20-10-route.md", observedAt: nil, updatedAt: Date())
        XCTAssertLessThan(oldWeight, recentWeight)
    }

    func testImportanceMultiplierStaysBoundedAndNeutralWhenAbsent() {
        XCTAssertEqual(MemoryRanking.importance(nil), 1.0)
        XCTAssertEqual(MemoryRanking.importance(5), 1.0)
        XCTAssertLessThan(MemoryRanking.importance(1), 1.0)
        XCTAssertGreaterThan(MemoryRanking.importance(10), 1.0)
        XCTAssertEqual(MemoryRanking.importance(99), 1.25, accuracy: 0.0001)
        XCTAssertEqual(MemoryRanking.importance(-3), 0.8, accuracy: 0.0001)
    }

    func testPassagePageImportanceUsesTheHighestAnnotation() async throws {
        let store = try LibraryStore(root: root)
        let id = try writeMemory(path: "Wiki/Topics/Release.md", title: "Release",
                                 body: "- 普通说明。 <!-- importance: 2 -->\n\n- 关键决定。 <!-- importance: 9 -->")
        _ = try await store.readMemory(id)
        let stored = try await store.pageImportance()[id.uuidString]
        XCTAssertEqual(stored, 9)
        XCTAssertEqual(MemoryRanking.importance(stored), 1.2, accuracy: 0.0001)
    }

    func testOlderLibraryGainsRecallColumnsOnMigration() async throws {
        let store = try LibraryStore(root: root)
        let id = try writeMemory(path: "Memory.md", title: "Memory", body: "<!-- trigger: 发布流程 -->\n- 发布前先跑 benchmark。")
        _ = try await store.readMemory(id)
        let database = try SQLiteConnection(url: root.appendingPathComponent("Library.sqlite"))
        try database.script("""
            DROP TABLE memory_passages;
            CREATE TABLE memory_passages (
                entry_id TEXT NOT NULL, ordinal INTEGER NOT NULL, revision INTEGER NOT NULL, source_ids TEXT NOT NULL,
                event_start REAL, event_end REAL, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL,
                PRIMARY KEY(entry_id,ordinal)
            );
            PRAGMA user_version=17;
            """)
        let reopened = try LibraryStore(root: root)
        _ = try await reopened.readMemory(id)
        let columns = Set(try SQLiteConnection(url: root.appendingPathComponent("Library.sqlite"))
            .run("PRAGMA table_info(memory_passages)").compactMap { $0["name"] })
        XCTAssertTrue(columns.contains("triggers") && columns.contains("importance"), "\(columns)")
        let version = try SQLiteConnection(url: root.appendingPathComponent("Library.sqlite")).run("PRAGMA user_version").first?["user_version"]
        XCTAssertEqual(version, "19")
        let recalled = try await reopened.triggerRecall(message: "发布流程")
        XCTAssertEqual(recalled.map(\.memory.id), [id], "Rebuilding the derived tables restores the trigger index")
    }

    func testMMRKeepsASecondSlotForADifferentSnippet() {
        let first = memory("A", passage: "alpha beta gamma delta", score: 10)
        let duplicate = memory("B", passage: "alpha beta gamma delta", score: 9.5)
        let different = memory("C", passage: "delta epsilon zeta eta", score: 9)
        let selected = MemoryRanking.diversify([first, duplicate, different], limit: 2)
        XCTAssertEqual(selected.map(\.memory.title), ["A", "C"], "A near-duplicate yields its slot to a different snippet")
        XCTAssertEqual(MemoryRanking.diversify([first], limit: 3).count, 1, "The result limit is still respected")
    }

    private func memory(_ title: String, passage: String, score: Double) -> MemoryHit {
        let entry = KnowledgeEntry(id: UUID(), kind: .memory, title: title, body: passage, revision: 1, updatedAt: Date(timeIntervalSince1970: 1),
                                   agent: .codex, sourceIDs: [], fileURL: URL(fileURLWithPath: "/tmp/\(title).md"), relativePath: "Wiki/\(title).md")
        let text = MemoryPassage(ordinal: 0, text: passage, startOffset: 0, sourceIDs: [], eventTime: nil)
        return MemoryHit(memory: entry, passages: [text], score: score, links: [])
    }
}
