import SwiftUI

@main
struct VergeIOSApp: App {
    @StateObject private var engine = VergeIOSEngine()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView_iOS()
                .environmentObject(engine)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    engine.handleIncomingURL(url)
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            engine.handleScenePhaseChange(newPhase)
        }
    }
}
