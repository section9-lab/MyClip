import Foundation
import MyClipPrompts

/// Prompt bodies live as Markdown in `Resources/Prompts`. This type only loads and renders them, so the Swift sources
/// contain no prompt prose.
enum PromptLibrary {
    /// SwiftPM lays a resource bundle out as `Contents/Resources`, `Resources`, or a flat directory depending on the
    /// build. Pick the first candidate that holds a known prompt file.
    private static let directory: URL = {
        let root = PromptBundle.resources
        let candidates = [
            root,
            root.appendingPathComponent("Resources", isDirectory: true),
            root.appendingPathComponent("Prompts", isDirectory: true),
            root.appendingPathComponent("Resources/Prompts", isDirectory: true),
            root.appendingPathComponent("Contents/Resources", isDirectory: true),
            root.appendingPathComponent("Contents/Resources/Resources", isDirectory: true),
            root.appendingPathComponent("Contents/Resources/Prompts", isDirectory: true),
            root.appendingPathComponent("Contents/Resources/Resources/Prompts", isDirectory: true)
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("shared/sandbox.md").path) } ?? candidates[0]
    }()

    static func text(_ name: String) -> String {
        let parts = name.split(separator: "#", maxSplits: 1).map(String.init)
        let file = parts[0].hasSuffix(".md") ? parts[0] : parts[0] + ".md"
        let url = directory.appendingPathComponent(file)
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("Missing prompt file: \(name) in \(directory.path); exists=\(FileManager.default.fileExists(atPath: url.path))")
        }
        let whole = strippingFrontMatter(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard parts.count == 2 else { return whole }
        return section(parts[1], in: whole)
    }

    /// Fragments are stored as `## name` sections. Only fragment files use this; body files keep their own Markdown
    /// headings and are read whole.
    private static func section(_ name: String, in text: String) -> String {
        let marker = "## \(name)"
        var collecting = false
        var lines: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line == marker { collecting = true; continue }
            if collecting, line.hasPrefix("## ") { break }
            if collecting { lines.append(String(line)) }
        }
        let result = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        Swift.precondition(!result.isEmpty, "Missing section \(name)")
        return result
    }

    static func render(_ name: String, _ values: [String: String]) -> String {
        var result = text(name)
        for (key, value) in values {
            result = result.replacingOccurrences(of: "{{\(key)}}", with: value)
        }
        if let range = result.range(of: #"\{\{[A-Za-z0-9_]+\}\}"#, options: .regularExpression) {
            preconditionFailure("Unfilled placeholder \(result[range]) in \(name)")
        }
        return result
    }

    static func json(_ name: String) -> [[String: Any]] {
        let file = name.hasSuffix(".json") ? name : name + ".json"
        let url = directory.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            preconditionFailure("Missing or invalid prompt JSON: \(name)")
        }
        return rows
    }

    private static func strippingFrontMatter(_ text: String) -> String {
        guard text.hasPrefix("---\n"),
              let end = text.range(of: "\n---\n", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) else {
            return text
        }
        return String(text[end.upperBound...])
    }
}
