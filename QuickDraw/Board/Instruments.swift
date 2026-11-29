import QuickDrawCore
import SwiftUI
import UIKit

// MARK: - Artwork

/// A premium whiteboard marker, drawn pointing up in a 26 × 50 box:
/// chisel tip in the ink color, a dark metal collar, a lit barrel. Light comes from the upper left.
struct MarkerGlyph: View {
    let ink: UIColor

    var body: some View {
        Canvas { ctx, _ in
            let lit = Color(ink.lit(0.38)), mid = Color(ink), shade = Color(ink.lit(-0.32))
            // Barrel
            let barrel = Path(roundedRect: CGRect(x: 2, y: 21, width: 22, height: 29), cornerRadius: 5)
            ctx.fill(barrel, with: .linearGradient(Gradient(colors: [lit, mid, shade]),
                                                   startPoint: CGPoint(x: 2, y: 0), endPoint: CGPoint(x: 24, y: 0)))
            ctx.fill(Path(roundedRect: CGRect(x: 6, y: 24, width: 3, height: 22), cornerRadius: 1.5),
                     with: .color(.white.opacity(0.32)))
            // Metal collar
            let collar = Path(roundedRect: CGRect(x: 3, y: 16, width: 20, height: 6), cornerRadius: 1.5)
            ctx.fill(collar, with: .linearGradient(Gradient(colors: [Color(white: 0.55), Color(white: 0.28), Color(white: 0.18)]),
                                                   startPoint: CGPoint(x: 3, y: 0), endPoint: CGPoint(x: 23, y: 0)))
            // Chisel tip
            var tip = Path()
            tip.move(to: CGPoint(x: 6, y: 16.5))
            tip.addLine(to: CGPoint(x: 20, y: 16.5))
            tip.addLine(to: CGPoint(x: 16.5, y: 3.5))
            tip.addQuadCurve(to: CGPoint(x: 10.5, y: 5), control: CGPoint(x: 13.5, y: 1.5))
            tip.closeSubpath()
            ctx.fill(tip, with: .linearGradient(Gradient(colors: [lit, mid, shade]),
                                                startPoint: CGPoint(x: 6, y: 0), endPoint: CGPoint(x: 20, y: 0)))
            var glint = Path()
            glint.move(to: CGPoint(x: 9.5, y: 14))
            glint.addLine(to: CGPoint(x: 11.5, y: 6))
            ctx.stroke(glint, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        }
        .frame(width: 26, height: 50)
        .accessibilityHidden(true)
    }
}

/// A small whiteboard eraser, drawn felt-side up in a 26 × 50 box.
struct EraserGlyph: View {
    let dark: Bool

    var body: some View {
        Canvas { ctx, _ in
            let top = dark ? Color(white: 0.42) : Color(white: 0.99)
            let bottom = dark ? Color(white: 0.22) : Color(red: 0.86, green: 0.84, blue: 0.80)
            // Felt pad
            ctx.fill(Path(roundedRect: CGRect(x: 2.5, y: 8, width: 21, height: 9), cornerRadius: 2.5),
                     with: .linearGradient(Gradient(colors: [Color(white: 0.62), Color(white: 0.45)]),
                                           startPoint: CGPoint(x: 0, y: 8), endPoint: CGPoint(x: 0, y: 17)))
            // Handle
            let handle = Path(roundedRect: CGRect(x: 1, y: 15, width: 24, height: 33), cornerRadius: 7)
            ctx.fill(handle, with: .linearGradient(Gradient(colors: [top, bottom]),
                                                   startPoint: CGPoint(x: 1, y: 0), endPoint: CGPoint(x: 25, y: 0)))
            ctx.stroke(handle, with: .color(.black.opacity(dark ? 0.4 : 0.1)), lineWidth: 0.75)
            // Grip groove
            ctx.fill(Path(roundedRect: CGRect(x: 7, y: 28, width: 12, height: 2.5), cornerRadius: 1.25),
                     with: .color(.black.opacity(dark ? 0.35 : 0.12)))
        }
        .frame(width: 26, height: 50)
        .accessibilityHidden(true)
    }
}

/// Tiny court icons for the court switch.
struct CourtGlyph: View {
    let mode: CourtMode
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
            var p = Path(roundedRect: r, cornerRadius: 1.5)
            switch mode {
            case .half:
                // Basket at top: key, rim and arc.
                p.addRect(CGRect(x: r.midX - 3.5, y: r.minY, width: 7, height: r.height * 0.42))
                p.addEllipse(in: CGRect(x: r.midX - 1.5, y: r.minY + 2, width: 3, height: 3))
                p.move(to: CGPoint(x: r.minX + 3, y: r.minY))
                p.addQuadCurve(to: CGPoint(x: r.maxX - 3, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY + 2))
            case .full:
                p.move(to: CGPoint(x: r.midX, y: r.minY))
                p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
                p.addEllipse(in: CGRect(x: r.midX - 3, y: r.midY - 3, width: 6, height: 6))
                p.addRect(CGRect(x: r.minX, y: r.midY - 3, width: 5, height: 6))
                p.addRect(CGRect(x: r.maxX - 5, y: r.midY - 3, width: 5, height: 6))
            }
            ctx.stroke(p, with: .color(color), lineWidth: 1.3)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Tray parts

enum InstrumentKind {
    case marker(UIColor)
    case eraser(dark: Bool)
}

/// One instrument resting in its molded slot. The selected one is pulled out toward the court with a
/// slight tilt — like picking up a marker — and the previous one settles back in.
struct InstrumentSlot: View {
    let kind: InstrumentKind
    let label: String
    let selected: Bool
    /// Tray axis. Instruments point toward the court: up from a bottom tray, leading from a side tray.
    let axis: Axis
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let horizontal = axis == .horizontal
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(QD.clipboard.shadow(.inner(color: .black.opacity(0.22), radius: 2.5, y: 1.5)))
                    .padding(3)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(QD.accent.opacity(selected ? 0.18 : 0))
                    .padding(3)
                glyph
                    .rotationEffect(.degrees(horizontal ? 0 : -90))
                    .scaleEffect(selected ? 1.07 : 1)
                    .rotationEffect(.degrees(selected ? (horizontal ? -10 : 10) : 0))
                    .offset(x: horizontal ? 0 : (selected ? -16 : 2), y: horizontal ? (selected ? -16 : 4) : 0)
                    .shadow(color: .black.opacity(selected ? 0.32 : 0.15), radius: selected ? 7 : 1.5,
                            x: horizontal ? 0 : 2, y: horizontal ? 4 : 2)
            }
            .frame(width: horizontal ? 44 : 64, height: horizontal ? 64 : 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        // Pick up: a springy lift that overshoots and wobbles as it settles.
        // Put down: drops back into the slot with a soft bump.
        .animation(reduceMotion ? nil : (selected ? .spring(duration: 0.45, bounce: 0.55) : .spring(duration: 0.32, bounce: 0.4)),
                   value: selected)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder private var glyph: some View {
        switch kind {
        case .marker(let ink): MarkerGlyph(ink: ink)
        case .eraser(let dark): EraserGlyph(dark: dark)
        }
    }
}

/// Pen thickness as a stepped mechanical switch: a recessed track with three detents and a sliding knob.
/// Tap a detent or drag along the track; each step clicks (haptic is attached by the screen).
struct ThicknessSwitch: View {
    @Binding var width: PenWidth
    let axis: Axis
    /// The ink in hand, so the selected dot previews the line it will draw.
    var color: Color = QD.accent
    @Namespace private var knob
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let step: CGFloat = 38 // + 3 pt padding each side = 44 pt touch height

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            ForEach(PenWidth.allCases) { w in
                ZStack {
                    if w == width {
                        Circle()
                            .fill(QD.elevated)
                            .shadow(color: .black.opacity(0.22), radius: 2, y: 1.5)
                            .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 0.5))
                            .matchedGeometryEffect(id: "knob", in: knob)
                            .frame(width: 30, height: 30)
                    }
                    Circle()
                        .fill(w == width ? color : QD.textPrimary.opacity(0.75))
                        .overlay(Circle().strokeBorder(QD.textPrimary.opacity(w == width ? 0.25 : 0), lineWidth: 0.5))
                        .animation(.easeOut(duration: 0.2), value: color)
                        .frame(width: w.dot, height: w.dot)
                }
                .frame(width: step, height: step)
                .contentShape(Rectangle())
                .onTapGesture { set(w) }
            }
        }
        .padding(3)
        .background(Capsule().fill(QD.clipboard.shadow(.inner(color: .black.opacity(0.22), radius: 2.5, y: 1.5))))
        .gesture(DragGesture(minimumDistance: 4).onChanged { g in
            let pos = axis == .horizontal ? g.location.x : g.location.y
            let i = min(max(Int((pos - 3) / step), 0), PenWidth.allCases.count - 1)
            set(PenWidth.allCases[i])
        })
        .accessibilityElement()
        .accessibilityLabel("Pen thickness")
        .accessibilityValue(width.label)
        .accessibilityAdjustableAction { dir in
            let all = PenWidth.allCases, i = all.firstIndex(of: width) ?? 1
            if dir == .increment, i + 1 < all.count { width = all[i + 1] }
            if dir == .decrement, i > 0 { width = all[i - 1] }
        }
    }

    private func set(_ w: PenWidth) {
        guard w != width else { return }
        withAnimation(QD.Motion.spring(QD.Motion.toggle, reduceMotion: reduceMotion)) { width = w }
    }
}

/// Half / full court as a precise sliding switch with court icons.
struct CourtSwitch: View {
    @Binding var selection: CourtMode
    var axis: Axis = .horizontal
    @Namespace private var thumb
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            ForEach(CourtMode.allCases) { mode in
                let isOn = selection == mode
                Button {
                    withAnimation(QD.Motion.spring(QD.Motion.toggle, reduceMotion: reduceMotion)) { selection = mode }
                } label: {
                    CourtGlyph(mode: mode, color: isOn ? QD.textPrimary : QD.textSecondary)
                        .frame(width: mode == .half ? 22 : 30, height: 18)
                        .frame(width: 50, height: 38) // 44 pt with the track padding
                        .background {
                            if isOn {
                                Capsule()
                                    .fill(QD.elevated)
                                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1.5)
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.4), lineWidth: 0.5))
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode == .half ? "Half court" : "Full court")
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(QD.clipboard.shadow(.inner(color: .black.opacity(0.22), radius: 2.5, y: 1.5))))
    }
}
