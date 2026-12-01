import Foundation

enum HandoffPrompt {
    static let limit = 6_000

    static func make(job: ClipJob, captures: [ClipCapture], changedPaths: [String], deletedCount: Int, completedAt: Date,
                     lint: MemoryLintReport = MemoryLintReport(), rolledBack: [String] = []) -> String {
        var result = PromptLibrary.render("handoff/blocks#header", [
            "jobID": job.id.uuidString,
            "agent": job.agent.rawValue,
            "completedAt": completedAt.ISO8601Format()
        ])
        if let start = captures.map(\.date).min(), let end = captures.map(\.date).max() {
            result += "\n" + PromptLibrary.render("handoff/blocks#range", [
                "start": start.ISO8601Format(),
                "end": end.ISO8601Format()
            ])
        }
        result += "\n" + PromptLibrary.render("handoff/blocks#source-ids", [
            "sourceIDs": job.sourceIDs.map(\.uuidString).joined(separator: ", ")
        ])
        result += "\n" + PromptLibrary.render("handoff/blocks#result", [
            "changedCount": String(changedPaths.count),
            "deletedCount": String(deletedCount)
        ])
        for path in changedPaths.sorted() {
            let line = "\n" + PromptLibrary.render("handoff/blocks#updated", ["path": path])
            guard result.utf8.count + line.utf8.count <= 4_000 else {
                result += "\n" + PromptLibrary.text("handoff/blocks#omitted")
                break
            }
            result += line
        }
        // Cap problems are the agent's to fix, never the user's: the instruction travels with the handoff until the page is split.
        let mandatory = rolledBack.map { PromptLibrary.render("handoff/blocks#rolled-back", ["path": $0]) } + lint.mandatoryLines
        if !mandatory.isEmpty {
            result += "\n" + PromptLibrary.text("handoff/blocks#mandatory-header")
            for line in mandatory {
                let text = "\n" + PromptLibrary.render("handoff/blocks#row", ["text": line])
                guard result.utf8.count + text.utf8.count <= limit else { break }
                result += text
            }
        }
        // Vault checks ride along so the next run can repair structure while it has the files open.
        if !lint.isEmpty {
            result += "\n" + PromptLibrary.text("handoff/blocks#hints-header")
            for line in lint.lines {
                let text = "\n" + PromptLibrary.render("handoff/blocks#row", ["text": line])
                guard result.utf8.count + text.utf8.count <= limit else {
                    result += "\n" + PromptLibrary.text("handoff/blocks#hints-omitted")
                    break
                }
                result += text
            }
        }
        return result
    }
}

// Diagnostic data stays in MemoryLintReport; wording for the next Agent run lives with the prompts.
extension MemoryLintReport {
    /// Instructions the next run has to follow before writing, unlike the soft `lines`.
    public var mandatoryLines: [String] {
        let maxBodyKB = String(MemoryDocument.maxBodyBytes / 1000)
        let threeQuartersKB = String(MemoryDocument.maxBodyBytes * 3 / 4 / 1000)
        return invalidFiles.map {
            PromptLibrary.render("handoff/blocks#invalid-file", ["path": $0, "maxBodyKB": maxBodyKB])
        } + mustSplit.map {
            PromptLibrary.render("handoff/blocks#must-split", ["path": $0, "maxBodyKB": maxBodyKB, "threeQuartersKB": threeQuartersKB])
        }
    }

    /// Lines for the organizing prompt's handoff record.
    public var lines: [String] {
        var result: [String] = []
        func add(_ name: String, _ list: [String], extra: [String: String] = [:]) {
            guard !list.isEmpty else { return }
            var values = extra
            values["list"] = list.joined(separator: "；")
            result.append(PromptLibrary.render(name, values))
        }
        // Stale state and secrets lead: they are wrong now, the rest is structure.
        add("handoff/lint-lines#sensitive", sensitive)
        add("handoff/lint-lines#expired", expired)
        add("handoff/lint-lines#unknown-citations", unknownCitations)
        add("handoff/lint-lines#broken-links", brokenLinks)
        add("handoff/lint-lines#unlinked-mentions", unlinkedMentions)
        add("handoff/lint-lines#candidate-entities", candidateEntities)
        add("handoff/lint-lines#oversized", oversized)
        add("handoff/lint-lines#hubs", hubs)
        add("handoff/lint-lines#long-lines", longLines, extra: ["excerptLimit": String(RecallConstants.excerptLimit)])
        add("handoff/lint-lines#misfiled", misfiled)
        return result
    }
}
