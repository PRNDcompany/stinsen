//
//  TransitionArrivalTests.swift
//  StinsenHostedTests
//
//  U1-D-hosted. The test of `Tests/StinsenTests/TransitionArrivalTests.swift` that waits for a
//  real present transition to finish: two animated presents requested in one turn go one at a
//  time. A bare XCTest host never finishes a present transition, so it could not stand there; the
//  example app (TEST_HOST) can.
//
//  Moved, not rewritten: the original name and body, and the helpers it calls. What differs is
//  the fixture: `HostFixture` here is `AppHostFixture`, a window on the app's scene. The
//  promise asked is in the original's header.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

/// The one swap: the original's `HostFixture` builds a window with no scene.
private typealias HostFixture = AppHostFixture

@MainActor
final class TransitionArrivalTests: XCTestCase {

    private var asserted: [String] = []
    private var observed: [String] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        asserted = []
        observed = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        // `assertionFailure` ends the process, so DEBUG's half of a report goes to a
        // recorder; `observer` is the half that release builds keep.
        PresentationMisuse.assertHandler = { [unowned self] message in self.asserted.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.observed.append(message) }
    }

    override func tearDown() {
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// A coordinator that is told when a screen fails to appear.
    private func makeCoordinator() -> FailureAwareCoordinator { FailureAwareCoordinator() }

    private func animatedPresent() -> AnyPresentationType {
        AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in
                parent.present(viewController, animated: true)
            },
            dismiss: { _ in }
        )
    }

    // MARK: - Moved test

    func testTwoAnimatedPresents_goOneAtATime() {
        let coordinator = makeCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let present = animatedPresent()

        coordinator.route(present, to: Text("first"))
        coordinator.route(present, to: Text("second"))

        let first = fixture.base.presentedViewController
        XCTAssertNotNil(first, "the first was presented")
        XCTAssertNil(first?.presentedViewController, "the second was not handed over on top of it")
        XCTAssertEqual(coordinator.stack.value.map(\.state), [.live, .pending])

        fixture.awaitHostIdle(of: [coordinator.host], "the second follows once the first is over",
                              until: { first?.presentedViewController != nil }, timeout: 3)

        XCTAssertNotNil(first?.presentedViewController, "and follows once the first is over")
        XCTAssertTrue(coordinator.failures.isEmpty)
    }
}

// MARK: - Test Helpers

@MainActor
private final class FailureAwareCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<FailureAwareCoordinator>(initial: \.main)

    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    /// The screens reported as appearing. The coordinator's own anchor is among them, so a test
    /// asks about the screen it cares about, not whether the list is empty.
    private(set) var appeared: [UIViewController] = []

    func screenDidAppear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        appeared.append(viewController)
    }

    /// Called as the first thing `screenDidFailToAppear` does, to see where it falls among
    /// the other things a failure sets off.
    var didFail: (() -> Void)?

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        didFail?()
        failures.append((route, reason))
    }

    func makeMain() -> some View {
        Text("Main")
    }
}
