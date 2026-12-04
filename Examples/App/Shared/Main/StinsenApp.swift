import SwiftUI

import Stinsen

@MainActor
enum AppEntryMarker {
    static var mode: String = "unset"
}

@available(iOS 14.0, *)
struct StinsenApp: App {
    init() {
        AppEntryMarker.mode = "swiftui"
    }

    var body: some Scene {
        WindowGroup {
            MainCoordinator()
                .view()
        }
    }
}
