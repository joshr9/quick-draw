import QuickDrawCore
import SwiftData
import SwiftUI

@main
struct QuickDrawApp: App {
    @State private var session = BoardSession()
    @AppStorage(AppearanceSetting.storageKey) private var appearance: AppearanceSetting = .system
    @AppStorage(CourtStyle.storageKey) private var courtStyle: CourtStyle = .classic
    @Environment(\.scenePhase) private var scenePhase

    init() {
        QDTips.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootView(session: session)
                .tint(QD.accent)
                // Hardwood and Chalkboard set light/dark to suit their ink; Classic follows Appearance.
                .preferredColorScheme(courtStyle.colorScheme ?? appearance.colorScheme)
        }
        .modelContainer(for: Play.self)
        .onChange(of: scenePhase) { _, phase in
            // Never lose a stroke: write the scratchpad the moment the app stops being active.
            if phase != .active { session.flushScratchpad() }
        }
    }
}

/// Measures the space the app has and turns it into a layout and fold/unfold events.
/// Decided purely by size, so an unfolding iPhone Duo, iPad split view and Stage Manager all behave alike.
struct RootView: View {
    @Bindable var session: BoardSession
    @State private var simulateFold = false

    var body: some View {
        GeometryReader { geo in
            let size = containerSize(in: geo.size)
            BoardScreen(session: session, placement: ToolLayout(container: size), simulateFold: $simulateFold)
                .frame(width: size.width, height: size.height)
                // Clip only the simulated folded phone; otherwise the app runs under the system bars.
                .clipShape(simulateFold ? AnyShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                                        : AnyShape(Rectangle().inset(by: -2000)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: CourtSpace.isExpanded(size), initial: true) { _, isExpanded in
                    session.setExpanded(isExpanded)
                }
        }
        .background((simulateFold ? Color(uiColor: .systemGray3) : QD.background).ignoresSafeArea())
    }

    /// Debug builds can shrink the app to a folded-phone size to exercise fold/unfold without a Duo.
    private func containerSize(in size: CGSize) -> CGSize {
        guard simulateFold else { return size }
        return CGSize(width: min(390, size.width), height: min(760, size.height))
    }
}
