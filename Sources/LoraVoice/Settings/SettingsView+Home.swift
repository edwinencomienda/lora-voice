import AppKit
@preconcurrency import AVFoundation
import LoraVoiceCore
import Observation
import SwiftUI

extension SettingsView {
    var setupIsComplete: Bool {
        settings.hasAssemblyAIApiKey && permissions.microphoneGranted && permissions.accessibilityGranted
    }

    var homeSection: some View {
        let history = settings.transcriptHistory
        let previewLimit = TranscriptHistoryRetention.recordingLimit
        let visible = history.prefix(showsAllHistory ? history.count : previewLimit)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                readinessRow
                    .homeGroup()

                Text("Activity")
                    .font(.headline)
                    .padding(.top, 10)
                activityRow
                    .padding(12)
                    .homeGroup()

                HStack {
                    Text("History")
                        .font(.headline)
                    Spacer()
                    if history.count > previewLimit {
                        Button(showsAllHistory ? "Show Recent" : "View All (\(history.count))") {
                            showsAllHistory.toggle()
                        }
                        .buttonStyle(.link)
                        .focusEffectDisabled()
                    } else if !history.isEmpty {
                        Text("\(history.count) recent")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }
                .padding(.top, 10)

                // A grouped Form measures every variable-height transcript on entry.
                LazyVStack(spacing: 0) {
                    historyContent(visible)
                }
                .homeGroup()

                if visible.count < history.count {
                    Button("View All \(history.count) Dictations") { showsAllHistory = true }
                        .frame(maxWidth: .infinity)
                }

                if !history.isEmpty {
                    Text("Keeps the latest 100 transcripts and the audio for the 10 most recent recordings, on this Mac only.")
                        .formFooterStyle()
                }
            }
            .padding(20)
        }
        .onDisappear { showsAllHistory = false }
    }

    // MARK: - Readiness

    /// A centered hero like the top of System Settings' General pane: icon, name, and one line
    /// saying whether Lora Voice is ready, with the shortcut shown as keycaps.
    private var readinessRow: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)

            Text("Lora Voice")
                .font(.system(size: 22, weight: .bold))

            if setupIsComplete {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Ready. Press")
                    KeyCapsView(shortcut: primaryShortcutDescription)
                    Text(shortcutModeHint)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            } else {
                Text(missingSetupSummary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Continue Setup…") { onShowSetupGuide() }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }

    private var shortcutModeHint: String {
        switch shortcutMode {
        case .toggle: return "anywhere to start, and again to stop."
        case .hold: return "and hold it while you speak."
        case .auto: return "to start and stop, or hold it while you speak."
        }
    }

    private var missingSetupSummary: String {
        var missing: [String] = []
        if !settings.hasAssemblyAIApiKey { missing.append("an AssemblyAI API key") }
        if !permissions.microphoneGranted { missing.append("microphone access") }
        if !permissions.accessibilityGranted { missing.append("Accessibility access") }
        return "Lora Voice still needs " + ListFormatter.localizedString(byJoining: missing) + "."
    }

    // MARK: - Activity

    private var activityRow: some View {
        let usage = settings.dictationUsage()
        let counts = settings.dictationCounts()
        let words = settings.dictationWords()
        return HStack(alignment: .top, spacing: 0) {
            statColumn("Today", seconds: usage.today, count: counts.today, words: words.today)
            Divider().padding(.horizontal, 14)
            statColumn("This week", seconds: usage.week, count: counts.week, words: words.week)
            Divider().padding(.horizontal, 14)
            statColumn("Last 30 days", seconds: usage.month, count: counts.month, words: words.month)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }

    private func statColumn(_ title: String, seconds: Double, count: Int, words: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(formatDictationDuration(seconds))
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text("\(count.formatted()) \(count == 1 ? "dictation" : "dictations") · \(words.formatted()) words")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func formatDictationDuration(_ seconds: Double) -> String {
        if seconds <= 0 { return "0 min" }
        if seconds < 60 { return "<1 min" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(Int(minutes.rounded())) min" }
        return String(format: "%.1f hr", minutes / 60)
    }

    // MARK: - History

    @ViewBuilder
    private func historyContent(_ history: ArraySlice<TranscriptHistoryItem>) -> some View {
        if history.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text("No dictations yet")
                    .font(.headline)
                HStack(spacing: 5) {
                    Text("Press")
                    KeyCapsView(shortcut: primaryShortcutDescription)
                    Text("in any app to start.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        } else {
            ForEach(history) { item in
                HistoryRow(
                    item: item,
                    newestID: history.first?.id,
                    historyPlayback: historyPlayback,
                    copyToClipboard: copyToClipboard,
                    deleteHistoryItem: deleteHistoryItem
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) {
                    if item.id != history.last?.id {
                        Divider().padding(.horizontal, 12)
                    }
                }
            }
        }
    }

    func copyToClipboard(_ text: String) {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("Copied to clipboard")
    }

    private func deleteHistoryItem(_ item: TranscriptHistoryItem) {
        if historyPlayback.playingItemID == item.id {
            historyPlayback.stop()
        }
        settings.deleteTranscriptHistoryItem(id: item.id)
    }
}

private extension View {
    func homeGroup() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return background(.quaternary.opacity(0.5), in: shape)
            .overlay { shape.strokeBorder(.quaternary).allowsHitTesting(false) }
    }
}

private struct HistoryRow: View {
    let item: TranscriptHistoryItem
    let newestID: UUID?
    let historyPlayback: HistoryPlaybackController
    let copyToClipboard: (String) -> Void
    let deleteHistoryItem: (TranscriptHistoryItem) -> Void

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @State private var hovered = false
    @State private var recording: URL?

    var body: some View {
        let isPlaying = historyPlayback.playingItemID == item.id
        let showsActions = isPlaying || hovered || voiceOverEnabled

        return VStack(alignment: .leading, spacing: 6) {
            Text(item.transcript.isEmpty ? "No transcript" : item.transcript)
                .foregroundStyle(item.transcript.isEmpty ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            if showsOriginal(item) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Original")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tertiary)
                    Text(item.rawTranscript)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if isPlaying {
                PlaybackProgress(playback: historyPlayback)
            }

            HStack(spacing: 8) {
                if let model = item.modelName, let provider = providerName(for: model) {
                    Text(provider)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                        .fixedSize()
                        .accessibilityLabel("Provider: \(provider)")
                        .help(model)
                }

                Text(historyMetadata(item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(2)

                Spacer(minLength: 8)

                // Reserve space for four 24-point buttons and three 2-point gaps.
                if showsActions {
                    HStack(spacing: 2) {
                        historyIconButton("doc.on.doc", help: "Copy") {
                            copyToClipboard(item.transcript)
                        }
                        .disabled(item.transcript.isEmpty)
                        historyIconButton(isPlaying ? "stop.fill" : "play.fill", help: isPlaying ? "Stop" : "Play recording") {
                            if let recording { historyPlayback.toggle(itemID: item.id, url: recording) }
                        }
                        .disabled(recording == nil)
                        historyIconButton("folder", help: "Show in Finder") {
                            if let recording { NSWorkspace.shared.activateFileViewerSelecting([recording]) }
                        }
                        .disabled(recording == nil)
                        historyIconButton("trash", help: "Delete") {
                            deleteHistoryItem(item)
                        }
                    }
                } else {
                    Color.clear.frame(width: 102, height: 22)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onDisappear { hovered = false }
        // Adding a recording can evict older audio while its transcript stays visible.
        .task(id: newestID) {
            let path = item.recordingPath
            let url = await Task.detached(priority: .utility) {
                Self.recordingURL(for: path)
            }.value
            guard !Task.isCancelled, recording != url else { return }
            recording = url
        }
        .contextMenu {
            Button("Copy") { copyToClipboard(item.transcript) }
                .disabled(item.transcript.isEmpty)
            Button("Copy Original") { copyToClipboard(item.rawTranscript) }
                .disabled(item.rawTranscript.isEmpty)
            Divider()
            Button(isPlaying ? "Stop" : "Play Recording") {
                if let recording { historyPlayback.toggle(itemID: item.id, url: recording) }
            }
            .disabled(recording == nil)
            Button("Show in Finder") {
                if let recording { NSWorkspace.shared.activateFileViewerSelecting([recording]) }
            }
            .disabled(recording == nil)
            Divider()
            Button("Delete", role: .destructive) { deleteHistoryItem(item) }
        }
    }

    private func historyIconButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }

    /// Show AssemblyAI's output only when the pasted text meaningfully differs from it
    /// (ignoring a trailing period removed from a single sentence).
    private func showsOriginal(_ item: TranscriptHistoryItem) -> Bool {
        guard !item.rawTranscript.isEmpty else { return false }
        func normalized(_ text: String) -> String {
            var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            while value.hasSuffix(".") { value.removeLast() }
            return value
        }
        return normalized(item.rawTranscript) != normalized(item.transcript)
    }

    // Preserve historical provider labels from saved dictation model names.
    private func providerName(for model: String) -> String? {
        guard let suffix = model.range(of: " Dictation"), suffix.lowerBound != model.startIndex else { return nil }
        return String(model[..<suffix.lowerBound])
    }

    private func historyMetadata(_ item: TranscriptHistoryItem) -> String {
        var parts: [String] = []
        if Calendar.current.isDateInToday(item.createdAt) {
            parts.append(item.createdAt.formatted(date: .omitted, time: .shortened))
        } else {
            parts.append(item.createdAt.formatted(date: .abbreviated, time: .shortened))
        }
        if let audio = item.audioDurationSeconds {
            parts.append(formatAudioDuration(audio))
        }
        if item.totalToPasteMilliseconds > 0 {
            parts.append("pasted in \(item.totalToPasteMilliseconds.formatted()) ms")
        }
        return parts.joined(separator: " · ")
    }

    /// Recording length: "3.2s" for short clips, "1m 04s" beyond a minute.
    private func formatAudioDuration(_ seconds: Double) -> String {
        if seconds < 60 {
            return String(format: "%.1fs", seconds)
        }
        let whole = Int(seconds.rounded())
        return String(format: "%dm %02ds", whole / 60, whole % 60)
    }

    nonisolated private static func recordingURL(for storedPath: String) -> URL? {
        let path = FileLocations.currentPath(forStoredRecordingPath: storedPath)
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
            return nil
        }
        return URL(fileURLWithPath: path)
    }
}

private struct PlaybackProgress: View {
    let playback: HistoryPlaybackController

    var body: some View {
        ProgressView(value: playback.progress)
            .progressViewStyle(.linear)
            .controlSize(.small)
    }
}

/// Owns a single `AVPlayer` so only one transcript recording plays at a time: starting a new
/// one (or replaying the same item) stops the previous, and `progress` drives a per-row bar.
@MainActor
@Observable
final class HistoryPlaybackController {
    private(set) var playingItemID: UUID?
    private(set) var progress: Double = 0

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    /// Play if idle/another item is playing; pressing the currently-playing item stops it.
    func toggle(itemID: UUID, url: URL) {
        if playingItemID == itemID {
            stop()
        } else {
            play(itemID: itemID, url: url)
        }
    }

    private func play(itemID: UUID, url: URL) {
        stop()

        let player = AVPlayer(url: url)
        self.player = player
        playingItemID = itemID
        progress = 0

        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self, let duration = player.currentItem?.duration.seconds,
                  duration.isFinite, duration > 0 else { return }
            MainActor.assumeIsolated {
                self.progress = min(1, max(0, time.seconds / duration))
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }

        player.play()
    }

    func stop() {
        if let timeObserver {
            player?.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.pause()
        player = nil
        playingItemID = nil
        progress = 0
    }
}
