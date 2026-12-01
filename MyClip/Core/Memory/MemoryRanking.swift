import Foundation

/// Fixed ranking constants. Chosen once, not tuned per library: RRF ranks, a 30-day half-life and a bounded
/// importance multiplier keep the ordering explainable without a query-time model call.
enum RecallConstants {
    /// RRF's rank offset; 60 is the value used by the original reciprocal-rank-fusion paper and QMD.
    static let rrfK = 60.0
    /// Share of the fused score from the page's whole-text rank; the rest comes from its best paragraph rank.
    static let pageWeight = 0.6
    static let passageWeight = 0.4
    /// Snippet budget per result: passages, and characters per passage.
    static let passagesPerHit = 2
    static let excerptLimit = 300
    /// Dated daily notes lose half their weight every 30 days; curated files never decay.
    static let decayHalfLifeDays = 30.0
    /// MMR relevance bias (λ): higher keeps more of the pure ranking, lower favors diversity.
    static let mmrLambda = 0.7
    static let mmrPoolFactor = 3
    static let mmrPoolFloor = 20
    static let importanceNeutral = 5
}

enum MemoryRanking {
    /// Dated Daily pages decay; root files, Wiki pages and undated notes stay evergreen.
    static func recency(path: String, observedAt: Date?, updatedAt: Date, now: Date = Date()) -> Double {
        guard path.hasPrefix("Daily/") else { return 1 }
        let date = pathDate(path) ?? observedAt ?? updatedAt
        let days = max(0, now.timeIntervalSince(date)) / 86_400
        return pow(0.5, days / RecallConstants.decayHalfLifeDays)
    }

    /// The date written in a daily note's filename (`Daily/2026/09/20/2026-09-20-14-topic.md`).
    static func pathDate(_ path: String) -> Date? {
        let name = (path as NSString).lastPathComponent
        guard let range = name.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: String(name[range]))
    }

    /// Bounded so an annotation cannot outrank a much better lexical match: 0.8 at 1, 1.0 at 5 (absent), 1.25 at 10.
    static func importance(_ value: Int?) -> Double {
        let level = min(max(value ?? RecallConstants.importanceNeutral, 1), 10)
        return min(1.25, max(0.8, 1 + Double(level - RecallConstants.importanceNeutral) * 0.05))
    }
}
