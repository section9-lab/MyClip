import Foundation

public struct MemoryHit: Sendable {
    public let memory: KnowledgeEntry
    /// At most two short excerpts: the passages that match the query.
    public let passages: [MemoryPassage]
    public let score: Double
    /// Pages linked from the lines the snippet shows (`path` or `path#heading`), since snippets show links by their labels only.
    public let links: [String]
}

/// A link seen from one memory: the page at the other end, the fact line, its heading and date.
public struct MemoryEdgeView: Sendable {
    public let page: String
    public let title: String
    public let section: String
    public let fact: String
    public let date: Date?
}

extension LibraryStore {
    /// Searches memories by fusing the page and best-passage ranks, then ordering by recency and importance.
    /// Wikilinks do not expand the result set: a hit lists the links its snippet shows, and the caller follows them
    /// with `memory_get`, which keeps multi-hop reading explicit instead of speculative.
    public func memorySearch(query: String, limit: Int = 10, since: Date? = nil, until: Date? = nil, app: String? = nil) throws -> [MemoryHit] {
        try synchronizeMemoryFiles()
        let limit = min(max(limit, 1), 50)
        var rows: [[String: String]] = [], term = ""
        let recent = try matchingMemories(query: query, limit: limit, since: since, until: until, timeField: .observed, app: app,
                                          includeArchives: false, candidateSink: { rows = $0; term = $1 })
        guard !term.isEmpty else {
            return try recent.map { memory in
                let passages = Array(memory.rankedPassages(query: "").prefix(1)).map { KnowledgeEntry.displayed($0).excerpt(query: "", limit: RecallConstants.excerptLimit) }
                return MemoryHit(memory: memory, passages: passages, score: 0, links: try shownLinks(of: memory, passages: passages))
            }
        }
        let ranked = try rankedCandidates(rows: rows, term: term).sorted(by: RankedMemory.precedes)
        guard !ranked.isEmpty else { return [] }
        // MMR needs a wider pool than the result limit to have something to trade relevance against.
        let pool = Array(ranked.prefix(min(ranked.count, max(limit * RecallConstants.mmrPoolFactor, RecallConstants.mmrPoolFloor))))
        let weights = try snippetWeights(term)
        var hits: [MemoryHit] = []
        for item in pool {
            var passages = item.entry.snippets(weights: weights, count: RecallConstants.passagesPerHit, limit: RecallConstants.excerptLimit)
            if passages.isEmpty {
                passages = Array(item.entry.rankedPassages(query: term).prefix(1)).map {
                    KnowledgeEntry.displayed($0).excerpt(query: term, limit: RecallConstants.excerptLimit)
                }
            }
            hits.append(MemoryHit(memory: item.entry, passages: passages, score: item.score,
                                  links: try shownLinks(of: item.entry, passages: passages)))
        }
        return MemoryRanking.diversify(hits, limit: limit)
    }

    /// Query words weighted by how rare they are among passages (BM25 IDF); words most passages contain weigh nothing.
    func snippetWeights(_ term: String) throws -> [String: Double] {
        let total = Double(try database.run("SELECT count(*) AS n FROM memory_passage_search")[0]["n"].flatMap(Int.init) ?? 0)
        var result: [String: Double] = [:]
        for word in MemoryPassage.queryWords(term) {
            let count = Double(try database.run("SELECT count(*) AS n FROM memory_passage_search WHERE memory_passage_search MATCH ?", [Self.matchExpression(word)])[0]["n"].flatMap(Int.init) ?? 0)
            let weight = log((total - count + 0.5) / (count + 0.5))
            if weight > 0, count > 0 { result[word] = weight }
        }
        return result
    }

    /// Resolved targets of the links on the lines a hit shows, in reading order, at most ten. Links on lines of the same
    /// passage that the snippet leaves out are not listed: the reader has not seen why they matter.
    private func shownLinks(of entry: KnowledgeEntry, passages: [MemoryPassage]) throws -> [String] {
        var links: [String] = []
        for link in passages.flatMap({ entry.shownLines(of: $0) }).flatMap({ Wikilink.parse(String($0)) }) {
            guard let row = try resolveMemoryRow(link.target), let id = row["id"], id != entry.id.uuidString,
                  let path = try database.run("SELECT path FROM memory_files WHERE id=?", [id]).first?["path"] else { continue }
            let target = link.fragment.isEmpty ? path : path + "#" + link.fragment
            if !links.contains(target) { links.append(target) }
            if links.count == 10 { break }
        }
        return links
    }

    /// Links from and to one memory with their fact lines. Outgoing links keep document order; backlinks are newest first.
    public func memoryNeighborhood(_ id: UUID, limit: Int = 50) throws -> (links: [MemoryEdgeView], backlinks: [MemoryEdgeView]) {
        try synchronizeMemoryFiles()
        func views(_ sql: String) throws -> [MemoryEdgeView] {
            try database.run(sql, [id.uuidString, String(limit)]).compactMap { row in
                guard let page = row["path"] else { return nil }
                return MemoryEdgeView(page: page, title: row["title"] ?? "", section: row["section"] ?? "", fact: row["fact"] ?? "",
                                      date: row["date"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:)))
            }
        }
        let links = try views("""
            SELECT f.path, e.title, l.section, l.fact, l.date FROM memory_links l JOIN memory_files f ON f.id=l.target_id JOIN entries e ON e.id=l.target_id
            WHERE l.source=? AND l.target_id<>l.source ORDER BY l.ordinal, l.rowid LIMIT ?
            """)
        let backlinks = try views("""
            SELECT f.path, e.title, l.section, l.fact, l.date FROM memory_links l JOIN memory_files f ON f.id=l.source JOIN entries e ON e.id=l.source
            WHERE l.target_id=? AND l.target_id<>l.source AND f.path NOT LIKE 'Wiki/Archives/%' ORDER BY l.date IS NULL, l.date DESC, f.path LIMIT ?
            """)
        return (links, backlinks)
    }
}

/// Where a memory's evidence came from, aggregated over its cited screenshots.
public struct MemorySourceSummary: Sendable {
    public let count: Int
    public let earliest: Date?
    public let latest: Date?
    /// Application names with the number of cited screenshots from each, most frequent first.
    public let apps: [(name: String, count: Int)]
}

extension LibraryStore {
    public func sourceSummary(_ id: UUID) throws -> MemorySourceSummary {
        let rows = try database.run("""
            SELECT c.app_name AS app, count(*) AS n, min(c.captured_at) AS earliest, max(c.captured_at) AS latest
            FROM entry_sources s JOIN captures c ON c.id=s.capture_id WHERE s.entry_id=? GROUP BY c.app_name ORDER BY n DESC, app
            """, [id.uuidString])
        let apps = rows.compactMap { row in row["app"].flatMap { app in row["n"].flatMap(Int.init).map { (name: app, count: $0) } } }
        return MemorySourceSummary(count: apps.reduce(0) { $0 + $1.count },
                                   earliest: rows.compactMap { $0["earliest"].flatMap(Double.init) }.min().map(Date.init(timeIntervalSince1970:)),
                                   latest: rows.compactMap { $0["latest"].flatMap(Double.init) }.max().map(Date.init(timeIntervalSince1970:)),
                                   apps: apps)
    }

    /// Application names of the given screenshots, in first-seen order.
    public func sourceApps(_ ids: [UUID]) throws -> [String] {
        var names: [String] = []
        for id in ids.prefix(50) {
            if let name = try database.run("SELECT app_name FROM captures WHERE id=?", [id.uuidString]).first?["app_name"], !names.contains(name) { names.append(name) }
        }
        return names
    }
}

extension KnowledgeEntry {
    /// The body under a heading, up to the next heading of the same or a higher level. Nil when no heading matches.
    public func section(_ heading: String) -> String? {
        let wanted = heading.trimmingCharacters(in: .whitespaces).lowercased()
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        func level(_ line: Substring) -> Int? {
            let hashes = line.prefix { $0 == "#" }.count
            return (1...6).contains(hashes) && line.dropFirst(hashes).first == " " ? hashes : nil
        }
        guard let start = lines.firstIndex(where: { line in
            level(line) != nil && line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces).lowercased() == wanted
        }), let depth = level(lines[start]) else { return nil }
        let end = lines[(start + 1)...].firstIndex { level($0).map { $0 <= depth } ?? false } ?? lines.endIndex
        return lines[start..<end].joined(separator: "\n")
    }
}

extension KnowledgeEntry {
    /// What a reader sees of a line: citations dropped (their IDs travel in `sourceIDs`) and links shown as their labels
    /// (their targets travel in `links`). Scoring still reads the original line, so link targets and names keep matching.
    static func displayed(_ line: Substring) -> String {
        var text = String(line)
        text = text.replacingOccurrences(of: #"\s*[（(]?\s*(?:来源|截图来源|sources?|sourceIDs?)\s*[：:]\s*(?:(?:截图)?\s*`[0-9A-Fa-f-]{8,}`\s*(?:[（(][^（()）\n]*[）)])?[、,，;；\s]*)+[）)]?"#,
                                         with: "", options: [.regularExpression, .caseInsensitive])
        // The full stop that closed the citation would now follow the fact's own punctuation.
        text = text.replacingOccurrences(of: #"(?<=[。.！？!?；;])\s*。"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[，,、]\s*。"#, with: "。", options: .regularExpression)
        for link in Wikilink.parse(text).reversed() {
            guard let range = Range(link.range, in: text) else { continue }
            text.replaceSubrange(range, with: link.hasLabel ? link.label : ((link.target as NSString).lastPathComponent))
        }
        // Blinded annotations leave trailing spaces; a snippet shows the fact, not the padding.
        return text.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
    }

    /// The original lines behind a displayed passage, matched by their displayed text. A snippet or excerpt that starts or
    /// ends inside a line still shows that line.
    func shownLines(of shown: MemoryPassage) -> [Substring] {
        guard let passage = MemoryPassage.parse(body, sourceIDs: sourceIDs).first(where: { $0.ordinal == shown.ordinal }) else { return [] }
        let visible = shown.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return passage.text.split(separator: "\n").filter { line in
            let text = Self.displayed(line).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return false }
            let probe = min(text.count, 24)
            return visible.contains(text) || text.contains(visible) || visible.contains(text.prefix(probe)) || visible.contains(text.suffix(probe))
        }
    }

    static func displayed(_ passage: MemoryPassage) -> MemoryPassage {
        MemoryPassage(ordinal: passage.ordinal, text: passage.text.split(separator: "\n", omittingEmptySubsequences: false).map(displayed).joined(separator: "\n"),
                      startOffset: passage.startOffset, sourceIDs: passage.sourceIDs, eventTime: passage.eventTime,
                      triggers: passage.triggers, importance: passage.importance)
    }

    /// The lines that best answer a query, grouped by passage. Each line scores the IDF weight of the query words it
    /// contains (matching simple English inflections); passages rank by their best line, and within a long passage the
    /// highest-scoring lines are kept, in document order, up to `limit` characters. Empty when no line matches.
    func snippets(weights: [String: Double], count: Int, limit: Int) -> [MemoryPassage] {
        guard !weights.isEmpty else { return [] }
        // A fixed order keeps floating-point sums, and so ties between lines, identical from run to run.
        let stems = weights.keys.sorted().map { ($0, MemoryPassage.stem($0)) }
        func score(_ line: Substring) -> Double {
            let text = line.lowercased()
            return stems.reduce(0) { total, item in text.contains(item.1) ? total + weights[item.0]! : total }
        }
        let passages = MemoryPassage.parse(body, sourceIDs: sourceIDs).filter { $0.text.range(of: #"^\s*#{1,6}\s"#, options: .regularExpression) == nil }
        typealias ScoredLine = (text: Substring, score: Double, offset: Int)
        typealias ScoredPassage = (passage: MemoryPassage, best: Double, lines: [ScoredLine])
        var scored: [ScoredPassage] = []
        for passage in passages {
            var offset = 0
            var lines: [ScoredLine] = []
            for line in passage.text.split(separator: "\n", omittingEmptySubsequences: false) {
                lines.append((text: Substring(Self.displayed(line)), score: score(line), offset: offset))
                offset += line.count + 1
            }
            let best = lines.map { $0.score }.max() ?? 0
            if best > 0 { scored.append((passage: passage, best: best, lines: lines)) }
        }
        let ranked = scored.sorted { lhs, rhs in
            lhs.best != rhs.best ? lhs.best > rhs.best : lhs.passage.ordinal < rhs.passage.ordinal
        }
        return ranked.prefix(count).map { item -> MemoryPassage in
            let display = item.lines.map { String($0.text) }.joined(separator: "\n")
            guard display.count > limit else {
                return MemoryPassage(ordinal: item.passage.ordinal, text: display, startOffset: item.passage.startOffset,
                                     sourceIDs: item.passage.sourceIDs, eventTime: item.passage.eventTime,
                                     triggers: item.passage.triggers, importance: item.passage.importance)
            }
            var kept: [(text: Substring, score: Double, offset: Int)] = [], used = 0
            for line in item.lines.filter({ $0.score > 0 }).sorted(by: { $0.score > $1.score }) where kept.isEmpty || used + line.text.count + 1 <= limit {
                kept.append(line)
                used += line.text.count + 1
            }
            kept.sort { $0.offset < $1.offset }
            if kept.count == 1, kept[0].text.count > limit {
                // One long line: keep the window around its first matching word.
                let line = MemoryPassage(ordinal: item.passage.ordinal, text: String(kept[0].text), startOffset: item.passage.startOffset + kept[0].offset,
                                         sourceIDs: item.passage.sourceIDs, eventTime: item.passage.eventTime,
                                         triggers: item.passage.triggers, importance: item.passage.importance)
                return line.excerpt(query: weights.keys.sorted().joined(separator: " "), limit: limit)
            }
            return MemoryPassage(ordinal: item.passage.ordinal, text: kept.map { String($0.text) }.joined(separator: "\n"),
                                 startOffset: item.passage.startOffset + (kept.first?.offset ?? 0), sourceIDs: item.passage.sourceIDs,
                                 eventTime: item.passage.eventTime, triggers: item.passage.triggers, importance: item.passage.importance)
        }
    }
}
