import Foundation

/// What the user usually dictates about. Sent to AssemblyAI Dictation as `stt_prompt`, which
/// describes the situation so the recognizer picks context-appropriate words (e.g. "Kubernetes"
/// over "Cooper Netties"). Separate from vocabulary (`keyterms_prompt`) and the rewrite instruction.
enum DictationTopic: String, CaseIterable, Identifiable {
    case general
    case softwareEngineering
    case business
    case customerSupport
    case salesMarketing
    case medical
    case legal
    case education
    case custom

    static let defaultTopic: DictationTopic = .softwareEngineering
    /// Dictation's documented `stt_prompt` cap.
    static let maxPromptCharacters = 6000

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .general: return "General (no topic)"
        case .softwareEngineering: return "Software engineering"
        case .business: return "Business & email"
        case .customerSupport: return "Customer support"
        case .salesMarketing: return "Sales & marketing"
        case .medical: return "Medical"
        case .legal: return "Legal"
        case .education: return "Education"
        case .custom: return "Custom…"
        }
    }

    /// Describes the situation, not instructions (per AssemblyAI's prompting guidance).
    /// `nil` for `.general` and `.custom`; custom text comes from settings.
    var preset: String? {
        switch self {
        case .general, .custom:
            return nil
        case .softwareEngineering:
            return "A software engineer dictating messages, code review comments, commit messages, and instructions for AI coding tools, mentioning programming languages, frameworks, libraries, APIs, CLI commands, file names, and cloud services."
        case .business:
            return "A professional dictating business emails, chat messages, and meeting notes about clients, projects, invoices, and schedules."
        case .customerSupport:
            return "A customer support agent dictating replies to customer tickets and chats about accounts, orders, billing, and troubleshooting steps."
        case .salesMarketing:
            return "A sales and marketing professional dictating follow-up emails, proposals, and campaign notes about leads, pricing, and deals."
        case .medical:
            return "A clinician dictating patient visit notes that mention symptoms, diagnoses, medications, and dosages."
        case .legal:
            return "A lawyer dictating legal correspondence and case notes that mention parties, contracts, clauses, and court filings."
        case .education:
            return "A teacher or student dictating lesson notes, assignments, and study summaries."
        }
    }
}
