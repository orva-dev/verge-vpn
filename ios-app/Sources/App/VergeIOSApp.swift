import SwiftUI

@main
struct VergeIOSApp: App {
    @StateObject private var engine = VergeIOSEngine()

    var body: some Scene {
        WindowGroup {
            ContentView_iOS()
                .environmentObject(engine)
                .preferredColorScheme(.dark)
        }
    }
}
