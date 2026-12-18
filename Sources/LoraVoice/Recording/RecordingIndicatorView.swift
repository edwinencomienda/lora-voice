import LoraVoiceCore
import SwiftUI

struct RecordingIndicatorView: View {
    @ObservedObject var status: RecordingStatus
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    var onSizeChange: ((CGSize) -> Void)?

    static let compactHeight: CGFloat = 32
    static let baseSize = CGSize(width: 80, height: compactHeight)
    private static let idleSize = CGSize(width: 48, height: compactHeight)
    static let shadowMargin: CGFloat = 20
    // Saved drag positions refer to the canvas origin. Keep its existing geometry
    // so the recorder stays anchored at the same top center after the redesign.
    static let canvasSize = CGSize(width: 276, height: 112)

    private var currentSize: CGSize {
        settings.alwaysShowMiniRecorder && status.phase == .idle ? Self.idleSize : Self.baseSize
    }

    var body: some View {
        let charcoal = Color(red: 0.15, green: 0.14, blue: 0.13)
        let dark = colorScheme == .dark
        let panel = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content
            .foregroundStyle(dark ? Color.white : charcoal)
            .frame(width: currentSize.width, height: currentSize.height)
            .background {
                panel.fill(dark ? charcoal : Color.white)
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            }
            .overlay {
                panel.strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: currentSize)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(indicatorAccessibilityLabel)
            .padding(.top, Self.shadowMargin)
            .frame(width: Self.canvasSize.width, height: Self.canvasSize.height, alignment: .top)
            .onChange(of: currentSize, initial: true) { _, size in onSizeChange?(size) }
    }

    @ViewBuilder
    private var content: some View {
        switch status.phase {
        case .idle:
            Image(systemName: "mic.fill")
                .font(.system(size: 13, weight: .semibold))
                .opacity(isHovering ? 1 : 0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
                .help("Click to record · drag to move")
        case .recording:
            RecordingWaveform(level: status.audioLevel)
                .id(status.recordingRunID)
                .help(status.microphoneName)
        case .preparingModel, .transcribing:
            ProgressView()
                .controlSize(.mini)
                .help(indicatorAccessibilityLabel)
        }
    }

    private var indicatorAccessibilityLabel: String {
        switch status.phase {
        case .idle: return "Microphone idle"
        case .recording: return "Recording"
        case .preparingModel: return "Preparing voice model"
        case .transcribing: return "Transcribing"
        }
    }
}

private struct RecordingWaveform: View {
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: level == 0 || reduceMotion)) { tick in
            let time = reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<9, id: \.self) { index in
                    let height = WaveformLevel.barHeight(index: index, level: level, time: time)
                    Capsule()
                        .frame(width: 3, height: height)
                        .animation(reduceMotion ? nil : .easeOut(duration: level == 0 ? 0.09 : 0.07), value: height)
                }
            }
        }
    }
}
