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
                panel.fill(dark ? Color(white: 0.04) : Color.white)
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            }
            .overlay {
                panel.strokeBorder(dark ? Color.white.opacity(0.22) : Color.black.opacity(0.10), lineWidth: dark ? 1 : 0.5)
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
            Group {
                switch settings.waveformStyle {
                case .springBars: RecordingWaveform(level: status.audioLevel)
                case .flowingWave: FlowingWaveform(level: status.audioLevel)
                }
            }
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
    @State private var springs = WaveformSprings()

    var body: some View {
        // Keeps ticking through silence so the springs can settle.
        TimelineView(.animation(paused: reduceMotion)) { tick in
            let heights = springs.heights(level: level, at: tick.date, still: reduceMotion)
            HStack(spacing: 3) {
                ForEach(heights.indices, id: \.self) { index in
                    Capsule()
                        .frame(width: 5, height: heights[index])
                }
            }
        }
    }
}

/// Spring positions carried between timeline frames.
private final class WaveformSprings {
    private var bars = [SpringBar](repeating: SpringBar(), count: 7)
    private var lastDate: Date?

    func heights(level: Double, at date: Date, still: Bool) -> [Double] {
        if still {
            return bars.indices.map { WaveformLevel.barTarget(index: $0, level: level, time: 0) }
        }
        let elapsed = lastDate.map { date.timeIntervalSince($0) } ?? 0
        lastDate = date
        let time = date.timeIntervalSinceReferenceDate
        for index in bars.indices {
            bars[index].advance(toward: WaveformLevel.barTarget(index: index, level: level, time: time), by: elapsed)
        }
        return bars.map(\.height)
    }
}

private struct FlowingWaveform: View {
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var smoother = LevelSmoother()

    var body: some View {
        // Keeps ticking through silence so the line can ease flat.
        TimelineView(.animation(paused: reduceMotion)) { tick in
            let amplitude = reduceMotion ? level : smoother.value(toward: level, at: tick.date)
            let time = reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                // The second, fainter line travels the other way.
                for (scale, opacity, speed) in [(1.0, 1.0, 9.0), (0.55, 0.35, -6.0)] {
                    var line = Path()
                    for x in 0...Int(size.width) {
                        let envelope = pow(sin(.pi * Double(x) / size.width), 2)
                        let wave = sin(Double(x) * 0.24 - time * speed)
                        let point = CGPoint(x: Double(x), y: size.height / 2 + wave * 9 * amplitude * scale * envelope)
                        if x == 0 { line.move(to: point) } else { line.addLine(to: point) }
                    }
                    context.opacity = opacity
                    context.stroke(line, with: .foreground, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                }
            }
            .frame(width: 56, height: 24)
        }
    }
}

/// Eases the meter between audio updates: quick to rise, slower to fall.
private final class LevelSmoother {
    private var current = 0.0
    private var lastDate: Date?

    func value(toward level: Double, at date: Date) -> Double {
        let elapsed = min(lastDate.map { date.timeIntervalSince($0) } ?? 0, 0.05)
        lastDate = date
        current += (level - current) * min(1, max(0, elapsed) * (level > current ? 28 : 14))
        return current
    }
}
