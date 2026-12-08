import AppKit
import SwiftUI

// MARK: - Icon tile

/// A System Settings–style rounded tile with a white glyph. A fixed frame keeps every glyph
/// optically centered and every row's label aligned, whatever the symbol's natural width.
struct SettingsIconTile: View {
    let systemName: String
    let tint: Color
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(tint.gradient)
            )
            .accessibilityHidden(true)
    }
}

// MARK: - Key caps

/// Renders a shortcut description like "⌥Space" or "R⌘" as a row of keycaps.
struct KeyCapsView: View {
    let shortcut: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(Self.parts(of: shortcut).enumerated()), id: \.offset) { _, part in
                Text(part)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .padding(.horizontal, 7)
                    .frame(minWidth: 24, minHeight: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .shadow(color: .black.opacity(0.12), radius: 0, y: 1)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shortcut)
    }

    /// Splits modifier glyphs (optionally prefixed with L/R for side) from the key name.
    static func parts(of description: String) -> [String] {
        let modifierGlyphs: Set<Character> = ["⌘", "⌥", "⌃", "⇧"]
        var parts: [String] = []
        var index = description.startIndex
        while index < description.endIndex {
            let char = description[index]
            let next = description.index(after: index)
            if (char == "L" || char == "R"), next < description.endIndex, modifierGlyphs.contains(description[next]) {
                parts.append(String(description[index...next]))
                index = description.index(after: next)
            } else if modifierGlyphs.contains(char) {
                parts.append(String(char))
                index = next
            } else {
                parts.append(String(description[index...]))
                break
            }
        }
        return parts.isEmpty ? [description] : parts
    }
}

// MARK: - API key field

/// State of the saved AssemblyAI key as last checked against AssemblyAI.
enum APIKeyCheckState: Equatable {
    case idle
    case checking
    case valid
    case invalid
    case unverified(String)
}

/// Secure field with a show/hide toggle. Used by setup and Settings so both look the same.
struct APIKeyField: View {
    @Binding var key: String
    var prompt: String = "Paste your AssemblyAI API key"
    @State private var revealed = false

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if revealed {
                    TextField("API key", text: $key, prompt: Text(prompt))
                } else {
                    SecureField("API key", text: $key, prompt: Text(prompt))
                }
            }
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: revealed ? .monospaced : .default))
            .autocorrectionDisabled()

            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help(revealed ? "Hide API key" : "Show API key")
            .accessibilityLabel(revealed ? "Hide API key" : "Show API key")
        }
    }
}

/// One-line result of the last key check.
struct APIKeyStatusLabel: View {
    let state: APIKeyCheckState
    let hasKey: Bool

    var body: some View {
        Group {
            switch state {
            case .checking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking with AssemblyAI…")
                }
                .foregroundStyle(.secondary)
            case .valid:
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .invalid:
                Label("AssemblyAI didn't accept this key", systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
            case .unverified(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            case .idle:
                if hasKey {
                    Label("Saved", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Label("No API key yet", systemImage: "circle.dashed")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .lineLimit(2)
    }
}

// MARK: - Form footers

extension View {
    /// Keeps multi-line footers leading-aligned under the section header, as in System Settings.
    func formFooterLayout() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
    }

    func formFooterStyle() -> some View {
        font(.caption)
            .foregroundStyle(.secondary)
            .formFooterLayout()
    }
}

// MARK: - Toast

/// A small transient confirmation ("Copied") shown at the bottom of the Settings detail pane.
struct ToastView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - Links

enum AssemblyAILinks {
    static let apiKeys = URL(string: "https://www.assemblyai.com/dashboard/api-keys")!
    static let signUp = URL(string: "https://www.assemblyai.com/dashboard/signup")!
    static let dictationDocs = URL(string: "https://www.assemblyai.com/docs/dictation")!
    static let pricing = URL(string: "https://www.assemblyai.com/pricing")!
}
