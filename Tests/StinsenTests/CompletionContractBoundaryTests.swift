//
//  CompletionContractBoundaryTests.swift
//  StinsenTests
//
//  R1.4c. The edges of the completion contract that the documentation of `dismissCoordinator`
//  states: when `action` runs relative to the call that was given it (a), whether the closures
//  of calls that will not run them are let go (b), and the order of the actions of closes that
//  queue behind each other (c). The expectations were read off the code of the time
//  (`NavigationHost.unwind`); a red test here is a place where the code and the words differ.
//
//  Waits end on their event: the action the test hands the call (`awaitCallback`). "No further call comes" is
//  a route sent behind the rest (`awaitSentinel`): once it has arrived, whatever the earlier calls set off has
//  been handled, and the counts are read after it.
//

import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

/// What a closure captures, to ask afterwards whether the closure has been let go.
@MainActor
final class CompletionProbe {}

@MainActor
final class CompletionContractBoundaryTests: XCTestCase {

    private var fixtures: [HostFixture] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?
    private var misuse: [String] = []

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        misuse = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        // `assertionFailure` ends the process, so DEBUG's half of a report is swallowed here.
        // Reports are counted once, through the observer: `report` calls the observer for every
        // report and the assert handler only for those that assert in DEBUG, so counting both
        // would count one report twice.
        PresentationMisuse.assertHandler = { _ in }
        PresentationMisuse.observer = { [unowned self] message in self.misuse.append(message) }
    }

    override func tearDown() {
        fixtures = []
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// A route behind everything already queued on `coordinator`. Once it has arrived, whatever the calls
    /// before it set off has been handled, so a count read after it is final: "no further call comes"
    /// without a window.
    private func awaitSentinel(
        on coordinator: TestNavigationCoordinator,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        coordinator.route(.push(), to: Text("sentinel"), id: "sentinel")
        guard let sentinel = coordinator.stack.value.last(where: { $0.route.name == "sentinel" }) else {
            return XCTFail("the sentinel route was not recorded", file: file, line: line)
        }
        awaitArrival(of: sentinel.id, on: coordinator.host, "the sentinel route arrives after everything queued before it",
                     file: file, line: line)
    }

    private func mounted() -> TestNavigationCoordinator {
        let coordinator = TestNavigationCoordinator()
        fixtures.append(HostFixture(coordinator: coordinator))
        return coordinator
    }

    /// Runs `call` with a probe the closure it makes captures, and says whether the probe is gone
    /// once `call` has returned.
    private func closureIsLetGo(_ call: (CompletionProbe) -> Void) -> Bool {
        weak var probe: CompletionProbe?
        autoreleasepool {
            let held = CompletionProbe()
            probe = held
            call(held)
        }
        return probe == nil
    }

    // MARK: - (a) before or after the call returns

    /// Nothing is open and nothing is moving: `action` still runs after the call has returned, a
    /// turn later. Measured on the empty stack, for `popLast` and for `popToRoot`.
    func testPopLast_emptyStack_noTransition_actionRunsAfterTheCallReturns() {
        let coordinator = mounted()
        var ran = 0
        awaitCallback("the action of popLast on an empty stack runs") { fulfill in
            coordinator.popLast { ran += 1; fulfill() }
            XCTAssertEqual(ran, 0, "empty stack, nothing in flight: the action is not run inside the call")
        }
        awaitSentinel(on: coordinator)
        XCTAssertEqual(ran, 1)
    }

    func testPopToRoot_emptyStack_noTransition_actionRunsAfterTheCallReturns() {
        let coordinator = mounted()
        var ran = 0
        awaitCallback("the action of popToRoot on an empty stack runs") { fulfill in
            coordinator.popToRoot { ran += 1; fulfill() }
            XCTAssertEqual(ran, 0, "empty stack, nothing in flight: the action is not run inside the call")
        }
        awaitSentinel(on: coordinator)
        XCTAssertEqual(ran, 1)
    }

    /// A parent that has nothing on its stack when a child asks to be closed (`dismissChild`'s empty-stack
    /// early return) runs the action a turn later too.
    func testDismissChild_emptyStack_actionRunsAfterTheCallReturns() {
        let coordinator = mounted()
        let child = TestNavigationCoordinator()
        var ran = 0
        awaitCallback("the action of dismissChild with nothing to close runs") { fulfill in
            coordinator.dismissChild(coordinator: child) { ran += 1; fulfill() }
            XCTAssertEqual(ran, 0, "nothing to close: the action is not run inside the call")
        }
        awaitSentinel(on: coordinator)
        XCTAssertEqual(ran, 1)
    }

    /// A screen has just been asked for, so its transition is in flight: the close waits behind it
    /// and the action comes in a later turn.
    func testPopLast_whileAScreenIsArriving_actionRunsAfterTheCallReturns() {
        let coordinator = mounted()
        coordinator.route(to: \.detailView)
        var ran = 0
        awaitCallback("the action of popLast behind the arriving screen runs") { fulfill in
            coordinator.popLast { ran += 1; fulfill() }
            XCTAssertEqual(ran, 0, "a transition is in flight: the action is not run inside the call")
        }
        XCTAssertEqual(ran, 1)
        awaitSentinel(on: coordinator)
        XCTAssertEqual(ran, 1)
    }

    func testPopToRoot_whileAScreenIsArriving_actionRunsAfterTheCallReturns() {
        let coordinator = mounted()
        coordinator.route(to: \.detailView)
        var ran = 0
        awaitCallback("the action of popToRoot behind the arriving screen runs") { fulfill in
            coordinator.popToRoot { ran += 1; fulfill() }
            XCTAssertEqual(ran, 0, "a transition is in flight: the action is not run inside the call")
        }
        XCTAssertEqual(ran, 1)
        awaitSentinel(on: coordinator)
        XCTAssertEqual(ran, 1)
    }

    // MARK: - (b) a call that will not run its action lets the closure go

    func testPopTo_unknownName_returnsFalseAndLetsTheClosureGo() {
        let coordinator = mounted()
        var found = true
        XCTAssertTrue(closureIsLetGo { probe in
            found = coordinator.popTo(id: "nowhere") { _ = probe }
        })
        XCTAssertFalse(found)
    }

    func testDismissCoordinator_askedAgainAfterItClosed_letsTheClosureGo() {
        let coordinator = mounted()
        let child = coordinator.route(to: \.childCoordinator)
        guard let concrete = child.unwrap(TestChildCoordinator.self) else {
            return XCTFail("the route must give the child coordinator back")
        }
        var first = 0
        awaitCallback("the first close runs its action") { fulfill in
            concrete.dismissCoordinator { first += 1; fulfill() }
        }
        XCTAssertEqual(first, 1, "precondition: the first close ran its action once")
        misuse = []

        var second = 0
        XCTAssertTrue(closureIsLetGo { probe in
            concrete.dismissCoordinator { second += 1; _ = probe }
        })
        awaitSentinel(on: coordinator)
        XCTAssertEqual(second, 0)
        XCTAssertEqual(first, 1, "the first close's action is not run again")
        XCTAssertEqual(misuse.count, 1, "the repeat is reported once")
    }

    func testDismissCoordinator_noParentAndNothingToClose_letsTheClosureGo() {
        let orphan = TestChildCoordinator()
        var ran = 0
        XCTAssertTrue(closureIsLetGo { probe in
            orphan.dismissCoordinator { ran += 1; _ = probe }
        })
        // Inverted: an orphan has no host and no parent, so there is no route to send behind the close and
        // nothing to arrive. The window is the claim: the action does not come.
        awaitNothingMoreObserved("the action of a close with nothing to close does not run", for: 0.2) { ran > 0 }
        XCTAssertEqual(ran, 0)
        XCTAssertEqual(misuse.count, 1, "closing what has no screen and no parent is reported once")
    }

    // MARK: - (c) queued closes run their actions in the order they were asked for

    func testTwoPopLasts_inARow_actionsRunInTheOrderAsked() {
        let coordinator = mounted()
        coordinator.route(to: \.detailView)
        coordinator.route(to: \.secondDetailView)
        var order: [Int] = []
        awaitCallback("both closes have run their actions") { fulfill in
            coordinator.popLast { order.append(1) }
            coordinator.popLast { order.append(2); fulfill() }
        }
        awaitSentinel(on: coordinator)
        XCTAssertEqual(order, [1, 2])
    }

    func testPopLastThenPopToRoot_inARow_actionsRunInTheOrderAsked() {
        let coordinator = mounted()
        coordinator.route(to: \.detailView)
        coordinator.route(to: \.secondDetailView)
        var order: [Int] = []
        awaitCallback("both closes have run their actions") { fulfill in
            coordinator.popLast { order.append(1) }
            coordinator.popToRoot { order.append(2); fulfill() }
        }
        awaitSentinel(on: coordinator)
        XCTAssertEqual(order, [1, 2])
    }

    // MARK: - (d) onDismiss before the action

    /// No existing test pins the order of a closed screen's `onDismiss` and the close's action
    /// (searched `Tests` and `Examples/App/HostedTests`); this one does, on the `popLast` path.
    func testOnDismiss_runsBeforeThePopLastAction() {
        let coordinator = mounted()
        var order: [String] = []
        coordinator.route(to: \.detailView, onDismiss: { order.append("onDismiss") })
        awaitCallback("the popLast action runs") { fulfill in
            coordinator.popLast { order.append("action"); fulfill() }
        }
        XCTAssertEqual(order, ["onDismiss", "action"])
    }
}
