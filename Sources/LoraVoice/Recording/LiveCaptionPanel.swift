import AppKit
import SwiftUI

/// The window stays fixed while the caption grows away from the recorder.
@MainActor
final class LiveCaptionPanel: NSPanel {
    private static let textWidth: CGFloat = 328
    private static let inset: CGFloat = 12
    private static let canvas = CGSize(width: textWidth + 2 * inset + 16, height: 40 + 20 + 16)
    private let state = CaptionState()

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.canvas),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        hasShadow = false
        contentView = NSHostingView(rootView: Caption(state: state))
    }

    func display(_ text: String, above pill: NSRect, on screen: NSScreen) {
        let draft = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !draft.isEmpty else {
            orderOut(nil)
            state.appended = 0
            state.text = ""
            state.draftLength = 0
            state.size = .zero
            return
        }
        position(above: pill, on: screen)
        let tail = String(draft.suffix(300))
        let length = draft.count
        let added = length - state.draftLength
        state.draftLength = length
        guard state.text != tail else { return }
        let font = NSFont.systemFont(ofSize: 15, weight: .medium)
        let measured = ceil((tail as NSString).size(withAttributes: [.font: font]).width)
        let size = CGSize(width: min(Self.textWidth, measured), height: measured > Self.textWidth ? 40 : 19)
        let animate = isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        // Only soften new words. Revisions to existing words stay fully visible,
        // even after the 300-character window starts sliding.
        state.appended = animate && added > 0 && added < tail.count
            && tail.dropLast(added) == state.text.suffix(tail.count - added) ? added : 0
        state.text = tail
        withAnimation(animate ? .smooth(duration: 0.22) : nil) {
            state.size = size
            state.revision += 1
        }
        if !isVisible {
            let fade = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            alphaValue = fade ? 0 : 1
            orderFrontRegardless()
            if fade {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.13
                    animator().alphaValue = 1
                }
            }
        }
    }

    func position(above pill: NSRect, on screen: NSScreen) {
        let bounds = screen.visibleFrame.insetBy(dx: 4, dy: 4)
        let x = max(bounds.minX, min(pill.midX - frame.width / 2, bounds.maxX - frame.width))
        let above = pill.maxY + frame.height <= bounds.maxY
        let y = above ? pill.maxY : pill.minY - frame.height
        setFrameOrigin(NSPoint(x: x, y: max(bounds.minY, min(y, bounds.maxY - frame.height))))
        // Keep short captions centered over the pill even when the canvas hits a screen edge.
        let offset = pill.midX - frame.midX
        if state.offset != offset { state.offset = offset }
        if state.above != above { state.above = above }
    }

    private final class CaptionState: ObservableObject {
        @Published var text = ""
        var draftLength = 0
        var appended = 0
        @Published var revision: Double = 0
        @Published var size: CGSize = .zero
        @Published var offset: CGFloat = 0
        @Published var above = true
    }

    private struct Caption: View {
        @ObservedObject var state: CaptionState

        var body: some View {
            Viewport(text: state.text, appended: state.appended, revision: state.revision,
                     targetRevision: state.revision, size: state.size, target: state.size,
                     offset: state.offset, above: state.above)
        }
    }

    // Compute text placement and clipping from the same intermediate size.
    private struct Viewport: View, Animatable {
        @Environment(\.colorScheme) private var colorScheme
        let text: String
        let appended: Int
        var revision: Double
        let targetRevision: Double
        var size: CGSize
        let target: CGSize
        let offset: CGFloat
        let above: Bool

        var animatableData: AnimatablePair<CGSize.AnimatableData, Double> {
            get { AnimatablePair(size.animatableData, revision) }
            set {
                size.animatableData = newValue.first
                revision = newValue.second
            }
        }

        private var draft: Text {
            let remaining = min(1, max(0, targetRevision - revision))
            guard appended > 0, remaining > 0 else { return Text(verbatim: text) }
            var line = AttributedString(text)
            let start = line.characters.index(line.endIndex, offsetBy: -appended)
            line[start...].foregroundColor = RecorderSurface.ink(for: colorScheme).opacity(1 - remaining * 0.55)
            return Text(line)
        }

        var body: some View {
            let room = (textWidth - size.width) / 2
            // Keep wrapping independent of the animated width. Use the trailing
            // padding for the reveal so it never dims the previous word.
            let reveal = min(9, max(0, target.width - size.width))
            draft
                .font(.system(size: 15, weight: .medium))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: textWidth, alignment: .leading)
                .frame(maxHeight: 40, alignment: .bottomLeading)
                .fixedSize()
                .offset(x: max(0, (size.width - target.width) / 2))
                .frame(width: size.width, height: size.height,
                       alignment: target.height == 19 ? .leading : .topLeading)
                .padding(.trailing, reveal)
                .mask {
                    let bottom = min(max(0, size.height - 19), max(0, target.height - size.height))
                    LinearGradient(colors: [.white, .clear],
                                   startPoint: UnitPoint(x: 1 - reveal / max(1, size.width + reveal), y: 0),
                                   endPoint: UnitPoint(x: 1.001, y: 0))
                        .mask {
                            LinearGradient(colors: [.white, .clear],
                                           startPoint: UnitPoint(x: 0, y: 1 - bottom / max(1, size.height)),
                                           endPoint: UnitPoint(x: 0, y: 1.001))
                        }
                }
                // The viewport already interpolates size. A second transition on
                // Text can blank the whole line when the draft wraps.
                .transaction { $0.animation = nil }
                .padding(.leading, inset)
                .padding(.trailing, inset - reveal)
                .padding(.vertical, 10)
                .modifier(RecorderSurface())
                .offset(x: max(-room, min(offset, room)))
                .padding(8)
                .frame(width: canvas.width, height: canvas.height, alignment: above ? .bottom : .top)
        }
    }
}
