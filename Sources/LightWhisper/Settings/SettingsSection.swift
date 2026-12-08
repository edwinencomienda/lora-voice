import Foundation
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case home
    case assemblyAI
    case vocabulary
    case shortcuts
    case microphone
    case audio
    case appearance
    case advanced
    case textReplacements

    var id: String { rawValue }

    /// Posted to ask an open Settings window to jump to a specific section.
    /// The target section's raw value is carried in `userInfo["section"]`.
    static let navigateNotification = Notification.Name("SettingsSectionNavigate")

    /// Sections shown in the sidebar, grouped like System Settings. Text Replacement is hidden for
    /// now; its view and saved data stay in place so it can be restored later.
    static let sidebarGroups: [[SettingsSection]] = [
        [.home],
        [.assemblyAI, .vocabulary, .shortcuts],
        [.microphone, .audio, .appearance, .advanced],
    ]

    var title: String {
        switch self {
        case .home: return "Home"
        case .assemblyAI: return "AssemblyAI"
        case .vocabulary: return "Vocabulary"
        case .shortcuts: return "Shortcuts"
        case .microphone: return "Microphone"
        case .audio: return "Sound"
        case .appearance: return "Appearance"
        case .advanced: return "Advanced"
        case .textReplacements: return "Text Replacement"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .assemblyAI: return "waveform"
        case .vocabulary: return "character.book.closed.fill"
        case .shortcuts: return "command"
        case .microphone: return "mic.fill"
        case .audio: return "speaker.wave.2.fill"
        case .appearance: return "paintbrush.fill"
        case .advanced: return "gearshape.fill"
        case .textReplacements: return "arrow.left.arrow.right"
        }
    }

    /// Tile color behind the sidebar glyph.
    var tint: Color {
        switch self {
        case .home: return .blue
        case .assemblyAI: return .indigo
        case .vocabulary: return .orange
        case .shortcuts: return Color(nsColor: .systemGray)
        case .microphone: return .red
        case .audio: return .pink
        case .appearance: return .teal
        case .advanced: return Color(nsColor: .systemGray)
        case .textReplacements: return .purple
        }
    }

    /// Extra words the sidebar search matches, so "key" finds AssemblyAI and "hotkey" finds Shortcuts.
    var searchKeywords: [String] {
        switch self {
        case .home: return ["history", "activity", "stats", "transcripts", "status"]
        case .assemblyAI: return ["api key", "key", "topic", "model", "language", "account"]
        case .vocabulary: return ["words", "names", "jargon", "terms", "spelling"]
        case .shortcuts: return ["hotkey", "keyboard", "toggle", "hold", "escape", "trigger"]
        case .microphone: return ["mic", "input", "device", "gain", "volume", "warm"]
        case .audio: return ["sound effects", "volume", "mute", "music", "ducking"]
        case .appearance: return ["theme", "dark", "light", "indicator", "recorder", "pill"]
        case .advanced: return ["login", "startup", "permissions", "accessibility", "recordings", "tail", "setup"]
        case .textReplacements: return ["replace"]
        }
    }

    func matches(_ query: String) -> Bool {
        let query = query.lowercased()
        return title.lowercased().contains(query) || searchKeywords.contains { $0.contains(query) }
    }
}
