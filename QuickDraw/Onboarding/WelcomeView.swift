import PencilKit
import QuickDrawCore
import SwiftUI

/// First launch (and ⋯ → Welcome & Tips): three short cards that show, with the app's own animation, what makes
/// Quick Draw different, then a cheat sheet of the taps and gestures nobody finds by looking. Ends on
/// "Try a Sample Play" so the first ▶ is seconds away.
struct WelcomeView: View {
    let onSample: () -> Void
    let onStart: () -> Void
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The sample play, drawn for the previews (basket at the top, as on most phones).
    private let animation = PlayAnimation(steps: SamplePlay.steps(
        unitsPerPoint: 1.5, ink: PKInk(.monoline, color: BoardTheme.light.color(for: .orange)), turned: true))

    private var timing: PlayAnimation.Timing { animation.timing }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                card(title: "Draw it rough",
                     text: "Sketch with your finger or Pencil. Sloppy O’s, X’s, arrows, passes, screens and dribbles snap clean.",
                     from: 0, to: timing.drawOn + timing.settle)
                    .tag(0)
                card(title: "Run it in steps",
                     text: "Tap Next step: everyone moves to the end of their line, the lines clear, and you draw the next action.",
                     from: timing.drawOn + timing.settle, to: timing.drawOn + timing.settle + timing.move)
                    .tag(1)
                card(title: "Play it, share it",
                     text: "▶ runs the whole play for your team. Share it as a picture or a video.",
                     from: 0, to: animation.duration)
                    .tag(2)
                tips.tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            // Our own dots: the system ones are white on a pale pill, which disappears in light mode.
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { i in
                    Circle()
                        .fill(i == page ? QD.accent : QD.textSecondary.opacity(0.35))
                        .frame(width: 7, height: 7)
                        .onTapGesture { withAnimation { page = i } }
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement()
            .accessibilityLabel("Page \(page + 1) of 4")
            .accessibilityAdjustableAction { dir in
                withAnimation {
                    switch dir {
                    case .increment: page = min(3, page + 1)
                    case .decrement: page = max(0, page - 1)
                    @unknown default: break
                    }
                }
            }

            VStack(spacing: 10) {
                Button(action: onSample) {
                    Label("Try a Sample Play", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(QD.accent)
                Button(page < 3 ? "Skip" : "Start Drawing", action: onStart)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(QD.textSecondary)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
            .padding(.top, 8)
        }
        .background(QD.background)
    }

    private func card(title: String, text: String, from: TimeInterval, to: TimeInterval) -> some View {
        VStack(spacing: 18) {
            Spacer(minLength: 8)
            PlayPreview(animation: animation, from: from, to: to, animated: !reduceMotion)
                .frame(maxWidth: 320)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(QD.textPrimary)
                Text(text)
                    .font(.body)
                    .foregroundStyle(QD.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            Spacer(minLength: 40)
        }
        .accessibilityElement(children: .combine)
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 8)
            Text("Handy moves")
                .font(.title2.weight(.bold))
                .foregroundStyle(QD.textPrimary)
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 14) {
                tip("number.circle", "Tap inside an O to number it 1–5. Tap an X for X1–X5.")
                tip("basketball", "Tap just outside an O to give that player the ball.")
                tip("hand.tap", "Two-finger tap to undo, three to redo.")
                tip("lineweight", "Tap the marker you’re holding to change its thickness.")
                tip("square.stack", "Press and hold the step control to play, duplicate or delete steps.")
                tip("person.3", "⋯ → Start From a Formation, Mirror Play, Clear Lines.")
            }
            .padding(.horizontal, 28)
            Spacer(minLength: 40)
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(QD.accent)
                .frame(width: 28)
            Text(text)
                .font(.callout)
                .foregroundStyle(QD.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A looping slice of a play's animation, drawn like a shared image (light court, no caption).
struct PlayPreview: View {
    let animation: PlayAnimation
    let from: TimeInterval
    let to: TimeInterval
    var animated = true
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animated)) { context in
            let span = max(to - from, 0.01)
            let loop = span + 1.2 // rest a beat on the last frame
            let t = animated ? context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: loop) : span
            Image(uiImage: frame(at: from + min(t, span)))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(QD.hairline, lineWidth: 0.75))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        }
    }

    private func frame(at t: TimeInterval) -> UIImage {
        PlayExporter.image(canonical: animation.frame(at: t).drawing, mode: .half, halfBasketLeft: false,
                           name: nil, longEdge: 640, caption: false)
    }
}
