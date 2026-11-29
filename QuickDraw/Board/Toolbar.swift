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

/// Steps of a play: back, "2/3", then forward, or + on the last step to add the next one.
struct StepButtons: View {
    let index: Int
    let count: Int
    let size: CGFloat
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onAdd: () -> Void

    private var onLast: Bool { index >= count - 1 }

    var body: some View {
        ToolIconButton(systemName: "chevron.left", label: "Previous step", isEnabled: index > 0, size: size * 0.8,
                       action: onPrevious)
        Text("\(index + 1)/\(count)")
            .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(QD.textPrimary)
            .contentTransition(.numericText())
            .frame(minWidth: 30)
            .accessibilityLabel("Step \(index + 1) of \(count)")
        if onLast {
            ToolIconButton(systemName: "plus", label: "Add next step", size: size * 0.8, action: onAdd)
                .accessibilityHint("Keeps the players, moves each one to the end of their line, and clears the lines.")
        } else {
            ToolIconButton(systemName: "chevron.right", label: "Next step", size: size * 0.8, action: onNext)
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

    var body: some View {
        HStack(spacing: 0) {
            StepButtons(index: index, count: count, size: QD.Metrics.compactControl,
                        onPrevious: onPrevious, onNext: onNext, onAdd: onAdd)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(Capsule().fill(QD.elevated))
        .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}
