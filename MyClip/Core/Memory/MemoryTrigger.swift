import Foundation

/// A curated fact recalled by a trigger phrase, before any lexical search happens.
public struct TriggerRecallHit: Sendable {
    public let memory: KnowledgeEntry
    public let fact: MemoryPassage
    public let trigger: String
    public let importance: Int?
}

enum TriggerRecallConstants {
    /// A trigger phrase must cover this share of its own words to count as a strong match.
    static let threshold = 0.65
    static let limit = 3
    static let neutralImportance = 5
}

/// Lexical trigger matching. Latin phrases match whole words; phrases containing CJK match anywhere, since those
/// scripts do not separate words with spaces.
enum TriggerMatcher {
    static func match(message: String, triggers: [String]) -> (trigger: String, score: Double)? {
        let normalized = message.lowercased()
        let words = Set(normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        var best: (trigger: String, score: Double)?
        for trigger in triggers {
            let score: Double
            if containsCJK(trigger) {
                score = normalized.contains(trigger) ? 1 : 0
            } else {
                let parts = trigger.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                guard !parts.isEmpty else { continue }
                score = Double(parts.filter(words.contains).count) / Double(parts.count)
            }
            guard score >= TriggerRecallConstants.threshold, score > (best?.score ?? 0) else { continue }
            best = (trigger, score)
        }
        return best
    }

    private static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
                || (0x4E00...0x9FFF).contains(scalar.value) || (0xAC00...0xD7AF).contains(scalar.value)
        }
    }
}

extension LibraryStore {
    /// Curated facts whose trigger phrases match the message. Only the root files qualify, matching the tier that
    /// receives bounded automatic context; daily notes and archived pages stay behind explicit search.
    public func triggerRecall(message: String, limit: Int = 3) throws -> [TriggerRecallHit] {
        try synchronizeMemoryFiles()
        let limit = min(max(limit, 1), TriggerRecallConstants.limit)
        let roots = MemoryLayout.rootFiles
        let placeholders = roots.map { _ in "?" }.joined(separator: ",")
        let rows = try database.run("""
            SELECT e.*, p.ordinal, p.triggers FROM entries e
            JOIN memory_files f ON f.id=e.id
            JOIN memory_passages p ON p.entry_id=e.id
            WHERE f.path IN (\(placeholders)) AND p.triggers<>''
            """, roots)
        var best: [String: TriggerRecallHit] = [:]
        for row in rows {
            guard let ordinal = row["ordinal"].flatMap(Int.init), let stored = row["triggers"] else { continue }
            let triggers = Self.decodeTriggers(stored)
            guard let match = TriggerMatcher.match(message: message, triggers: triggers) else { continue }
            let memory = try entry(row)
            guard let fact = MemoryPassage.parse(memory.body, sourceIDs: memory.sourceIDs).first(where: { $0.ordinal == ordinal }) else { continue }
            let hit = TriggerRecallHit(memory: memory, fact: KnowledgeEntry.displayed(fact), trigger: match.trigger, importance: fact.importance)
            if let existing = best[memory.id.uuidString],
               (existing.importance ?? TriggerRecallConstants.neutralImportance) >= (hit.importance ?? TriggerRecallConstants.neutralImportance) { continue }
            best[memory.id.uuidString] = hit
        }
        return Array(best.values.sorted { lhs, rhs in
            let left = lhs.importance ?? TriggerRecallConstants.neutralImportance, right = rhs.importance ?? TriggerRecallConstants.neutralImportance
            return left != right ? left > right : lhs.memory.relativePath < rhs.memory.relativePath
        }.prefix(limit))
    }

    private static func decodeTriggers(_ stored: String) -> [String] {
        guard let data = stored.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }
}
