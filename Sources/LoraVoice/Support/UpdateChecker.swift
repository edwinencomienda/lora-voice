import AppKit
import LoraVoiceCore

/// Checks GitHub for a newer Lora Voice release. It only reads the latest release's tag and
/// never downloads or installs anything: "Download" opens the release page, where the signed,
/// notarized DMG lives. Automatic checks run at most once a day, and only when something
/// already happens (launch, opening the menu or Settings), so there are no timers at idle.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle, checking, upToDate, failed
        case available(AppVersion)
    }

    @Published private(set) var state: State = .idle

    /// This build's version, or nil for an unbundled development binary (`make run`), which
    /// has no Info.plist and so never checks automatically.
    static let currentVersion: AppVersion? = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        .flatMap(AppVersion.init)

    private let repo = "edwinencomienda/lora-voice"
    private let lastCheckKey = "lastUpdateCheck"

    private init() {}

    var availableVersion: AppVersion? {
        if case .available(let version) = state { return version }
        return nil
    }

    var isChecking: Bool { state == .checking }

    /// The release page for a version. Built from the parsed version, never from a URL in the
    /// API response, so a tampered response can't send the user somewhere else.
    func releasePage(for version: AppVersion) -> URL {
        URL(string: "https://github.com/\(repo)/releases/tag/v\(version)")!
    }

    /// Runs a check if automatic checks are on and the last one is more than a day old.
    func checkIfDue() {
        guard AppSettings.shared.checkForUpdates, Self.currentVersion != nil, state != .checking else { return }
        let last = PreferencesStore.shared.object(forKey: lastCheckKey) as? Date
        guard UpdateCheckPolicy.isDue(lastCheck: last, now: Date()) else { return }
        Task { await check() }
    }

    /// "Check for Updates…": checks now and reports the result in an alert.
    func checkNowAndReport() {
        Task {
            await check()
            showResultAlert()
        }
    }

    /// Opens the release page for the available version, if there is one.
    func openAvailableRelease() {
        guard let version = availableVersion else { return }
        NSWorkspace.shared.open(releasePage(for: version))
    }

    /// Checks now; the result lands in `state`.
    func check() async {
        guard state != .checking else { return }
        state = .checking
        do {
            let latest = try await fetchLatestVersion()
            PreferencesStore.shared.set(Date(), forKey: lastCheckKey)
            if let current = Self.currentVersion, latest > current {
                state = .available(latest)
            } else {
                state = .upToDate
            }
        } catch {
            print("Lora Voice: update check failed: \(error.localizedDescription)")
            state = .failed
        }
    }

    private func fetchLatestVersion() async throws -> AppVersion {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LoraVoice/\(Self.currentVersion?.description ?? "dev")", forHTTPHeaderField: "User-Agent")
        // Ephemeral: no cookies, cache or credentials stored.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        struct Release: Decodable { let tag_name: String }
        guard let version = AppVersion(try JSONDecoder().decode(Release.self, from: data).tag_name) else {
            throw URLError(.cannotParseResponse)
        }
        return version
    }

    private func showResultAlert() {
        let alert = NSAlert()
        let current = Self.currentVersion?.description ?? "a development build"
        switch state {
        case .available(let version):
            alert.messageText = "Lora Voice \(version) is available"
            alert.informativeText = "You have \(current). Download the new version from GitHub, "
                + "then drag it to Applications to replace this one. Your settings and history are kept."
            alert.addButton(withTitle: "Download")
            alert.addButton(withTitle: "Later")
        case .upToDate:
            alert.messageText = "Lora Voice is up to date"
            alert.informativeText = "\(current) is the latest version."
        default:
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = "Check your internet connection and try again."
        }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            openAvailableRelease()
        }
    }
}
