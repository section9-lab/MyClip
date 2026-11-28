import Foundation

/// Resource bundle for the prompt files. Keeping them in their own target lets the repository root stay the source of
/// truth while SwiftPM still copies the Markdown and JSON into the app.
public enum PromptBundle {
    public static var resources: URL {
        Bundle.module.resourceURL ?? Bundle.module.bundleURL
    }
}
