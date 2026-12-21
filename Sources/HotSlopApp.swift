import SwiftUI

@main
struct HotSlopApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @StateObject private var solarium = SolariumManager()
    @ObservedObject private var logs = LogCenter.shared

    var body: some View {
        TabView {
            SolariumView()
                .tabItem { Label("Liquid Glass", systemImage: "sparkles") }
            LogView()
                .tabItem { Label("Log", systemImage: "terminal") }
        }
        .environmentObject(solarium)
        .environmentObject(logs)
    }
}
