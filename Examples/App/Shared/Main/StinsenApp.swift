import SwiftUI

import Stinsen

enum AppEntryMarker {
    static var mode: String = "swiftui"
}

@available(iOS 14.0, *)
struct StinsenApp: App {
    var body: some Scene {
        WindowGroup {
            MainCoordinator()
                .view()
        }
    }
}
