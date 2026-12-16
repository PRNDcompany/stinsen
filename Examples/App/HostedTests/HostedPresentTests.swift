//
//  HostedPresentTests.swift
//  StinsenHostedTests
//
//  Pure UIKit, no Stinsen. Runs inside the example iOS app (TEST_HOST), so there is a real
//  key window. Measures whether a present / dismiss transition reports completion there,
//  the same fact `ArrivalMeasurementTests.testMeasurement_animatedPresentRightAfterReturn`
//  could not get in a bare XCTest host.
//

import UIKit
import XCTest

@MainActor
final class HostedPresentTests: XCTestCase {

    private let limit: TimeInterval = 5

    func testPresentCompletion_inAppHost() throws {
        continueAfterFailure = true

        guard let window = keyWindow(timeout: 15) else {
            print("HOSTED_PRESENT noKeyWindow scenes=\(UIApplication.shared.connectedScenes.count)")
            XCTFail("the app host has no key window within 15s")
            return
        }
        print("HOSTED_PRESENT keyWindow=\(type(of: window)) root=\(String(describing: window.rootViewController.map { type(of: $0) })) scenes=\(UIApplication.shared.connectedScenes.count)")

        for animated in [true, false] {
            guard let presenter = topViewController(of: window) else {
                XCTFail("no presenter")
                return
            }
            let screen = UIViewController()
            screen.view.backgroundColor = .systemTeal

            let t0 = Date()
            var presentedAfter: TimeInterval?
            let presented = expectation(description: "present animated=\(animated)")
            presenter.present(screen, animated: animated) {
                presentedAfter = Date().timeIntervalSince(t0)
                presented.fulfill()
            }
            print("HOSTED_PRESENT present animated=\(animated) returned isBeingPresented=\(screen.isBeingPresented) presentedIsScreen=\(presenter.presentedViewController === screen)")
            let presentResult = XCTWaiter().wait(for: [presented], timeout: limit)
            let presentFired = presentResult == .completed
            print("HOSTED_PRESENT present animated=\(animated) completionFired=\(presentFired) after=\(presentedAfter.map { String(format: "%.3fs", $0) } ?? "never(\(limit)s)") isBeingPresented=\(screen.isBeingPresented) inWindow=\(screen.viewIfLoaded?.window != nil)")
            XCTAssertTrue(presentFired, "present(animated: \(animated)) completion arrives within \(limit)s")

            let t1 = Date()
            var dismissedAfter: TimeInterval?
            let dismissed = expectation(description: "dismiss after animated=\(animated) present")
            screen.dismiss(animated: true) {
                dismissedAfter = Date().timeIntervalSince(t1)
                dismissed.fulfill()
            }
            let dismissResult = XCTWaiter().wait(for: [dismissed], timeout: limit)
            let dismissFired = dismissResult == .completed
            print("HOSTED_PRESENT dismiss(animated: true) after present animated=\(animated) completionFired=\(dismissFired) after=\(dismissedAfter.map { String(format: "%.3fs", $0) } ?? "never(\(limit)s)") stillPresented=\(presenter.presentedViewController != nil)")
            XCTAssertTrue(dismissFired, "dismiss(animated: true) completion arrives within \(limit)s after present(animated: \(animated))")
        }
    }

    /// The app host's key window, once the app has one (layer 4: no signal says the scene is ready).
    private func keyWindow(timeout: TimeInterval) -> UIWindow? {
        func current() -> UIWindow? {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
            return windows.first(where: { $0.isKeyWindow && $0.rootViewController != nil })
        }
        awaitObserved("the app host has a key window", timeout: timeout, failsOnTimeout: false) { current() != nil }
        return current()
    }

    private func topViewController(of window: UIWindow) -> UIViewController? {
        var top = window.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
