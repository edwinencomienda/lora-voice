import Foundation

extension Bundle {
    /// Resolves the SwiftPM resource bundle in a way that works both in a packaged `.app`
    /// and in `swift run`/tests.
    ///
    /// In a signed/notarized `.app` the resource bundle must live in `Contents/Resources`
    /// (the only location code signing allows nested content). SwiftPM's generated
    /// `Bundle.module` accessor only looks at the `.app` root and a hardcoded local build
    /// path, so it traps at launch on any machine other than the build host. We resolve
    /// `Contents/Resources/<bundle>` first and fall back to `.module` for development.
    static let lightWhisperResources: Bundle = {
        let bundleName = "LightWhisper_LightWhisper.bundle"
        if let resourceURL = Bundle.main.resourceURL,
           let bundle = Bundle(url: resourceURL.appendingPathComponent(bundleName)) {
            return bundle
        }
        return .module
    }()
}
