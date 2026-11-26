//
//  PresentationTargetTests.swift
//  StinsenTests
//
//  U1-B3: a custom push is handed its navigation container by the core instead of
//  looking for one. This file pins the half that lives on `AnyPresentationType` — which
//  target a value carries, that erasing it again does not lose it, and that the one way
//  to bypass the core (calling the public `presented(parent:)` directly) is a trap with
//  no fallback. The core reading the target is a later change.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

@MainActor
final class PresentationTargetTests: XCTestCase {

    private var reports: [String] = []
    private var originalHandler: ((String) -> Void)!

    override func setUp() {
        super.setUp()
        reports = []
        originalHandler = PresentationMisuse.assertHandler
        // `assertionFailure` ends the process, so a test that provokes the trap swaps it
        // for a recorder.
        PresentationMisuse.assertHandler = { [unowned self] message in
            self.reports.append(message)
        }
    }

    override func tearDown() {
        PresentationMisuse.assertHandler = originalHandler
        originalHandler = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makePushShaped(
        push: @escaping (UINavigationController, UIViewController) -> Void = { _, _ in }
    ) -> AnyPresentationType {
        AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            push: push,
            dismiss: { _ in }
        )
    }

    private func isNavigationContainer(_ target: PresentationTarget?) -> Bool {
        if case .navigationContainer = target { return true }
        return false
    }

    private func isFrontmostScreen(_ target: PresentationTarget?) -> Bool {
        if case .frontmostScreen = target { return true }
        return false
    }

    // MARK: - Which target a value carries

    func testPushShapedInit_targetIsNavigationContainer() {
        XCTAssertTrue(isNavigationContainer(makePushShaped().target))
    }

    func testPushShapedInit_kindDefaultsToPush_andIsNotBuiltIn() {
        let presentation = makePushShaped()
        XCTAssertEqual(presentation.kind, .push)
        XCTAssertFalse(presentation.isBuiltIn,
                       "an app's own push is not the library's: its dismiss closure must still run")
    }

    func testOldInitWithDismiss_targetIsFrontmostScreen() {
        let presentation = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in parent.present(viewController, animated: false) },
            dismiss: { _ in }
        )
        XCTAssertTrue(isFrontmostScreen(presentation.target))
    }

    func testOldInitWithoutDismiss_targetIsFrontmostScreen() {
        let presentation = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in parent.present(viewController, animated: false) }
        )
        XCTAssertTrue(isFrontmostScreen(presentation.target))
    }

    func testErasedUIKitPresentation_targetIsFrontmostScreen() {
        let presentation = AnyPresentationType(UIKitPresentation(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in parent.present(viewController, animated: false) },
            dismiss: { _ in }
        ))
        XCTAssertTrue(isFrontmostScreen(presentation.target))
    }

    // MARK: - Erasing again keeps it

    func testErasingAPushShapedValueAgain_keepsNavigationContainer() {
        let once = makePushShaped()
        let twice = AnyPresentationType(once)
        XCTAssertTrue(isNavigationContainer(twice.target))
    }

    func testRouteOverloads_keepNavigationContainerThroughTheSecondErasure() {
        let coordinator = TestNavigationCoordinator()
        var receivedNavigation: UINavigationController?
        let presentation = makePushShaped(push: { navigation, _ in receivedNavigation = navigation })

        // `route(_:to:)` takes an `AnyPresentationType` and hands it to `appendRecord` as
        // a `PresentationType`, which erases it a second time.
        coordinator.route(presentation, to: UIViewController())
        coordinator.route(presentation, to: Text("view"))

        let records = coordinator.host.records
        XCTAssertEqual(records.count, 2)
        for record in records {
            XCTAssertTrue(isNavigationContainer(record.presentation.target),
                          "the target did not survive being erased twice")
        }

        // And it is still the closure the app wrote, not a stand-in.
        guard case .navigationContainer(let push)? = records.first?.presentation.target else {
            return XCTFail("expected a navigation container target")
        }
        let navigation = UINavigationController()
        XCTAssertTrue(push(navigation, UIViewController()))
        XCTAssertTrue(receivedNavigation === navigation)
    }

    func testRouteOverload_keepsFrontmostScreenForOldInit() {
        let coordinator = TestNavigationCoordinator()
        let presentation = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in parent.present(viewController, animated: false) }
        )
        coordinator.route(presentation, to: UIViewController())
        XCTAssertTrue(isFrontmostScreen(coordinator.host.records.last?.presentation.target))
    }

    // MARK: - The public present path is a trap

    func testPublicPresented_onPushShapedValue_reportsAndDoesNotPush() {
        var pushCalled = false
        let presentation = makePushShaped(push: { _, _ in pushCalled = true })
        let content = presentation.makeViewController(content: Text("x"))

        // The parent sits inside a navigation controller on purpose: a fallback to
        // `parent.navigationController` would push here, and must not.
        let parent = UIViewController()
        let navigation = UINavigationController(rootViewController: parent)
        navigation.loadViewIfNeeded()

        presentation.presented(parent: parent, content: content, onAppeared: {}, onDismissed: {})

        XCTAssertEqual(reports.count, 1, "the trap must report exactly once")
        XCTAssertFalse(pushCalled, "the push closure is for the core to call, not the present path")
        XCTAssertEqual(navigation.viewControllers.count, 1,
                       "nothing may be pushed through parent.navigationController")
        XCTAssertNil(content.parent)
    }

    func testPublicPresented_onPushShapedValue_reportsAfterReErasureToo() {
        let presentation = AnyPresentationType(makePushShaped())
        let content = presentation.makeViewController(content: Text("x"))

        presentation.presented(parent: UIViewController(), content: content,
                               onAppeared: {}, onDismissed: {})

        XCTAssertEqual(reports.count, 1)
    }

    func testPublicPresented_onOldInitValue_isNotATrap() {
        var presentedFrom: UIViewController?
        let presentation = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, _ in presentedFrom = parent }
        )
        let parent = UIViewController()
        let content = presentation.makeViewController(content: Text("x"))

        presentation.presented(parent: parent, content: content, onAppeared: {}, onDismissed: {})

        XCTAssertTrue(reports.isEmpty)
        XCTAssertTrue(presentedFrom === parent)
    }

    func testPushClosure_givenAViewControllerOfTheWrongType_reportsInsteadOfCrashing() {
        var pushed = false
        let presentation = AnyPresentationType(
            make: { content, _ -> UIHostingController<AnyView> in UIHostingController(rootView: content) },
            push: { _, _ in pushed = true },
            dismiss: { _ in }
        )
        guard case .navigationContainer(let push) = presentation.target else {
            return XCTFail("expected a navigation container target")
        }

        let didPush = push(UINavigationController(), UIViewController())

        XCTAssertEqual(reports.count, 1)
        XCTAssertFalse(pushed)
        XCTAssertFalse(didPush, "and says so, so the core does not wait for a screen that is not coming")
    }
}
