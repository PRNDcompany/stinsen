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

final class HostedPresentTests: XCTestCase {

    private let limit: TimeInterval = 5

    func testPresentCompletion_inAppHost() throws {
        continueAfterFailure = true

        guard let window = waitForKeyWindow(timeout: 15) else {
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

    private func waitForKeyWindow(timeout: TimeInterval) -> UIWindow? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
            if let key = windows.first(where: { $0.isKeyWindow }), key.rootViewController != nil { return key }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        } while Date() < deadline
        return nil
    }

    private func topViewController(of window: UIWindow) -> UIViewController? {
        var top = window.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
