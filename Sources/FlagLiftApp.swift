import SwiftUI

@main
struct FlagLiftApp: App {
    init() {
        // Route Rust tracing/idevice logs into the Log tab.
        _ = al_log_init({ _, msg in
            guard let msg else { return }
            LogCenter.shared.append(String(cString: msg))
        }, nil)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
