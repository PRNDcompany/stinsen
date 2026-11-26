//
//  HostFixtureProbeTests.swift
//  StinsenHostedTests
//
//  A measurement, not a promise: does a present finish inside the app host when the screen is
//  in (a) the existing `HostFixture`'s window (a fresh `UIWindow(frame:)` with no scene), and
//  (b) a window on the app's own scene (`AppHostWindow`)? Prints `HOSTFIX_PROBE` lines.
//  Also prints which image the Stinsen classes were loaded from (the app, or this bundle).
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

@MainActor
private final class ProbeCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<ProbeCoordinator>(initial: \.main)
    @Root var main = makeMain
    func makeMain() -> some View { Text("Main") }
}

@MainActor
final class HostFixtureProbeTests: XCTestCase {

    private func imageOfStinsen() -> String {
        class_getImageName(NavigationDelegateProxy.self).map { String(cString: $0) } ?? "nil"
    }

    private func probePresent(_ label: String, window: UIWindow, base: UIViewController) {
        print("HOSTFIX_PROBE[\(label)] windowScene=\(window.windowScene != nil) appScenes=\(UIApplication.shared.connectedScenes.count) baseInWindow=\(base.viewIfLoaded?.window != nil) stinsenImage=\(imageOfStinsen())")

        for animated in [true, false] {
            let screen = UIViewController()
            let t0 = Date()
            var after: TimeInterval?
            let done = expectation(description: "\(label) present animated=\(animated)")
            base.present(screen, animated: animated) {
                after = Date().timeIntervalSince(t0)
                done.fulfill()
            }
            let result = XCTWaiter().wait(for: [done], timeout: 5)
            print("HOSTFIX_PROBE[\(label)] present animated=\(animated) completionFired=\(result == .completed) after=\(after.map { String(format: "%.3fs", $0) } ?? "never(5s)") isBeingPresented=\(screen.isBeingPresented) inWindow=\(screen.viewIfLoaded?.window != nil)")

            let dismissed = expectation(description: "\(label) dismiss animated=\(animated)")
            screen.dismiss(animated: true) { dismissed.fulfill() }
            let dres = XCTWaiter().wait(for: [dismissed], timeout: 5)
            print("HOSTFIX_PROBE[\(label)] dismiss after animated=\(animated) completionFired=\(dres == .completed)")
            XCTAssertEqual(result, .completed, "\(label): present(animated: \(animated)) completes")
        }
    }

    func testHostFixture_presentCompletion_inAppHost() {
        let fixture = HostFixture(coordinator: ProbeCoordinator())
        probePresent("HostFixture", window: fixture.window, base: fixture.base)
    }

    func testAppSceneWindow_presentCompletion_inAppHost() {
        let base = UIViewController()
        let window = AppHostWindow.make()
        window.rootViewController = UINavigationController(rootViewController: base)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        probePresent("AppSceneWindow", window: window, base: base)
        window.isHidden = true
    }
}
