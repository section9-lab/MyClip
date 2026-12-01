import Foundation

public enum MemorySearchTimeField: String, Sendable {
    /// The file edit time; used by the app's own list.
    case updated
    /// When the content happened: an annotated event on a passage, else a cited screenshot, else the file edit time.
    case observed
}

extension LibraryStore {
    static let archivePrefix = "Wiki/Archives/"

    public func searchMemories(query: String, limit: Int = 20, offset: Int = 0, since: Date? = nil, app: String? = nil,
                               until: Date? = nil, timeField: MemorySearchTimeField = .updated, includeArchives: Bool = true) throws -> [KnowledgeEntry] {
        try synchronizeMemoryFiles()
        return try matchingMemories(query: query, limit: min(max(limit, 1), 50), offset: max(0, offset), since: since, until: until, timeField: timeField, app: app, includeArchives: includeArchives)
    }

    static func matchExpression(_ term: String, phrase: Bool = false) -> String {
        let tokens = Self.tokens(term).split(separator: " ").map(String.init)
        func quoted(_ text: String) -> String { "\"\(text.replacingOccurrences(of: "\"", with: "\"\""))\"" }
        if phrase { return quoted(tokens.isEmpty ? term : tokens.joined(separator: " ")) }
        return tokens.isEmpty ? quoted(term) : tokens.map(quoted).joined(separator: " OR ")
    }

    /// A page matches a time range and app by when its content happened. Pages with annotated events match when one of
    /// those passages overlaps the range and, if an app is given, cites a screenshot from it. Pages without events match
    /// when one cited screenshot satisfies both the range and the app. Pages with neither fall back to the edit time and
    /// never match an app.
    private static func observedFilter(since: Date?, until: Date?, app: String?) -> (sql: String, args: [String?]) {
        let app = app.flatMap { $0.isEmpty ? nil : $0 }
        guard since != nil || until != nil || app != nil else { return ("", []) }
        var event = ["p.event_start IS NOT NULL"], capture: [String] = [], update: [String] = []
        var eventArgs: [String?] = [], captureArgs: [String?] = [], updateArgs: [String?] = []
        if let since {
            let value = String(since.timeIntervalSince1970)
            event.append("(p.event_end>? OR (p.event_start=p.event_end AND p.event_start>=?))"); eventArgs += [value, value]
            capture.append("c.captured_at>=?"); captureArgs.append(value)
            update.append("e.updated_at>=?"); updateArgs.append(value)
        }
        if let until {
            let value = String(until.timeIntervalSince1970)
            event.append("p.event_start<?"); eventArgs.append(value)
            capture.append("c.captured_at<?"); captureArgs.append(value)
            update.append("e.updated_at<?"); updateArgs.append(value)
        }
        if let app {
            event.append("EXISTS (SELECT 1 FROM json_each(p.source_ids) j JOIN captures c ON c.id=j.value WHERE c.app_name=? OR c.bundle_id=?)"); eventArgs += [app, app]
            capture.append("(c.app_name=? OR c.bundle_id=?)"); captureArgs += [app, app]
            update.append("0")
        }
        let hasEvents = "EXISTS (SELECT 1 FROM memory_passages p WHERE p.entry_id=e.id AND p.event_start IS NOT NULL)"
        let hasSources = "EXISTS (SELECT 1 FROM entry_sources s WHERE s.entry_id=e.id)"
        let sql = """
            (EXISTS (SELECT 1 FROM memory_passages p WHERE p.entry_id=e.id AND \(event.joined(separator: " AND ")))
             OR (NOT \(hasEvents) AND EXISTS (SELECT 1 FROM entry_sources s JOIN captures c ON c.id=s.capture_id WHERE s.entry_id=e.id\(capture.map { " AND " + $0 }.joined())))
             OR (NOT \(hasEvents) AND NOT \(hasSources) AND \(update.joined(separator: " AND "))))
            """
        return (sql, eventArgs + captureArgs + updateArgs)
    }

    // The app lists all matches; MCP applies its page limit to the same ranking and filters.
    /// `candidateSink` receives the unranked full-text candidate rows (with `tier` and `entry_score`) instead of a ranked list.
    func matchingMemories(query: String, limit: Int? = nil, offset: Int = 0, since: Date? = nil, until: Date? = nil,
                          timeField: MemorySearchTimeField = .updated, app: String? = nil, includeArchives: Bool = true,
                          candidateSink: (([[String: String]], String) -> Void)? = nil) throws -> [KnowledgeEntry] {
        if let since, let until, since >= until { throw LibraryError.invalidResult(String(localized: "since 必须早于 until。")) }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var sql = "SELECT e.* FROM entries e", filters: [String] = [], args: [String?] = []
        let order = "e.updated_at DESC,e.id"
        var tier = ""
        if !term.isEmpty {
            // Materialize before joining so FTS5 evaluates BM25 in the MATCH context.
            // Column weights: title 5, body 1, segmented terms 1, anchor text from other memories 3, declared aliases 4.
            sql = """
                WITH matches AS MATERIALIZED (
                    SELECT id,bm25(entry_search,0,5,1,1,3,4) AS score FROM entry_search WHERE entry_search MATCH ?
                )
                SELECT e.* FROM entries e LEFT JOIN matches m ON m.id=e.id
                """
            args.append(Self.matchExpression(term))
            filters.append("(m.id IS NOT NULL OR e.id IN (SELECT id FROM entry_search WHERE instr(lower(title),?)>0 OR instr(lower(body),?)>0 OR instr(aliases,?)>0))")
            args += [term, term, term]
            // An exact alias ranks right after an exact title: the author declared that name for this page.
            tier = """
                CASE WHEN lower(e.title)=? THEN 0
                    WHEN e.id IN (SELECT id FROM entry_search WHERE instr(aliases,?)>0) THEN 1
                    WHEN instr(lower(e.title),?)>0 THEN 2
                    WHEN e.id IN (SELECT id FROM entry_search WHERE entry_search MATCH ?)
                      OR e.id IN (SELECT id FROM entry_search WHERE instr(lower(body),?)>0) THEN 3 ELSE 4 END
                """
            sql = sql.replacingOccurrences(of: "SELECT e.* FROM entries e LEFT JOIN", with: "SELECT e.*, \(tier) AS tier, coalesce(m.score,0) AS entry_score FROM entries e LEFT JOIN")
        }
        if !includeArchives {
            filters.append("NOT EXISTS (SELECT 1 FROM memory_files f WHERE f.id=e.id AND f.path LIKE ?)")
            args.append(Self.archivePrefix + "%")
        }
        switch timeField {
        case .updated:
            if let since { filters.append("e.updated_at>=?"); args.append(String(since.timeIntervalSince1970)) }
            if let until { filters.append("e.updated_at<?"); args.append(String(until.timeIntervalSince1970)) }
            if let app, !app.isEmpty {
                filters.append("EXISTS (SELECT 1 FROM entry_sources s JOIN captures c ON c.id=s.capture_id WHERE s.entry_id=e.id AND (c.app_name=? OR c.bundle_id=?))")
                args += [app, app]
            }
        case .observed:
            let filter = Self.observedFilter(since: since, until: until, app: app)
            if !filter.sql.isEmpty { filters.append(filter.sql); args += filter.args }
        }
        if !filters.isEmpty { sql += " WHERE " + filters.joined(separator: " AND ") }
        guard !term.isEmpty else {
            sql += " ORDER BY " + order
            if let limit {
                sql += " LIMIT ? OFFSET ?"
                args += [String(limit), String(offset)]
            }
            return try database.run(sql, args).map(entry)
        }
        // The tier expression is spliced into the SELECT list, so its arguments come before the WHERE arguments.
        args = [args[0], term, "\n" + term + "\n", term, Self.matchExpression(term, phrase: true), term] + args.dropFirst()
        let rows = try database.run(sql + " ORDER BY " + order, args)
        if let candidateSink { candidateSink(rows, term); return [] }
        let ranked = try rankLexically(rows: rows, term: term)
        let page = ranked.dropFirst(offset)
        return Array(limit.map { page.prefix($0) } ?? page)
    }

    /// Orders full-text candidates: exact title and alias matches first, then the RRF score times recency and importance.
    private func rankLexically(rows: [[String: String]], term: String) throws -> [KnowledgeEntry] {
        try rankedCandidates(rows: rows, term: term).sorted(by: RankedMemory.precedes).map(\.entry)
    }

    /// Fuses the page and best-passage ranks with reciprocal-rank fusion, then applies recency and importance.
    /// RRF ignores BM25's engine-specific scale, so the same constants hold across libraries and PostgreSQL-style
    /// rankers, and a long page can still rank by the paragraph that answers the question.
    func rankedCandidates(rows: [[String: String]], term: String) throws -> [RankedMemory] {
        let passageBM25 = try database.run("""
            SELECT entry_id, bm25(memory_passage_search,0,0,5,1,1) AS score FROM memory_passage_search WHERE memory_passage_search MATCH ?
            """, [Self.matchExpression(term)])
        var passages: [String: Double] = [:]
        for row in passageBM25 {
            guard let id = row["entry_id"], let score = row["score"].flatMap(Double.init) else { continue }
            passages[id] = max(passages[id] ?? 0, -score)
        }
        var pages: [String: Double] = [:], updated: [String: Double] = [:]
        for row in rows {
            guard let id = row["id"] else { continue }
            pages[id] = -((row["entry_score"]).flatMap(Double.init) ?? 0)
            updated[id] = (row["updated_at"]).flatMap(Double.init) ?? 0
        }
        let pageOrder = rank(pages, updated: updated)
        let passageOrder = rank(passages, updated: updated)
        let importance = try pageImportance()
        return try rows.compactMap { row in
            guard let id = row["id"], let pageRank = pageOrder[id] else { return nil }
            let passageRank = passageOrder[id]
            let rrf = RecallConstants.pageWeight / (RecallConstants.rrfK + Double(pageRank))
                + (passageRank.map { RecallConstants.passageWeight / (RecallConstants.rrfK + Double($0)) } ?? 0)
            let entry = try entry(row)
            let recency = MemoryRanking.recency(path: entry.relativePath, observedAt: entry.observedAt, updatedAt: entry.updatedAt)
            return RankedMemory(entry: entry, tier: row["tier"].flatMap(Int.init) ?? 4,
                                score: rrf * Self.queryCoverage(entry: entry, term: term) * recency * MemoryRanking.importance(importance[id])
            )
        }
    }

    /// 1-based ranks; equal relevance falls back to the newer edit and then a stable identifier.
    private func rank(_ scores: [String: Double], updated: [String: Double]) -> [String: Int] {
        var order: [String: Int] = [:]
        for (index, id) in scores.keys.sorted(by: { lhs, rhs in
            let left = scores[lhs] ?? 0, right = scores[rhs] ?? 0
            if left != right { return left > right }
            if updated[lhs] != updated[rhs] { return (updated[lhs] ?? 0) > (updated[rhs] ?? 0) }
            return lhs < rhs
        }).enumerated() { order[id] = index + 1 }
        return order
    }

    /// Share of query words present in the page; a page that answers both terms outranks one that repeats a single
    /// term on a shorter body. Bounded 0.5…1, so it sharpens RRF without replacing it.
    private static func queryCoverage(entry: KnowledgeEntry, term: String) -> Double {
        let words = MemoryPassage.queryWords(term)
        guard !words.isEmpty else { return 1 }
        let text = entry.title + " " + entry.body
        let matched = words.filter { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }.count
        return 0.5 + 0.5 * Double(matched) / Double(words.count)
    }

    /// Highest `<!-- importance: N -->` on any passage of a page; absent entries stay neutral.
    func pageImportance() throws -> [String: Int] {
        var result: [String: Int] = [:]
        for row in try database.run("SELECT entry_id, MAX(importance) AS importance FROM memory_passages WHERE importance IS NOT NULL GROUP BY entry_id") {
            if let id = row["entry_id"], let value = row["importance"].flatMap(Int.init) { result[id] = value }
        }
        return result
    }
}

/// A memory with its ranking tier (exact title, exact alias, other) and fused relevance.
struct RankedMemory {
    let entry: KnowledgeEntry
    var tier: Int
    var score: Double

    static func precedes(_ left: RankedMemory, _ right: RankedMemory) -> Bool {
        left.tier != right.tier ? left.tier < right.tier : left.score != right.score ? left.score > right.score : left.entry.updatedAt > right.entry.updatedAt
    }
}

extension KnowledgeEntry {
    /// Returns an unmodified body slice around the best match and its character offset in the body.
    public func searchExcerpt(query: String) -> (text: String, offset: Int) {
        guard let best = rankedPassages(query: query).first?.excerpt(query: query, limit: 360) else { return ("", 0) }
        return (best.text, best.startOffset)
    }
}
