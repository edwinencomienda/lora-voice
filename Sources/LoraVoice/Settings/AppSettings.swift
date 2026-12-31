import LoraVoiceCore
import AppKit
import AudioToolbox
@preconcurrency import AVFoundation
import Carbon
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import IOKit
import SwiftUI

/// One calendar day of dictation activity, used to draw the menu bar's 7-day graphs.
struct DailyDictationStat: Identifiable {
    let date: Date
    let seconds: Double
    let count: Int

    var id: Date { date }
}

/// How long Lora Voice keeps the microphone open after a recording ends. This keeps
/// the next recording fast without storing idle audio. `never` preserves the old behavior.
enum MicrophoneWarmDuration: Int, CaseIterable, Identifiable {
    case never = 0
    case oneMinute = 1
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case oneHour = 60

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .never: return "Never"
        case .oneMinute: return "1 min"
        case .fiveMinutes: return "5 min"
        case .fifteenMinutes: return "15 min"
        case .thirtyMinutes: return "30 min"
        case .oneHour: return "1 hour"
        }
    }

    var timeInterval: TimeInterval {
        TimeInterval(rawValue * 60)
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let appAppearanceKey = "appAppearance"
    private let soundVolumeKey = "soundEffectVolume"
    private let waveformStyleKey = "waveformStyle"
    private let soundEffectSetKey = "soundEffectSet"
    private let lastTranscriptKey = "lastTranscript"
    private let lastRawTranscriptKey = "lastRawTranscript"
    private let lastRecordingPathKey = "lastRecordingPath"
    private let lastTranscriptionMillisecondsKey = "lastTranscriptionMilliseconds"
    private let lastTotalToPasteMillisecondsKey = "lastTotalToPasteMilliseconds"
    private let transcriptHistoryKey = "transcriptHistory"
    private let dictationUsageByDayKey = "dictationUsageByDay"
    private let dictationCountByDayKey = "dictationCountByDay"
    private let dictationWordsByDayKey = "dictationWordsByDay"
    private let vocabularyKey = "vocabulary"
    private let vocabularyEnabledKey = "vocabularyEnabled"
    private let textReplacementsKey = "textReplacements"
    private let systemAudioWhileRecordingKey = "systemAudioWhileRecording"
    private let dictationTopicKey = "dictationTopic"
    private let dictationCustomTopicKey = "dictationCustomTopic"
    private let systemAudioLowerPercentKey = "systemAudioLowerPercent"
    private let micInputBoostEnabledKey = "micInputBoostEnabled"
    private let microphoneWarmDurationMinutesKey = "microphoneWarmDurationMinutes"
    private let autoGainEnabledKey = "autoGainEnabled"
    private let recordingIndicatorOriginXKey = "recordingIndicatorOriginX"
    private let recordingIndicatorOriginYKey = "recordingIndicatorOriginY"
    private let recordingIndicatorFollowsCursorKey = "recordingIndicatorFollowsCursor"
    private let alwaysShowMiniRecorderKey = "alwaysShowMiniRecorder"
    private let checkForUpdatesKey = "checkForUpdates"
    private let assemblyAIApiKeyAccount = "assemblyAIApiKey"
    private let hasCompletedOnboardingKey = "hasCompletedOnboarding"
    private let recordingTailMillisecondsKey = "recordingTailMilliseconds"
    private let useNearbyTextKey = "useNearbyText"
    private let contextAwarePasteKey = "contextAwarePaste"
    private let learnWordsFromHistoryKey = "learnWordsFromHistory"
    private let removedLearnedTermsKey = "removedLearnedTerms"

    var appAppearance: AppAppearance {
        get {
            guard let rawValue = PreferencesStore.shared.string(forKey: appAppearanceKey),
                  let appearance = AppAppearance(rawValue: rawValue) else {
                return .system
            }

            return appearance
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue.rawValue, forKey: appAppearanceKey)
        }
    }

    /// When on, the recording indicator appears just above the mouse cursor (centered on it)
    /// each time it shows, flipping below / clamping to stay on screen — instead of using the
    /// saved/default position. Off by default.
    var recordingIndicatorFollowsCursor: Bool {
        get {
            PreferencesStore.shared.bool(forKey: recordingIndicatorFollowsCursorKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: recordingIndicatorFollowsCursorKey)
        }
    }

    /// Transcribe on this Mac with TinyASR instead of AssemblyAI. Off by default.
    var offlineMode: Bool {
        get { PreferencesStore.shared.bool(forKey: "offlineMode") }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: "offlineMode")
            NotificationCenter.default.post(name: Self.offlineModeDidChange, object: nil)
        }
    }

    static let offlineModeDidChange = Notification.Name("OfflineModeDidChange")

    /// Offline mode needs no key.
    var canDictate: Bool { offlineMode || hasAssemblyAIApiKey }

    var livePreview: Bool {
        get { PreferencesStore.shared.bool(forKey: "livePreview") }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: "livePreview")
        }
    }

    var waveformStyle: WaveformStyle {
        get {
            PreferencesStore.shared.string(forKey: waveformStyleKey).flatMap(WaveformStyle.init) ?? .flowingWave
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue.rawValue, forKey: waveformStyleKey)
        }
    }

    /// Keep a small mic pill on screen at all times. When not recording it shows as a compact pill
    /// you can click to start recording; while recording it expands into the normal indicator and
    /// collapses back to the pill on stop. Off by default.
    var alwaysShowMiniRecorder: Bool {
        get {
            PreferencesStore.shared.bool(forKey: alwaysShowMiniRecorderKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: alwaysShowMiniRecorderKey)
        }
    }

    /// Check GitHub for a newer release at most once a day. On by default; only the latest
    /// release's version number is fetched, nothing about the user is sent.
    var checkForUpdates: Bool {
        get {
            PreferencesStore.shared.object(forKey: checkForUpdatesKey) as? Bool ?? true
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: checkForUpdatesKey)
        }
    }

    @MainActor
    func applyAppearance() {
        if let appearanceName = appAppearance.nsAppearanceName {
            NSApp.appearance = NSAppearance(named: appearanceName)
        } else {
            NSApp.appearance = nil
        }
    }

    /// Short tail by default: with 20 ms AudioQueue buffers, 25 ms guarantees the in-flight
    /// buffer finishes and drains without clipping the final syllable while minimizing stop
    /// latency. Users can adjust it in Settings → Advanced.
    static let defaultRecordingTailMilliseconds = 25

    /// How long to keep capturing audio after the user stops, so a fast final word isn't
    /// clipped. Stored in milliseconds; clamped to a sane 0–2000 ms range.
    var recordingTailMilliseconds: Int {
        get {
            guard PreferencesStore.shared.object(forKey: recordingTailMillisecondsKey) != nil else {
                return Self.defaultRecordingTailMilliseconds
            }

            return PreferencesStore.shared.integer(forKey: recordingTailMillisecondsKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(min(2000, max(0, newValue)), forKey: recordingTailMillisecondsKey)
        }
    }

    var systemAudioWhileRecording: SystemAudioSetting {
        get {
            guard let rawValue = PreferencesStore.shared.string(forKey: systemAudioWhileRecordingKey),
                  let setting = SystemAudioSetting(rawValue: rawValue) else {
                return .off
            }

            return setting
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue.rawValue, forKey: systemAudioWhileRecordingKey)
        }
    }

    var systemAudioLowerPercent: Int {
        get {
            guard PreferencesStore.shared.object(forKey: systemAudioLowerPercentKey) != nil else {
                return 30
            }

            return PreferencesStore.shared.integer(forKey: systemAudioLowerPercentKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(min(100, max(0, newValue)), forKey: systemAudioLowerPercentKey)
        }
    }

    /// Software automatic gain: normalize quiet captured audio up toward a consistent
    /// speech level before transcription (what superwhisper calls AutoGain). On by default.
    var autoGainEnabled: Bool {
        get {
            guard PreferencesStore.shared.object(forKey: autoGainEnabledKey) != nil else { return true }
            return PreferencesStore.shared.bool(forKey: autoGainEnabledKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: autoGainEnabledKey)
        }
    }

    /// Raise the microphone input volume to 100% while recording, restoring the
    /// original level afterwards. On by default.
    var micInputBoostEnabled: Bool {
        get {
            guard PreferencesStore.shared.object(forKey: micInputBoostEnabledKey) != nil else { return true }
            return PreferencesStore.shared.bool(forKey: micInputBoostEnabledKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: micInputBoostEnabledKey)
        }
    }

    var microphoneWarmDuration: MicrophoneWarmDuration {
        get {
            guard let duration = MicrophoneWarmDuration(rawValue: PreferencesStore.shared.integer(forKey: microphoneWarmDurationMinutesKey)) else {
                return .never
            }
            return duration
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue.rawValue, forKey: microphoneWarmDurationMinutesKey)
        }
    }

    var soundVolume: Double {
        get {
            guard PreferencesStore.shared.object(forKey: soundVolumeKey) != nil else {
                return 0.5
            }

            return PreferencesStore.shared.double(forKey: soundVolumeKey)
        }
        set {
            objectWillChange.send()
            // Up to 2.0 (200%) so the cue can be boosted above the source level.
            PreferencesStore.shared.set(min(AppSettings.maxSoundVolume, max(0, newValue)), forKey: soundVolumeKey)
        }
    }

    static let maxSoundVolume = 2.0

    var soundEffectSet: SoundEffectSet {
        get {
            SoundEffectSet.saved(PreferencesStore.shared.integer(forKey: soundEffectSetKey))
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue.rawValue, forKey: soundEffectSetKey)
        }
    }

    var lastTranscript: String? {
        get {
            PreferencesStore.shared.string(forKey: lastTranscriptKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: lastTranscriptKey)
        }
    }

    var lastRawTranscript: String? {
        get {
            PreferencesStore.shared.string(forKey: lastRawTranscriptKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: lastRawTranscriptKey)
        }
    }

    var lastRecordingPath: String? {
        get {
            PreferencesStore.shared.string(forKey: lastRecordingPathKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: lastRecordingPathKey)
        }
    }

    var lastTranscriptionMilliseconds: Int? {
        get {
            guard PreferencesStore.shared.object(forKey: lastTranscriptionMillisecondsKey) != nil else { return nil }
            return PreferencesStore.shared.integer(forKey: lastTranscriptionMillisecondsKey)
        }
        set {
            objectWillChange.send()
            if let newValue {
                PreferencesStore.shared.set(newValue, forKey: lastTranscriptionMillisecondsKey)
            } else {
                PreferencesStore.shared.removeObject(forKey: lastTranscriptionMillisecondsKey)
            }
        }
    }

    var lastTotalToPasteMilliseconds: Int? {
        get {
            guard PreferencesStore.shared.object(forKey: lastTotalToPasteMillisecondsKey) != nil else { return nil }
            return PreferencesStore.shared.integer(forKey: lastTotalToPasteMillisecondsKey)
        }
        set {
            objectWillChange.send()
            if let newValue {
                PreferencesStore.shared.set(newValue, forKey: lastTotalToPasteMillisecondsKey)
            } else {
                PreferencesStore.shared.removeObject(forKey: lastTotalToPasteMillisecondsKey)
            }
        }
    }

    private let persistenceQueue = DispatchQueue(label: "com.loravoice.settings-persistence", qos: .utility)
    private var cachedTranscriptHistory: [TranscriptHistoryItem]?
    private var cachedVocabulary: [String]?
    private var cachedTextReplacements: [TextReplacement]?

    var transcriptHistory: [TranscriptHistoryItem] {
        get {
            if let cachedTranscriptHistory {
                return cachedTranscriptHistory
            }
            guard let data = PreferencesStore.shared.data(forKey: transcriptHistoryKey),
                  let items = try? JSONDecoder().decode([TranscriptHistoryItem].self, from: data) else {
                cachedTranscriptHistory = []
                return []
            }

            cachedTranscriptHistory = items
            return items
        }
        set {
            let limitedItems = TranscriptHistoryRetention.retainNewest(newValue)
            cachedTranscriptHistory = limitedItems
            learnedTermAnalysis = LearnedTerms.Cache() // Discard deleted history immediately.
            learnedTermsCache = nil
            objectWillChange.send()
            persistTranscriptHistory(limitedItems)
        }
    }

    private func persistTranscriptHistory(_ items: [TranscriptHistoryItem]) {
        let key = transcriptHistoryKey
        persistenceQueue.async {
            if let data = try? JSONEncoder().encode(items) {
                PreferencesStore.shared.set(data, forKey: key)
            }
        }
    }

    func saveTranscriptHistoryItem(_ item: TranscriptHistoryItem) {
        let limitedItems = TranscriptHistoryRetention.retainNewest(
            [item] + transcriptHistory.filter { $0.id != item.id }
        )
        cachedTranscriptHistory = limitedItems
        learnedTermsCache = nil
        objectWillChange.send()

        let defaults = PreferencesStore.shared
        defaults.set(item.transcript, forKey: lastTranscriptKey)
        defaults.set(item.rawTranscript, forKey: lastRawTranscriptKey)
        defaults.set(item.recordingPath, forKey: lastRecordingPathKey)
        defaults.set(item.transcriptionMilliseconds, forKey: lastTranscriptionMillisecondsKey)
        defaults.set(item.totalToPasteMilliseconds, forKey: lastTotalToPasteMillisecondsKey)
        persistTranscriptHistory(limitedItems)
    }

    /// Persists a completed dictation's stats and history in a single `objectWillChange` burst
    /// instead of firing ~11 separate SwiftUI invalidations after every paste.
    func recordCompletedDictation(audioDuration: TimeInterval, item: TranscriptHistoryItem, at date: Date = Date()) {
        let key = dictationUsageDayKey(for: date)
        let defaults = PreferencesStore.shared

        if audioDuration > 0 {
            var usageByDay = dictationUsageByDay
            usageByDay[key, default: 0] += audioDuration
            defaults.set(pruneDictationUsage(usageByDay, now: date), forKey: dictationUsageByDayKey)
        }

        var countByDay = dictationCountByDay
        countByDay[key, default: 0] += 1
        defaults.set(pruneDictationCounts(countByDay, now: date), forKey: dictationCountByDayKey)

        let words = Self.wordCount(in: item.transcript)
        if words > 0 {
            var wordsByDay = dictationWordsByDay
            wordsByDay[key, default: 0] += words
            defaults.set(pruneDictationCounts(wordsByDay, now: date), forKey: dictationWordsByDayKey)
        }

        saveTranscriptHistoryItem(item)
    }

    func deleteTranscriptHistoryItem(id: TranscriptHistoryItem.ID) {
        transcriptHistory = transcriptHistory.filter { $0.id != id }
    }

    /// Adds a completed recording to the cumulative usage totals. This is intentionally
    /// separate from transcript history because history is capped to the latest 100 items.
    func recordDictationDuration(_ seconds: TimeInterval, at date: Date = Date()) {
        guard seconds > 0 else { return }

        var usageByDay = dictationUsageByDay
        let key = dictationUsageDayKey(for: date)
        usageByDay[key, default: 0] += seconds
        dictationUsageByDay = pruneDictationUsage(usageByDay, now: date)
    }

    /// Adds a completed, non-empty dictation to the cumulative count totals.
    func recordDictationCount(at date: Date = Date()) {
        var countByDay = dictationCountByDay
        let key = dictationUsageDayKey(for: date)
        countByDay[key, default: 0] += 1
        dictationCountByDay = pruneDictationCounts(countByDay, now: date)
    }

    /// Adds the words from a completed dictation to the cumulative word totals.
    func recordDictationWords(for text: String, at date: Date = Date()) {
        let words = Self.wordCount(in: text)
        guard words > 0 else { return }
        var wordsByDay = dictationWordsByDay
        let key = dictationUsageDayKey(for: date)
        wordsByDay[key, default: 0] += words
        dictationWordsByDay = pruneDictationCounts(wordsByDay, now: date)
    }

    /// Splits on whitespace the same way the recording pipeline counts words.
    static func wordCount(in text: String) -> Int {
        text.split { $0 == " " || $0 == "\n" || $0 == "\t" }.count
    }

    /// Total recorded audio time in each window, backed by cumulative per-day counters.
    func dictationUsage(now: Date = Date()) -> (today: Double, week: Double, month: Double) {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? startOfToday
        let last30Days = calendar.date(byAdding: .day, value: -30, to: now) ?? startOfToday

        var today = 0.0, week = 0.0, month = 0.0
        for (key, seconds) in dictationUsageByDay {
            guard seconds > 0, let day = dictationUsageDate(from: key) else { continue }
            if day >= last30Days { month += seconds }
            if day >= startOfWeek { week += seconds }
            if day >= startOfToday { today += seconds }
        }
        return (today, week, month)
    }

    /// Total completed dictations in each window, backed by cumulative per-day counters.
    func dictationCounts(now: Date = Date()) -> (today: Int, week: Int, month: Int) {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? startOfToday
        let last30Days = calendar.date(byAdding: .day, value: -30, to: now) ?? startOfToday

        var today = 0, week = 0, month = 0
        for (key, count) in dictationCountByDay {
            guard count > 0, let day = dictationUsageDate(from: key) else { continue }
            if day >= last30Days { month += count }
            if day >= startOfWeek { week += count }
            if day >= startOfToday { today += count }
        }
        return (today, week, month)
    }

    /// Total words dictated in each window, backed by cumulative per-day counters.
    func dictationWords(now: Date = Date()) -> (today: Int, week: Int, month: Int) {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? startOfToday
        let last30Days = calendar.date(byAdding: .day, value: -30, to: now) ?? startOfToday

        var today = 0, week = 0, month = 0
        for (key, words) in dictationWordsByDay {
            guard words > 0, let day = dictationUsageDate(from: key) else { continue }
            if day >= last30Days { month += words }
            if day >= startOfWeek { week += words }
            if day >= startOfToday { today += words }
        }
        return (today, week, month)
    }

    /// Per-day dictation time (seconds) and count for the last 7 calendar days, oldest first
    /// and including today. Days with no activity report zero so the menu graph always shows
    /// a full week of bars.
    func dictationStatsLast7Days(now: Date = Date()) -> [DailyDictationStat] {
        let calendar = Calendar.current
        let usage = dictationUsageByDay
        let counts = dictationCountByDay
        let startOfToday = calendar.startOfDay(for: now)
        return (0..<7).reversed().map { offset in
            let day = calendar.date(byAdding: .day, value: -offset, to: startOfToday) ?? startOfToday
            let key = dictationUsageDayKey(for: day)
            return DailyDictationStat(date: day, seconds: usage[key] ?? 0, count: counts[key] ?? 0)
        }
    }

    private var dictationUsageByDay: [String: Double] {
        get {
            guard let data = PreferencesStore.shared.data(forKey: dictationUsageByDayKey),
                  let usage = try? JSONDecoder().decode([String: Double].self, from: data) else {
                return seedDictationUsageFromHistory()
            }

            return usage
        }
        set {
            objectWillChange.send()
            if let data = try? JSONEncoder().encode(newValue) {
                PreferencesStore.shared.set(data, forKey: dictationUsageByDayKey)
            }
        }
    }

    private func seedDictationUsageFromHistory() -> [String: Double] {
        var usageByDay: [String: Double] = [:]
        for item in transcriptHistory {
            guard let seconds = item.audioDurationSeconds, seconds > 0 else { continue }
            usageByDay[dictationUsageDayKey(for: item.createdAt), default: 0] += seconds
        }
        return pruneDictationUsage(usageByDay)
    }

    private var dictationCountByDay: [String: Int] {
        get {
            guard let data = PreferencesStore.shared.data(forKey: dictationCountByDayKey),
                  let counts = try? JSONDecoder().decode([String: Int].self, from: data) else {
                return seedDictationCountsFromHistory()
            }

            return counts
        }
        set {
            objectWillChange.send()
            if let data = try? JSONEncoder().encode(newValue) {
                PreferencesStore.shared.set(data, forKey: dictationCountByDayKey)
            }
        }
    }

    private func seedDictationCountsFromHistory() -> [String: Int] {
        var countByDay: [String: Int] = [:]
        for item in transcriptHistory {
            countByDay[dictationUsageDayKey(for: item.createdAt), default: 0] += 1
        }
        return pruneDictationCounts(countByDay)
    }

    private var dictationWordsByDay: [String: Int] {
        get {
            guard let data = PreferencesStore.shared.data(forKey: dictationWordsByDayKey),
                  let words = try? JSONDecoder().decode([String: Int].self, from: data) else {
                return seedDictationWordsFromHistory()
            }

            return words
        }
        set {
            objectWillChange.send()
            if let data = try? JSONEncoder().encode(newValue) {
                PreferencesStore.shared.set(data, forKey: dictationWordsByDayKey)
            }
        }
    }

    private func seedDictationWordsFromHistory() -> [String: Int] {
        var wordsByDay: [String: Int] = [:]
        for item in transcriptHistory {
            let words = Self.wordCount(in: item.transcript)
            guard words > 0 else { continue }
            wordsByDay[dictationUsageDayKey(for: item.createdAt), default: 0] += words
        }
        return pruneDictationCounts(wordsByDay)
    }

    private func pruneDictationUsage(_ usageByDay: [String: Double], now: Date = Date()) -> [String: Double] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -370, to: now) ?? now
        return usageByDay.filter { key, seconds in
            guard seconds > 0, let day = dictationUsageDate(from: key) else { return false }
            return day >= cutoff
        }
    }

    private func pruneDictationCounts(_ countByDay: [String: Int], now: Date = Date()) -> [String: Int] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -370, to: now) ?? now
        return countByDay.filter { key, count in
            guard count > 0, let day = dictationUsageDate(from: key) else { return false }
            return day >= cutoff
        }
    }

    private func dictationUsageDayKey(for date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    private func dictationUsageDate(from key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    var vocabulary: [String] {
        get {
            if let cachedVocabulary {
                return cachedVocabulary
            }
            let stored = PreferencesStore.shared.stringArray(forKey: vocabularyKey) ?? []
            cachedVocabulary = stored
            return stored
        }
        set {
            cachedVocabulary = newValue
            learnedTermsCache = nil
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: vocabularyKey)
        }
    }

    /// Master switch for the vocabulary. When off, the saved words are kept (still editable)
    /// but not applied by the local post-recognition correction pass. On by default.
    var vocabularyEnabled: Bool {
        get {
            guard PreferencesStore.shared.object(forKey: vocabularyEnabledKey) != nil else { return true }
            return PreferencesStore.shared.bool(forKey: vocabularyEnabledKey)
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: vocabularyEnabledKey)
        }
    }

    /// The vocabulary actually applied to transcription — empty when the toggle is off.
    var activeVocabulary: [String] {
        vocabularyEnabled ? vocabulary : []
    }

    // MARK: - Learned words

    /// Learn uncommon words (names, products, jargon) from history and send them to AssemblyAI as
    /// key terms (`LearnedTerms`). On by default.
    var learnWordsFromHistory: Bool {
        get { PreferencesStore.shared.object(forKey: learnWordsFromHistoryKey) as? Bool ?? true }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: learnWordsFromHistoryKey)
        }
    }

    /// Learned words the user removed; never learned again.
    var removedLearnedTerms: [String] {
        get { PreferencesStore.shared.stringArray(forKey: removedLearnedTermsKey) ?? [] }
        set {
            learnedTermsCache = nil
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: removedLearnedTermsKey)
        }
    }

    private var learnedTermAnalysis = LearnedTerms.Cache()
    private var learnedTermsCache: [String]?

    /// Uncommon words from history (see `LearnedTerms`), worked out on first use after a change.
    /// Shown in Settings → Vocabulary even when learning is off, so the switch shows what it does.
    @MainActor
    var learnedTerms: [String] {
        if let learnedTermsCache { return learnedTermsCache }
        let terms = learnedTermAnalysis.extract(
            from: transcriptHistory.map(\.transcript),
            uncertain: transcriptHistory.map { $0.diagnostics?.provider?.uncertainTerms ?? [] },
            excluding: vocabulary + removedLearnedTerms,
            isKnownWord: NameAwareCase.isKnownWord
        )
        learnedTermsCache = terms
        return terms
    }

    /// What's sent to AssemblyAI as key terms: the vocabulary first, then learned words. Learned
    /// words are hints only: `VocabularyCorrector` uses `activeVocabulary` alone.
    @MainActor
    var speechKeyterms: [String] {
        learnWordsFromHistory ? activeVocabulary + learnedTerms : activeVocabulary
    }

    func removeLearnedTerm(_ term: String) {
        guard !removedLearnedTerms.contains(where: { $0.caseInsensitiveCompare(term) == .orderedSame }) else { return }
        removedLearnedTerms.append(term)
    }

    // MARK: - Text before the cursor

    /// Send a little of the text before the cursor, and the last few dictations, to AssemblyAI as
    /// part of the `stt_prompt` hint (`STTPrompt`). Secrets are removed first. On by default.
    var useNearbyText: Bool {
        get { PreferencesStore.shared.object(forKey: useNearbyTextKey) as? Bool ?? true }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: useNearbyTextKey)
        }
    }

    /// Add a leading space and fix the first letter's case to fit the text before the cursor
    /// (`ContextAwarePaste`). Stays on this Mac. On by default.
    var contextAwarePaste: Bool {
        get { PreferencesStore.shared.object(forKey: contextAwarePasteKey) as? Bool ?? true }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: contextAwarePasteKey)
        }
    }

    /// User-defined transcript corrections ("misheard text" → "desired text"), applied
    /// to every transcript after vocabulary correction. Stored as JSON in UserDefaults.
    var textReplacements: [TextReplacement] {
        get {
            if let cachedTextReplacements {
                return cachedTextReplacements
            }
            guard let data = PreferencesStore.shared.data(forKey: textReplacementsKey),
                  let replacements = try? JSONDecoder().decode([TextReplacement].self, from: data)
            else {
                cachedTextReplacements = []
                return []
            }
            cachedTextReplacements = replacements
            return replacements
        }
        set {
            cachedTextReplacements = newValue
            objectWillChange.send()
            PreferencesStore.shared.set(try? JSONEncoder().encode(newValue), forKey: textReplacementsKey)
        }
    }

    var assemblyAIApiKey: String {
        get {
            EncryptedKeyStore.get(account: assemblyAIApiKeyAccount) ?? ""
        }
        set {
            objectWillChange.send()
            EncryptedKeyStore.set(newValue, account: assemblyAIApiKeyAccount)
        }
    }

    /// AssemblyAI Dictation topic (sent as `stt_prompt`). Defaults to software engineering.
    var dictationTopic: DictationTopic {
        get {
            guard let rawValue = PreferencesStore.shared.string(forKey: dictationTopicKey),
                  let topic = DictationTopic(rawValue: rawValue) else {
                return DictationTopic.defaultTopic
            }

            return topic
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue.rawValue, forKey: dictationTopicKey)
        }
    }

    /// Free-text topic used when `dictationTopic` is `.custom`.
    var dictationCustomTopic: String {
        get {
            PreferencesStore.shared.string(forKey: dictationCustomTopicKey) ?? ""
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: dictationCustomTopicKey)
        }
    }

    /// The `stt_prompt` to send, or `nil` for no topic (General, or an empty custom topic).
    var dictationTopicPrompt: String? {
        let text: String
        if dictationTopic == .custom {
            text = dictationCustomTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            text = dictationTopic.preset ?? ""
        }
        return text.isEmpty ? nil : String(text.prefix(DictationTopic.maxPromptCharacters))
    }

    /// Set once the first-run setup window has been completed or dismissed, so it isn't shown
    /// again on every launch. Setup still reopens automatically while no API key is saved.
    var hasCompletedOnboarding: Bool {
        get { PreferencesStore.shared.bool(forKey: hasCompletedOnboardingKey) }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue, forKey: hasCompletedOnboardingKey)
        }
    }

    /// Whether an AssemblyAI API key has been saved.
    var hasAssemblyAIApiKey: Bool {
        !assemblyAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var recordingIndicatorOrigin: NSPoint? {
        get {
            guard PreferencesStore.shared.object(forKey: recordingIndicatorOriginXKey) != nil,
                  PreferencesStore.shared.object(forKey: recordingIndicatorOriginYKey) != nil else {
                return nil
            }

            return NSPoint(
                x: PreferencesStore.shared.double(forKey: recordingIndicatorOriginXKey),
                y: PreferencesStore.shared.double(forKey: recordingIndicatorOriginYKey)
            )
        }
        set {
            objectWillChange.send()
            guard let newValue else {
                PreferencesStore.shared.removeObject(forKey: recordingIndicatorOriginXKey)
                PreferencesStore.shared.removeObject(forKey: recordingIndicatorOriginYKey)
                return
            }

            PreferencesStore.shared.set(newValue.x, forKey: recordingIndicatorOriginXKey)
            PreferencesStore.shared.set(newValue.y, forKey: recordingIndicatorOriginYKey)
        }
    }
}
