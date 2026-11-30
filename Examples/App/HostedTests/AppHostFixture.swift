//
//  AppHostFixture.swift
//  StinsenHostedTests
//
//  `Tests/StinsenTests/HostFixture.swift`, for the app host: the same anchor in a navigation
//  controller in a window, the same `settle` helpers, and the same bind. The one difference is
//  where the window comes from: `AppHostWindow.make()`, a window on the app's own scene,
//  instead of a `UIWindow(frame:)` with no scene.
//

import UIKit
@testable import Stinsen

/// Hosted tests restore global misuse hooks after clearing routes with deferred reports.
@MainActor
enum DeferredMisuseReportLifetime {
    private static var hosts: [NavigationHost]?

    static func begin() {
        precondition(hosts == nil, "a report lifetime is already active")
        hosts = []
    }

    static func register(_ host: NavigationHost) {
        hosts?.append(host)
    }

    static func end() {
        guard let owned = hosts else { return }
        for host in owned.reversed() { host.teardown() }
        hosts = nil
    }
}

@MainActor
final class AppHostFixture {

    let window: UIWindow
    let navigation: UINavigationController

    /// The screen the coordinator hangs its own off — the same role the SwiftUI anchor
    /// plays in a real app.
    let base = UIViewController()

    init<T: NavigationCoordinatable>(coordinator: T) {
        window = AppHostWindow.make()
        navigation = UINavigationController(rootViewController: base)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        base.loadViewIfNeeded()
        window.layoutIfNeeded()

        coordinator.host.bind(base: base)
        DeferredMisuseReportLifetime.register(coordinator.host)
        precondition(base.viewIfLoaded?.window != nil,
                     "fixture is not on screen; the coordinator would have nowhere to present")
    }

    /// Lets UIKit finish whatever transition is in flight.
    func settle(_ duration: TimeInterval = 0.8) {
        RunLoop.current.run(until: Date().addingTimeInterval(duration))
    }

    /// Pumps the run loop until `condition` holds, then stops.
    func settle(until condition: () -> Bool, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    deinit {
        window.isHidden = true
    }
}
