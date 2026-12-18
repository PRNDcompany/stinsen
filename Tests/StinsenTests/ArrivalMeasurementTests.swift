//
//  ArrivalMeasurementTests.swift
//  StinsenTests
//
//  U1-B1 promise 4: what UIKit says the instant a presentation returns.
//
//  The arrival judgement reads UIKit right after a presenting closure returns — "is the
//  screen in `viewControllers` / `presentedViewController`", "is there a
//  `transitionCoordinator` to ride" — and the design rests on those reads being true for an
//  *animated* push and an *animated* present, not only for `animated: false`. Nothing in the
//  suite established that (`ScreenChainTests` only covers `animated: false`).
//
//  So these tests measure first and assert only what holds either way. Each one prints a
//  line starting `ARRIVAL_MEASUREMENT` and attaches the same text, and the first run's
//  output is what the judgement design is checked against. A failure here is a broken
//  fixture, never a verdict on the design.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

@MainActor
final class ArrivalMeasurementTests: XCTestCase {

    // MARK: - Recording

    private func record(_ name: String, _ facts: [(String, String)]) {
        let text = facts.map { "\($0.0)=\($0.1)" }.joined(separator: " ")
        print("ARRIVAL_MEASUREMENT \(name) \(text)")
        let attachment = XCTAttachment(string: "\(name)\n" + facts.map { "\($0.0) = \($0.1)" }.joined(separator: "\n"))
        attachment.name = "ARRIVAL_MEASUREMENT \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func describe(_ coordinator: UIViewControllerTransitionCoordinator?) -> String {
        guard let coordinator else { return "nil" }
        return "non-nil(isAnimated=\(coordinator.isAnimated))"
    }

    /// Registers a completion on `coordinator` the way the host would, and reports whether
    /// UIKit accepted it and how long it took to be called.
    private func measureCompletion(
        of coordinator: UIViewControllerTransitionCoordinator?,
        fixture: HostFixture
    ) -> [(String, String)] {
        guard let coordinator else {
            return [("completionRegistered", "n/a"), ("completionFired", "n/a")]
        }
        var fired = false
        let completed = expectation(description: "UIKit calls the completion registered on the transition coordinator")
        let start = Date()
        let registered = coordinator.animate(alongsideTransition: nil) { _ in
            fired = true
            completed.fulfill()
        }
        // The completion not coming is a result here ("never(2s)"), not a failure, so the wait is the
        // waiter's own and its outcome is read from `fired`.
        _ = XCTWaiter().wait(for: [completed], timeout: 2)
        let elapsed = fired ? String(format: "%.3fs", Date().timeIntervalSince(start)) : "never(2s)"
        return [
            ("completionRegistered", "\(registered)"),
            ("completionFired", "\(fired)"),
            ("completionAfter", elapsed),
        ]
    }

    // MARK: - Push

    func testMeasurement_animatedPushRightAfterReturn() {
        let fixture = HostFixture(coordinator: TestReentryCoordinator())
        let screen = UIViewController()

        fixture.navigation.pushViewController(screen, animated: true)

        let inStack = fixture.navigation.viewControllers.contains { $0 === screen }
        let navCoordinator = fixture.navigation.transitionCoordinator
        let screenCoordinator = screen.transitionCoordinator
        var facts: [(String, String)] = [
            ("inViewControllers", "\(inStack)"),
            ("isAttachedToHierarchy", "\(screen.isAttachedToHierarchy)"),
            ("navigationControllerSet", "\(screen.navigationController != nil)"),
            ("viewLoaded", "\(screen.isViewLoaded)"),
            ("inWindow", "\(screen.viewIfLoaded?.window != nil)"),
            ("navTransitionCoordinator", describe(navCoordinator)),
            ("screenTransitionCoordinator", describe(screenCoordinator)),
        ]
        facts += measureCompletion(of: screenCoordinator ?? navCoordinator, fixture: fixture)
        record("push-animated", facts)

        fixture.awaitObserved("fixture.navigation.transitionCoordinator == nil && screen.viewIf ...", timeout: 3, until: { fixture.navigation.transitionCoordinator == nil && screen.viewIfLoaded?.window != nil })
        XCTAssertTrue(fixture.navigation.viewControllers.contains { $0 === screen }, "the push lands either way")
    }

    /// The window the NavigationHost comment describes: a second push issued straight after
    /// the first one returns. Measured rather than assumed, because the queue's whole shape
    /// depends on whether it is dropped.
    func testMeasurement_secondAnimatedPushInTheSameTurn() {
        let fixture = HostFixture(coordinator: TestReentryCoordinator())
        let first = UIViewController()
        let second = UIViewController()

        fixture.navigation.pushViewController(first, animated: true)
        fixture.navigation.pushViewController(second, animated: true)

        let immediately = fixture.navigation.viewControllers.count
        fixture.awaitObserved("fixture.navigation.transitionCoordinator == nil && second.viewIf ...", timeout: 3, until: { fixture.navigation.transitionCoordinator == nil && second.viewIfLoaded?.window != nil })
        record("second-push-same-turn", [
            ("countRightAfter", "\(immediately)"),
            ("countAfterSettle", "\(fixture.navigation.viewControllers.count)"),
            ("secondInStack", "\(fixture.navigation.viewControllers.contains { $0 === second })"),
        ])

        XCTAssertTrue(fixture.navigation.viewControllers.contains { $0 === first }, "the first push lands either way")
    }

    func testMeasurement_unanimatedPushRightAfterReturn() {
        let fixture = HostFixture(coordinator: TestReentryCoordinator())
        let screen = UIViewController()

        fixture.navigation.pushViewController(screen, animated: false)

        record("push-unanimated", [
            ("inViewControllers", "\(fixture.navigation.viewControllers.contains { $0 === screen })"),
            ("isAttachedToHierarchy", "\(screen.isAttachedToHierarchy)"),
            ("viewLoaded", "\(screen.isViewLoaded)"),
            ("inWindow", "\(screen.viewIfLoaded?.window != nil)"),
            ("navTransitionCoordinator", describe(fixture.navigation.transitionCoordinator)),
            ("screenTransitionCoordinator", describe(screen.transitionCoordinator)),
        ])

        XCTAssertTrue(fixture.navigation.viewControllers.contains { $0 === screen }, "an unanimated push is in the stack on return")
    }

    // MARK: - Present

    func testMeasurement_animatedPresentRightAfterReturn() {
        let fixture = HostFixture(coordinator: TestReentryCoordinator())
        let screen = UIViewController()

        fixture.base.present(screen, animated: true)

        let presenterCoordinator = fixture.base.transitionCoordinator
        let screenCoordinator = screen.transitionCoordinator
        var facts: [(String, String)] = [
            ("presentedViewControllerIsScreen", "\(fixture.base.presentedViewController === screen)"),
            ("presentingViewControllerSet", "\(screen.presentingViewController != nil)"),
            ("isBeingPresented", "\(screen.isBeingPresented)"),
            ("isAttachedToHierarchy", "\(screen.isAttachedToHierarchy)"),
            ("viewLoaded", "\(screen.isViewLoaded)"),
            ("inWindow", "\(screen.viewIfLoaded?.window != nil)"),
            ("presenterTransitionCoordinator", describe(presenterCoordinator)),
            ("screenTransitionCoordinator", describe(screenCoordinator)),
        ]
        facts += measureCompletion(of: screenCoordinator ?? presenterCoordinator, fixture: fixture)
        record("present-animated", facts)

        // A bare XCTest host may never report the present as over, so running out the ceiling is not a failure
        // here; the assertion below says what has to hold either way.
        awaitObserved("the presented screen is in a window and no longer being presented", timeout: 3, failsOnTimeout: false, until: { screen.viewIfLoaded?.window != nil && !screen.isBeingPresented })
        XCTAssertTrue(fixture.base.presentedViewController === screen, "the presentation lands either way")
    }

    // MARK: - Who keeps a screen alive

    /// A custom presentation that does nothing, with SwiftUI content: nobody but the host's
    /// own local holds the view controller it built. Whether it is already gone once the
    /// call returns, or only a run loop turn later, decides where "the screen can no longer
    /// arrive" can be read.
    func testMeasurement_viewControllerOfAPresentationThatShowsNothing() {
        // The host reports a screen that never arrives; `assertionFailure` would end the
        // process, so the report goes to a recorder for the length of this test.
        let originalHandler = PresentationMisuse.assertHandler
        DeferredMisuseReportLifetime.begin()
        var reportDelivered = false
        let reportSeen = expectation(description: "the misuse report was delivered")
        PresentationMisuse.assertHandler = { _ in
            reportDelivered = true
            reportSeen.fulfill()
        }
        defer {
            DeferredMisuseReportLifetime.end()
            PresentationMisuse.assertHandler = originalHandler
        }

        let coordinator = TestReentryCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let doNothing = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { _, _ in },
            dismiss: { _ in }
        )

        autoreleasepool {
            coordinator.route(doNothing, to: Text("nothing"))
        }
        let rightAfter = coordinator.stack.value.first?.viewController != nil

        var afterOneTurn: Bool?
        let turnPassed = expectation(description: "one run loop turn passed")
        DispatchQueue.main.async {
            afterOneTurn = coordinator.stack.value.first?.viewController != nil
            turnPassed.fulfill()
        }
        wait(for: [turnPassed, reportSeen], timeout: 1)

        record("nothing-shown-viewController-alive", [
            ("rightAfterReturn", "\(rightAfter)"),
            ("afterOneRunLoopTurn", "\(afterOneTurn.map(String.init) ?? "not-measured")"),
        ])
        XCTAssertNotNil(afterOneTurn, "the measurement ran")
        XCTAssertTrue(reportDelivered, "the report arrived before the handler was restored")
    }
}
