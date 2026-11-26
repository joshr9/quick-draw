import SwiftUI

@main
struct QuickDrawSpikeApp: App {
    @AppStorage("appearance") private var appearance: AppearanceSetting = .system

    var body: some Scene {
        WindowGroup {
            ContentView().preferredColorScheme(appearance.colorScheme)
        }
    }
}
