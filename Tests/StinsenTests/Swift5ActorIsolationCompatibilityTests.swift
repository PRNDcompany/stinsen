import SwiftUI
import Stinsen

/// Compile-only Swift 5 caller shape: legacy synchronous code can route and pop without
/// adopting MainActor. The test target uses the package's Swift 5 language mode.
func p9cLegacySynchronousRouteAndPop<C: NavigationCoordinatable, Output: View>(
    _ coordinator: C,
    route: KeyPath<C, Stinsen.Transition<C, Presentation, Void, Output>>
) {
    coordinator.route(to: route, ())
    coordinator.popLast()
}
