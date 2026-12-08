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

struct RecordingIndicatorView: View {
    @ObservedObject var status: RecordingStatus
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.colorScheme) private var colorScheme
    /// How many transcript lines the indicator currently shows (1…maxLiveLines). Tracks the
    /// current wrap count so the panel only grows when text actually needs the space.
    @State private var liveTranscriptLineCount = 1
    /// Hover state for the always-on idle mic pill.
    @State private var isHoveringPill = false
    /// Called when the pill's size changes, so the window knows where the pill is for clicks.
    var onSizeChange: ((CGSize) -> Void)?

    /// The indicator hugs its text, so the space after the text always matches the space before
    /// the waveform. It never grows past `compactMaxWidth`; longer live text wraps instead.
    private static let compactMaxWidth: CGFloat = 236
    private static let compactMinWidth: CGFloat = 120
    private static let compactHorizontalPadding: CGFloat = 14
    private static let compactSpacing: CGFloat = 10
    private static let compactVisualizerWidth: CGFloat = 23
    private static let compactVisualizerHeight: CGFloat = 20
    private static let compactWaveformMaxBarHeight: CGFloat = 18
    private static let compactVisualizerTopPadding = (compactHeight - compactVisualizerHeight) / 2
    private static let compactTextTopPadding = (compactHeight - liveLineHeight) / 2
    private static let compactFontSize: CGFloat = 12
    /// Half the one-line height, so the one-line pill is a capsule.
    static let compactCornerRadius: CGFloat = 20
    /// Always-on idle pill length along the layout axis. Its thickness matches the recording
    /// indicator's so the pill grows into the recorder without changing height.
    static let idlePillLength: CGFloat = 76
    static let compactHeight: CGFloat = 40
    /// One live transcript line at 12pt; each extra line adds this to the card height.
    private static let liveLineHeight: CGFloat = 16
    /// The live transcript never grows past this many lines; beyond it the latest text is kept
    /// visible without letting the floating panel take over the screen.
    private static let maxLiveLines = 3

    /// The widest one-line pill; the view then reports the width that fits its text.
    static let baseSize = CGSize(width: compactMaxWidth, height: compactHeight)

    /// Transparent room around the pill for its shadow.
    static let shadowMargin: CGFloat = 20

    /// The fixed window size: the largest the pill can get, plus the shadow margin on every side.
    /// The pill is centered horizontally and pinned `shadowMargin` below the top.
    static let canvasSize = CGSize(
        width: compactMaxWidth + shadowMargin * 2,
        height: compactHeight + CGFloat(maxLiveLines - 1) * liveLineHeight + shadowMargin * 2
    )

    /// The always-on idle pill: shorter than the recorder but the same height, so expanding and
    /// collapsing only changes the width.
    static let idlePillSize = CGSize(width: idlePillLength, height: compactHeight)

    private static let textFont = NSFont.systemFont(ofSize: compactFontSize, weight: .medium)

    /// Everything in the row except the text: both side paddings, the waveform, and the gap.
    private static let compactChromeWidth = compactHorizontalPadding * 2 + compactVisualizerWidth + compactSpacing

    /// The widest the text can be before it wraps (live transcript) or truncates (other text).
    private static let maxTextWidth = compactMaxWidth - compactChromeWidth

    /// Grows line-by-line as streamed text wraps, up to `maxLiveLines`.
    private var cardHeight: CGFloat {
        guard isShowingLiveTranscript else { return Self.compactHeight }
        return Self.compactHeight + CGFloat(liveTranscriptLineCount - 1) * Self.liveLineHeight
    }

    /// Hugs the single line of text so the right padding matches the left. Once live text wraps,
    /// the card stays at its full width.
    private var cardWidth: CGFloat {
        if isShowingLiveTranscript, liveTranscriptLineCount > 1 {
            return Self.compactMaxWidth
        }
        let text = isShowingLiveTranscript ? status.liveTranscript : compactText
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: Self.textFont]).width)
        let width = Self.compactChromeWidth + min(textWidth, Self.maxTextWidth)
        return min(max(width, Self.compactMinWidth), Self.compactMaxWidth)
    }

    private var isShowingLiveTranscript: Bool {
        status.phase == .recording && !status.liveTranscript.isEmpty
    }

    /// How many lines the current live transcript wraps to at the current indicator width, before
    /// applying the display cap.
    private var measuredLiveTranscriptLineCount: Int {
        min(max(measuredLiveTranscriptUncappedLineCount, 1), Self.maxLiveLines)
    }

    private var measuredLiveTranscriptUncappedLineCount: Int {
        let text = status.liveTranscript
        guard !text.isEmpty else { return 1 }
        let bounds = (text as NSString).boundingRect(
            with: NSSize(width: Self.maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Self.textFont]
        )
        return Int(ceil(bounds.height / Self.liveLineHeight))
    }

    private var isLiveTranscriptOverflowing: Bool {
        measuredLiveTranscriptUncappedLineCount > Self.maxLiveLines
    }

    private var liveTranscriptViewportMask: LinearGradient {
        guard isLiveTranscriptOverflowing else {
            return LinearGradient(colors: [.black, .black], startPoint: .top, endPoint: .bottom)
        }
        let fadeEnd = min(0.25, 1.0 / Double(max(liveTranscriptLineCount, 1)))
        return LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: fadeEnd),
                .init(color: .black, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// True when the always-on mini pill should be shown (always-on enabled and not recording).
    private var showingIdlePill: Bool {
        settings.alwaysShowMiniRecorder && status.phase == .idle
    }

    /// The window size the current state wants — the idle mic pill when idle in always-on mode,
    /// otherwise the normal indicator size.
    private var currentSize: CGSize {
        if showingIdlePill {
            return Self.idlePillSize
        }
        return CGSize(width: cardWidth, height: cardHeight)
    }

    /// Mic pill shown when idle in always-on mode. Click (handled at the window level, so the
    /// pill stays draggable) starts recording; hover lifts it.
    private var idlePill: some View {
        Image(systemName: "mic.fill")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(isHoveringPill ? 1 : 0.75))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .scaleEffect(isHoveringPill ? 1.12 : 1.0)
            .onHover { isHoveringPill = $0 }
            .animation(.easeOut(duration: 0.12), value: isHoveringPill)
            .help("Click to record · drag to move")
    }


    private var pillShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.compactCornerRadius, style: .continuous)
    }

    var body: some View {
        Group {
            if showingIdlePill {
                idlePill
                    .transition(.opacity)
            } else {
                compactLayout
                    .transition(.opacity)
            }
        }
        .frame(width: currentSize.width, height: currentSize.height, alignment: showingIdlePill ? .center : .topLeading)
        // Background, border, clip, and shadow all come from the same shape, and SwiftUI animates
        // that shape's size directly. The window never resizes, so the pill stays rounded at
        // every frame of the grow and shrink.
        .background(.thickMaterial, in: pillShape)
        .overlay {
            pillShape
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 1)
        }
        .clipShape(pillShape)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.18), radius: 10, y: 4)
        .animation(.smooth(duration: 0.3), value: currentSize)
        .animation(.easeInOut(duration: 0.3), value: showingIdlePill)
        .accessibilityLabel(indicatorAccessibilityLabel)
        .accessibilityElement(children: .ignore)
        .padding(.top, Self.shadowMargin)
        .frame(width: Self.canvasSize.width, height: Self.canvasSize.height, alignment: .top)
        .onAppear {
            updateLiveTranscriptLineCount()
            onSizeChange?(currentSize)
        }
        .onChange(of: status.recordingRunID) { _, _ in
            liveTranscriptLineCount = 1
        }
        .onChange(of: status.phase) { _, _ in
            updateLiveTranscriptLineCount()
        }
        .onChange(of: status.liveTranscript) { _, _ in
            updateLiveTranscriptLineCount()
        }
        .onChange(of: currentSize) { _, newSize in
            onSizeChange?(newSize)
        }
    }

    private var indicatorAccessibilityLabel: String {
        switch status.phase {
        case .idle:
            return "Microphone idle"
        case .recording:
            return "Recording"
        case .preparingModel:
            return "Preparing voice model"
        case .transcribing:
            return "Transcribing"
        }
    }

    private func updateLiveTranscriptLineCount() {
        guard status.phase == .recording else {
            liveTranscriptLineCount = 1
            return
        }
        // Track the current wrap count exactly so blank space is not reserved before text needs it.
        liveTranscriptLineCount = measuredLiveTranscriptLineCount
    }

    private var compactLayout: some View {
        HStack(alignment: .top, spacing: Self.compactSpacing) {
            // Left: the audio visualizer. Keep it at its original collapsed-row position while
            // live text grows below it instead of recentering it in the taller window.
            compactVisualizer
                .frame(width: Self.compactVisualizerWidth, height: Self.compactVisualizerHeight)
                .padding(.top, Self.compactVisualizerTopPadding)

            // Right: the live transcript.
            compactContent
                .padding(.top, Self.compactTextTopPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Self.compactHorizontalPadding)
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private var compactText: String {
        switch status.phase {
        case .recording:
            if status.supportsLiveTranscript, !status.liveTranscript.isEmpty {
                return status.liveTranscript
            }
            return status.microphoneName
        case .preparingModel:
            return "Connecting…"
        case .transcribing:
            return "Transcribing…"
        case .idle:
            return status.microphoneName
        }
    }

    private func liveTranscriptViewport(weight: Font.Weight) -> some View {
        Color.clear
            .frame(height: CGFloat(liveTranscriptLineCount) * Self.liveLineHeight)
            .overlay(alignment: .bottomLeading) {
                Text(status.liveTranscript)
                    .font(.system(size: Self.compactFontSize, weight: weight))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .animation(.easeOut(duration: 0.18), value: status.liveTranscript)
            }
            .clipped()
            .mask(liveTranscriptViewportMask)
    }

    @ViewBuilder
    private var compactContent: some View {
        if isShowingLiveTranscript {
            liveTranscriptViewport(weight: .medium)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(compactText)
                .font(.system(size: Self.compactFontSize, weight: .medium))
                .frame(height: Self.liveLineHeight)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var compactVisualizer: some View {
        switch status.phase {
        case .idle:
            Color.clear
        case .recording:
            CompactWaveform(
                level: status.audioLevel,
                barSpacing: 1.5,
                maxBarHeight: Self.compactWaveformMaxBarHeight
            )
                .id(status.recordingRunID)
        case .preparingModel, .transcribing:
            CompactSpinner()
                .frame(width: 16, height: 16)
        }
    }
}

/// Spinner shown on the left of the compact pill after recording stops, while the audio is
/// being transcribed/cleaned up. A faint full ring with a rotating arc on top — a SwiftUI port
/// of the supplied SVG loader (one rotation every 0.75s). Monochrome to match the waveform.
private struct CompactSpinner: View {
    var color: Color = .primary
    private let lineWidth: CGFloat = 2.5

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let angle = (t.truncatingRemainder(dividingBy: 0.75) / 0.75) * 360

            ZStack {
                Circle()
                    .stroke(color.opacity(0.25), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(angle))
            }
            .padding(lineWidth / 2)
        }
    }
}

/// Compact recording-style visualizer: the white "waveform" glyph on the left of the compact
/// pill — many thin bars whose static profile reads as a sound wave, gently rising and falling
/// with the mic `level` so it feels alive while staying legible.
private struct CompactWaveform: View {
    var level: Double
    var color: Color = .primary
    var profile: [Double] = [0.4, 0.7, 1.0, 0.6, 1.0, 0.7, 0.4]
    var barSpacing: CGFloat = 2
    /// Tallest a bar can grow at full level.
    var maxBarHeight: CGFloat = 24
    @State private var envelope = EnvelopeFollower()

    /// Resting height of every bar when there's no sound — a short, flat baseline.
    private let baseBarHeight: CGFloat = 3

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let amp = envelope.update(target: level, at: t)

            HStack(alignment: .center, spacing: barSpacing) {
                ForEach(profile.indices, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(color)
                        .frame(width: 2, height: barHeight(index: index, amplitude: amp, at: t))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func barHeight(index: Int, amplitude: Double, at t: Double) -> CGFloat {
        // Silence -> every bar sits at the flat baseline. The waveform profile only grows in as
        // the live mic level rises, with a per-bar ripple so neighbours don't move in lockstep.
        let wobble = 0.5 + 0.5 * sin(t * 7 + Double(index) * 0.7)
        let growth = (Double(maxBarHeight) - Double(baseBarHeight)) * profile[index] * amplitude * wobble
        let height = Double(baseBarHeight) + growth
        return CGFloat(min(Double(maxBarHeight), max(Double(baseBarHeight), height)))
    }
}

/// Fast-attack / quick-decay envelope follower. Drives the visualizer at display rate from
/// the coarser (~20/sec) mic samples: it snaps up almost instantly to a louder target and
/// falls back with gravity, giving the snappy radio VU-meter response. Frame-rate
/// independent — uses the real elapsed time between ticks.
private final class EnvelopeFollower {
    private var value = 0.0
    private var lastTime = 0.0

    /// Time constants in seconds: attack is tiny (snap up), decay is short (quick fall).
    private let attack = 0.02
    private let decay = 0.12

    func update(target: Double, at t: Double) -> Double {
        let dt = lastTime == 0 ? 0 : min(0.1, t - lastTime)
        lastTime = t
        let tau = target > value ? attack : decay
        let coefficient = tau <= 0 ? 1 : 1 - exp(-dt / tau)
        value += (target - value) * coefficient
        return value
    }
}
