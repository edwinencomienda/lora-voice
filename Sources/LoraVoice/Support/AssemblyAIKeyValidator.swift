import Foundation

/// Checks an AssemblyAI API key with a lightweight, non-billable request (list one transcript).
/// The key is sent only to AssemblyAI over HTTPS and is never logged.
enum AssemblyAIKeyValidator {
    enum Result: Equatable {
        case valid
        case invalid
        /// Couldn't reach AssemblyAI or got an unexpected status; the key may still be fine.
        case unverified(String)
    }

    private static let endpoint = URL(string: "https://api.assemblyai.com/v2/transcript?limit=1")!

    static func validate(_ rawKey: String) async -> Result {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return .invalid }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue(key, forHTTPHeaderField: "Authorization")

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .unverified("Unexpected response from AssemblyAI.")
            }
            switch http.statusCode {
            case 200..<300:
                return .valid
            case 401, 403:
                return .invalid
            default:
                return .unverified("AssemblyAI returned HTTP \(http.statusCode).")
            }
        } catch {
            return .unverified("Couldn't reach AssemblyAI. Check your connection.")
        }
    }
}
