import QuickDrawCore
import SwiftUI

/// The drawing instrument: one refined pill, laid out horizontally or vertically.
struct ToolPill<Content: View>: View {
    let axis: Axis
    @ViewBuilder var content: Content

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout { content }
            .padding(6)
            // A molded tray: solid elevated material, a lit top edge, a soft drop shadow.
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(QD.elevated))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(
                LinearGradient(colors: [.white.opacity(0.5), QD.hairline], startPoint: .top, endPoint: .bottom),
                lineWidth: 0.75))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }
}

/// Hairline between tool groups.
struct PillDivider: View {
    let axis: Axis

    var body: some View {
        Rectangle()
            .fill(QD.hairline)
            .frame(width: axis == .horizontal ? 1 : 20, height: axis == .horizontal ? 20 : 1)
            .padding(axis == .horizontal ? .horizontal : .vertical, 5)
    }
}

struct ToolIconButton: View {
    let systemName: String
    let label: String
    var isOn = false
    var isEnabled = true
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .symbolEffect(.bounce, value: isOn)
                .foregroundStyle(isOn ? QD.accent : QD.textPrimary)
                .frame(width: size, height: size)
                .background { Circle().fill(QD.accent.opacity(isOn ? 0.16 : 0)).padding(3) }
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.3)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct InkSwatch: View {
    let color: Color
    let name: String
    let selected: Bool
    let size: CGFloat
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(QD.textPrimary, lineWidth: 2)
                    .frame(width: 30, height: 30)
                    .scaleEffect(selected ? 1 : 0.75)
                    .opacity(selected ? 1 : 0)
                Circle()
                    .fill(color)
                    .frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(QD.hairline, lineWidth: 0.75))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .animation(QD.Motion.spring(QD.Motion.select, reduceMotion: reduceMotion), value: selected)
        .accessibilityLabel("\(name) pen")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct WidthDot: View {
    let width: PenWidth
    let selected: Bool
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(selected ? QD.accent : QD.textPrimary)
                .frame(width: width.dot, height: width.dot)
                .frame(width: size, height: size)
                .background { Circle().fill(QD.accent.opacity(selected ? 0.16 : 0)).padding(3) }
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(width.label) pen")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Compact layouts: pen thickness behind one button that shows the current width.
struct WidthMenu: View {
    @Binding var width: PenWidth
    let size: CGFloat

    var body: some View {
        Menu {
            Picker("Pen Thickness", selection: $width) {
                ForEach(PenWidth.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Circle()
                .fill(QD.textPrimary)
                .frame(width: width.dot, height: width.dot)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .accessibilityLabel("Pen thickness, \(width.label)")
    }
}

/// Half / Full selector: a graphite track with a sliding elevated thumb.
struct CourtSegmentedControl: View {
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
                    Text(mode == .half ? "Half" : "Full")
                        .font(QD.Typeface.control)
                        .foregroundStyle(isOn ? QD.textPrimary : QD.textSecondary)
                        .frame(minWidth: 52, minHeight: 30)
                        .padding(.horizontal, 6)
                        .background {
                            if isOn {
                                Capsule()
                                    .fill(QD.elevated)
                                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode == .half ? "Half court" : "Full court")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(QD.clipboard))
        .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
    }
}

/// Steps of a play, the way a photo carousel shows pages.
/// - One step: a labeled "Next step" button (says what it does; no "1/1" to decode).
/// - Several: ‹ dots › with the current step filled (tap a dot to jump); on the last step › becomes +.
///   Past `maxDots` steps the dots become "7 of 9" (or "7/9" in a narrow rail); the board flashes "Step 7 of 9".
struct StepButtons: View {
    let index: Int
    let count: Int
    let size: CGFloat
    var axis: Axis = .horizontal
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onAdd: () -> Void
    var onGo: (Int) -> Void = { _ in }
    /// Shown as ▶ before the steps when the play has more than one (nil where there's no room for it).
    var onPlay: (() -> Void)? = nil

    static let maxDots = 5
    private var onLast: Bool { index >= count - 1 }

    var body: some View {
        if count <= 1 {
            nextStepButton
        } else {
            if let onPlay {
                ToolIconButton(systemName: "play.fill", label: "Play the play", size: size * 0.85, action: onPlay)
                    .foregroundStyle(QD.accent)
                    .accessibilityHint("Runs every step: players move along their lines.")
            }
            ToolIconButton(systemName: axis == .horizontal ? "chevron.left" : "chevron.up", label: "Previous step",
                           isEnabled: index > 0, size: size * 0.8, action: onPrevious)
            position
            if onLast {
                ToolIconButton(systemName: "plus", label: "Add next step", size: size * 0.8, action: onAdd)
                    .accessibilityHint("Keeps the players, moves each one to the end of their line, and clears the lines.")
            } else {
                ToolIconButton(systemName: axis == .horizontal ? "chevron.right" : "chevron.down", label: "Next step",
                               size: size * 0.8, action: onNext)
            }
        }
    }

    private var nextStepButton: some View {
        Button(action: onAdd) {
            let label = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(spacing: 2))
            label {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .bold))
                Text(axis == .horizontal ? "Next step" : "Next\nstep")
                    .font(.system(size: axis == .horizontal ? 14 : 10, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize()
            }
            .foregroundStyle(QD.textPrimary)
            .padding(.horizontal, axis == .horizontal ? 10 : 2)
            .frame(minWidth: size, minHeight: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Next step")
        .accessibilityHint("Starts the next step of this play: players move to the end of their lines and the lines clear.")
    }

    @ViewBuilder private var position: some View {
        if count <= Self.maxDots {
            let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                ForEach(0..<count, id: \.self) { i in
                    Circle()
                        .fill(i == index ? QD.textPrimary : .clear)
                        .overlay(Circle().strokeBorder(QD.textPrimary.opacity(i == index ? 1 : 0.45), lineWidth: 1.2))
                        .frame(width: i == index ? 8 : 7, height: i == index ? 8 : 7)
                        .frame(width: 12, height: 22)
                        .contentShape(Rectangle())
                        .onTapGesture { if i != index { onGo(i) } }
                }
            }
            .animation(.snappy(duration: 0.2), value: index)
            .accessibilityElement()
            .accessibilityLabel("Step \(index + 1) of \(count)")
        } else {
            Text(axis == .horizontal ? "\(index + 1) of \(count)" : "\(index + 1)/\(count)")
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(QD.textPrimary)
                .contentTransition(.numericText())
                .fixedSize()
                .accessibilityLabel("Step \(index + 1) of \(count)")
        }
    }
}

/// `StepButtons` on their own small pill, for layouts without a dock.
struct StepPill: View {
    let index: Int
    let count: Int
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onAdd: () -> Void
    var onGo: (Int) -> Void = { _ in }
    var onPlay: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 0) {
            StepButtons(index: index, count: count, size: QD.Metrics.compactControl,
                        onPrevious: onPrevious, onNext: onNext, onAdd: onAdd, onGo: onGo, onPlay: onPlay)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(Capsule().fill(QD.elevated))
        .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}
