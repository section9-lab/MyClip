import Foundation

public enum TaskPrompt {
    /// The task-discovery response contract, quoted into the legacy prompt's own turn
    /// so the organizing agent returns task leads in the same response it edits Memory files in.
    public static var responseContract: String { PromptLibrary.text("shared/tasks#response-contract") }

    public static func context(tasks: [WorkTask]) -> String {
        let rows = tasks.prefix(200).map { ["taskID": $0.id.uuidString, "title": $0.title, "project": $0.project, "status": $0.status.rawValue, "statusAsOf": ($0.statusObservedAt ?? $0.updatedAt).ISO8601Format()] }
        let json = String(decoding: (try? JSONEncoder().encode(rows)) ?? Data("[]".utf8), as: UTF8.self)
        return PromptLibrary.render("shared/tasks#context", ["json": json])
    }

    public static func discoveryPrompt(memories: [KnowledgeEntry], tasks: [WorkTask]) -> String {
        let rows = memories.map { ["memoryID": $0.id.uuidString, "path": $0.relativePath, "title": $0.title] }
        let json = String(decoding: (try? JSONEncoder().encode(rows)) ?? Data("[]".utf8), as: UTF8.self)
        return PromptLibrary.render("generation/task-discovery", [
            "context": context(tasks: tasks),
            "memories": json
        ])
    }

    public static func memoryCatalog(_ memories: [KnowledgeEntry]) -> String {
        let rows = memories.map { ["memoryID": $0.id.uuidString, "path": $0.relativePath, "title": $0.title] }
        return PromptLibrary.render("shared/tasks#memory-catalog", [
            "json": String(decoding: (try? JSONEncoder().encode(rows)) ?? Data("[]".utf8), as: UTF8.self)
        ])
    }

    public static func repairPrompt(stage: TaskIngestion, captures: [ClipCapture], memories: [KnowledgeEntry], tasks: [WorkTask],
                                    ocrTexts: [UUID: String] = [:]) -> String {
        let sources = captures.map { capture in
            var metadata = [
                "sourceID": capture.id.uuidString,
                "app": capture.appName,
                "date": capture.date.ISO8601Format()
            ]
            if let text = ocrTexts[capture.id] {
                metadata["quoted"] = String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
                return PromptLibrary.render("generation/sources#repair-text", metadata)
            }
            return PromptLibrary.render("generation/sources#repair", metadata)
        }.joined(separator: "\n")
        return PromptLibrary.render("generation/task-repair", [
            "responseContract": responseContract,
            "context": context(tasks: tasks),
            "memoryCatalog": memoryCatalog(memories),
            "sources": sources,
            "error": stage.error ?? PromptLibrary.text("shared/defaults#task-repair-error"),
            "response": String(stage.response.prefix(64_000))
        ])
    }
}
