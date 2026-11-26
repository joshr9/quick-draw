import SwiftUI
import PencilKit

struct BoardRepresentable: UIViewRepresentable {
    let session: BoardSession
    let theme: BoardTheme

    func makeUIView(context: Context) -> CanvasHostView {
        let host = CanvasHostView()
        session.host = host
        host.theme = theme
        host.onDrawingChanged = { [weak session, weak host] drawing in
            guard let session, let host else { return }
            session.drawings[host.courtType] = host.theme.remap(drawing, to: .light)
            DispatchQueue.main.async { session.refreshUndoState() }
        }
        host.onLayout = { [weak session] info in session?.layout = info }
        host.onCleanup = { [weak session] what in session?.lastCleanup = what }
        host.setCourt(session.courtType, canonical: session.currentDrawing)
        host.setTool(session.tool(for: theme))
        host.cleanupEnabled = session.autoClean
        return host
    }

    func updateUIView(_ host: CanvasHostView, context: Context) {
        if host.theme != theme { host.theme = theme }
        if host.courtType != session.courtType {
            host.setCourt(session.courtType, canonical: session.currentDrawing)
        }
        host.setTool(session.tool(for: theme))
        host.cleanupEnabled = session.autoClean
    }
}

struct ContentView: View {
    @State private var session = BoardSession()
    @AppStorage("appearance") private var appearance: AppearanceSetting = .system
    @Environment(\.colorScheme) private var colorScheme

    private var theme: BoardTheme { colorScheme == .dark ? .dark : .light }

    var body: some View {
        VStack(spacing: 0) {
            BoardRepresentable(session: session, theme: theme)
                .overlay(alignment: .top) { hud.allowsHitTesting(false) }
            toolbar
        }
        .background(Color(theme.surround))
    }

    private var hud: some View {
        let l = session.layout
        let f = l.boardFrameInWindow
        return VStack(alignment: .leading, spacing: 2) {
            Text(String(format: "fit %.3f · zoom %.3f · %@", l.fit, l.zoomScale, l.rotated ? "ROTATED" : "canonical"))
            Text(String(format: "board (%.0f,%.0f %.0f×%.0f) · %@", f.minX, f.minY, f.width, f.height,
                        theme == .dark ? "dark" : "light"))
            Text(session.strokeReadout)
            Text("undo \(session.canUndo ? "✓" : "–") redo \(session.canRedo ? "✓" : "–") · clean \(session.autoClean ? "on" : "off") · last: \(session.lastCleanup)")
        }
        .font(.caption2.monospaced())
        .padding(6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
        .padding(.top, 4)
    }

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack {
                Picker("Court", selection: $session.courtType) {
                    Text("Half").tag(CourtType.half)
                    Text("Full").tag(CourtType.full)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 180)
                Spacer()
                Toggle(isOn: $session.autoClean) { Image(systemName: "wand.and.stars") }
                    .toggleStyle(.button)
                    .accessibilityLabel("Auto clean shapes")
                Menu {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppearanceSetting.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    Image(systemName: "circle.lefthalf.filled").font(.title3)
                }
                .accessibilityLabel("Appearance")
            }
            HStack(spacing: 14) {
                ForEach(InkColor.allCases) { c in
                    Button { session.color = c; session.erasing = false } label: {
                        Circle().fill(Color(theme.color(for: c)))
                            .frame(width: 28, height: 28)
                            .overlay(Circle().stroke(Color.secondary.opacity(0.4), lineWidth: 1))
                            .overlay(Circle().stroke(Color.primary, lineWidth: (!session.erasing && session.color == c) ? 3 : 0).padding(-4))
                    }
                    .accessibilityLabel(c.rawValue)
                }
                Button { session.erasing.toggle() } label: {
                    Image(systemName: "eraser").font(.title3)
                        .foregroundStyle(session.erasing ? Color.accentColor : .primary)
                }
                .accessibilityLabel("eraser")
                Spacer()
                Button { session.host?.undo(); session.refreshUndoState() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!session.canUndo).accessibilityLabel("undo")
                Button { session.host?.redo(); session.refreshUndoState() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!session.canRedo).accessibilityLabel("redo")
                Button(role: .destructive) { session.host?.clear(); session.refreshUndoState() } label: { Image(systemName: "trash") }
                    .accessibilityLabel("clear")
            }
            .font(.title3)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }
}
