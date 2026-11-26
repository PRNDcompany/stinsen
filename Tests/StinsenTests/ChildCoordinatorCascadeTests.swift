//
//  ChildCoordinatorCascadeTests.swift
//  StinsenTests
//
//  The teardown cascade follows `ChildCoordinatorExposing`, not a list of coordinator
//  types. These ask it the way an app would: with a coordinator the library has never
//  heard of, which takes part in the cascade by adopting that one protocol.
//
//  Same setting as `testDismissingATabCoordinatorTearsDownTheFlowsInsideItsTabs`: nothing
//  is bound to UIKit, a parent routes a coordinator and then closes it, and what is
//  counted is how often the screens underneath were told.
//

import XCTest
@testable import Stinsen
import SwiftUI

@MainActor
final class ChildCoordinatorCascadeTests: XCTestCase {

    private var parent: TestNavigationCoordinator!

    override func setUp() {
        super.setUp()
        parent = TestNavigationCoordinator()
        parent.setupRoot()
    }

    override func tearDown() {
        parent = nil
        super.tearDown()
    }

    // MARK: - A custom coordinator

    /// The reason the cascade reads a protocol: an app's own coordinator, which is only
    /// `Coordinatable`, is closed with its screen, and the screens of the flow it holds
    /// are told once — no more, no less.
    func testClosingACustomCoordinatorRunsTheGrandchildScreensOnDismissOnce() {
        var fired = 0
        let grandchild = TestChildCoordinator()
        grandchild.route(.push, to: Text("deep"), onDismiss: { fired += 1 })
        XCTAssertEqual(grandchild.stack.value.count, 1)

        parent.route(.modal, to: ExposingCustomCoordinator(holding: [grandchild]))
        parent.popLast()

        XCTAssertEqual(fired, 1, "the cascade went through the custom coordinator to the flow it holds")
        XCTAssertEqual(grandchild.stack.value.count, 0)
    }

    func testClosingACustomCoordinatorTellsEveryChildItExposes() {
        var firedA = 0
        var firedB = 0
        let first = TestChildCoordinator()
        first.route(.push, to: Text("a"), onDismiss: { firedA += 1 })
        let second = TestChildCoordinator()
        second.route(.push, to: Text("b"), onDismiss: { firedB += 1 })

        parent.route(.modal, to: ExposingCustomCoordinator(holding: [first, second]))
        parent.popLast()

        XCTAssertEqual(firedA, 1)
        XCTAssertEqual(firedB, 1)
    }

    /// A custom coordinator inside a custom coordinator: the cascade is not limited to one
    /// level of coordinators the library does not ship.
    func testClosingACustomCoordinatorReachesAFlowHeldByACustomCoordinatorItHolds() {
        var fired = 0
        let grandchild = TestChildCoordinator()
        grandchild.route(.push, to: Text("deep"), onDismiss: { fired += 1 })
        let inner = ExposingCustomCoordinator(holding: [grandchild])

        parent.route(.modal, to: ExposingCustomCoordinator(holding: [inner]))
        parent.popLast()

        XCTAssertEqual(fired, 1)
    }

    /// Pins today's behaviour, not a promise: a coordinator that holds a flow and does not
    /// say so is a dead end for the cascade. Its grandchild's screens stay on the books and
    /// their `onDismiss` never runs. Exposing the child is the way in, and this is what
    /// "not exposing" costs.
    func testClosingACustomCoordinator_withoutExposing_doesNotRunTheGrandchildOnDismiss() {
        var fired = 0
        let grandchild = TestChildCoordinator()
        grandchild.route(.push, to: Text("deep"), onDismiss: { fired += 1 })

        parent.route(.modal, to: SilentCustomCoordinator(holding: [grandchild]))
        parent.popLast()

        XCTAssertEqual(fired, 0, "nothing told the grandchild, because nothing said it was there")
        XCTAssertEqual(grandchild.stack.value.count, 1)
    }

    /// The custom coordinator's own `onDismiss` is the parent's record's, and is not
    /// affected by whether the custom coordinator exposes anything.
    func testClosingACustomCoordinator_withoutExposing_stillRunsItsOwnRecordsOnDismiss() {
        var fired = 0

        parent.route(.modal, to: SilentCustomCoordinator(holding: []), onDismiss: { fired += 1 })
        parent.popLast()

        XCTAssertEqual(fired, 1)
    }

    // MARK: - Which hosts a flow is watched by

    /// Asked of a coordinator the library has never heard of, and without binding anything: the
    /// answer is read-only, so a host nobody has bound is still a host nobody has bound.
    func testHostsUnder_followsExposedChildren_withoutBindingAnything() {
        let grandchild = TestChildCoordinator()
        let custom = ExposingCustomCoordinator(holding: [grandchild])

        let hosts = NavigationHost.hosts(under: custom)

        XCTAssertEqual(hosts.count, 1)
        XCTAssertTrue(hosts.first === grandchild.stack.host)
        XCTAssertNil(grandchild.stack.host.owner, "asking did not bind the host to its coordinator")
    }

    func testHostsUnder_aNavigationCoordinator_isItsOwnHostAndThoseOfItsRoutes() {
        let grandchild = TestChildCoordinator()
        let child = TestChildCoordinator()
        child.route(.push, to: ExposingCustomCoordinator(holding: [grandchild]))

        let hosts = NavigationHost.hosts(under: child)

        XCTAssertEqual(hosts.count, 2)
        XCTAssertTrue(hosts.first === child.stack.host)
        XCTAssertTrue(hosts.last === grandchild.stack.host)
    }

    // MARK: - Through a tab coordinator

    /// The tab coordinator fans out through the same protocol, and the cascade does not
    /// stop at the first coordinator it meets that is not a navigation coordinator: a
    /// tab that holds a custom coordinator that holds a flow.
    func testClosingATabCoordinatorReachesAFlowHeldByACustomCoordinatorInATab() {
        var fired = 0
        let grandchild = TestChildCoordinator()
        grandchild.route(.push, to: Text("deep"), onDismiss: { fired += 1 })
        let tabs = ImperativeTabCoordinator()
        tabs.setupAllTabs()
        tabs.addTab(ExposingCustomCoordinator(holding: [grandchild]), tabItem: { _ in Text("tab") })

        parent.route(.modal, to: tabs)
        parent.popLast()

        XCTAssertEqual(fired, 1)
        XCTAssertEqual(grandchild.stack.value.count, 0)
    }

    /// And the other way round: a custom coordinator that holds a tab coordinator whose
    /// tab has a flow open in it.
    func testClosingACustomCoordinatorReachesTheFlowsInsideTheTabsItHolds() {
        var fired = 0
        let tabs = ImperativeTabCoordinator()
        tabs.setupAllTabs()
        let insideTab = TestChildCoordinator()
        tabs.addTab(insideTab, tabItem: { _ in Text("tab") })
        insideTab.route(.push, to: Text("deep"), onDismiss: { fired += 1 })

        parent.route(.modal, to: ExposingCustomCoordinator(holding: [tabs]))
        parent.popLast()

        XCTAssertEqual(fired, 1)
        XCTAssertEqual(insideTab.stack.value.count, 0)
    }

    /// Every tab that is a coordinator is told, a view tab beside them is skipped, and
    /// each flow is told once.
    func testClosingATabCoordinatorTellsEachCoordinatorTabOnce() {
        var firedA = 0
        var firedB = 0
        let tabs = ImperativeTabCoordinator()
        tabs.setupAllTabs()
        let first = TestChildCoordinator()
        let second = TestChildCoordinator()
        tabs.addTab(first, tabItem: { _ in Text("first") })
        tabs.addTab(Text("view"), tabItem: { _ in Text("view") })
        tabs.addTab(second, tabItem: { _ in Text("second") })
        first.route(.push, to: Text("a"), onDismiss: { firedA += 1 })
        second.route(.push, to: Text("b"), onDismiss: { firedB += 1 })

        parent.route(.modal, to: tabs)
        parent.popLast()

        XCTAssertEqual(firedA, 1)
        XCTAssertEqual(firedB, 1)
    }

    // MARK: - Through a wrapper

    func testClosingAWrapperReachesAFlowHeldByTheCustomCoordinatorItWraps() {
        var fired = 0
        let grandchild = TestChildCoordinator()
        grandchild.route(.push, to: Text("deep"), onDismiss: { fired += 1 })

        parent.route(.modal, to: NavigationViewCoordinator(ExposingCustomCoordinator(holding: [grandchild])))
        parent.popLast()

        XCTAssertEqual(fired, 1)
    }
}

// MARK: - Test Helpers

/// What an app writes: a coordinator that is only `Coordinatable` and holds flows of its
/// own. Does not say what it holds.
@MainActor
private class SilentCustomCoordinator: Coordinatable {
    weak var parent: ChildDismissable?
    let held: [AnyObject]

    init(holding children: [AnyObject]) {
        held = children
    }

    func view() -> AnyView {
        AnyView(EmptyView())
    }

    func dismissChild<T: Coordinatable>(coordinator: T, action: (() -> Void)?) {
        action?()
    }
}

/// The same coordinator, saying what it holds. The only difference is the adoption.
@MainActor
private final class ExposingCustomCoordinator: SilentCustomCoordinator, ChildCoordinatorExposing {
    var childCoordinators: [AnyObject] { held }
}
