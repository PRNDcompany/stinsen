//
//  R1CompletionContractTests.swift
//  StinsenHostedTests
//
//  R1.4b. The contract: the completion of a close the library accepted runs once, when the
//  transition has finished. These tests ask that of three ways a completion used to go out before
//  the transition it stands for was over (`.local/r1/ic-r1.4a-report.md`, mismatches #8, #9, #11).
//
//  What is looked at is the same each time, taken inside the completion: whether the screen that
//  was closed is out of the navigation controller (a), whether UIKit still has a transition
//  coordinator on it (b), and how many times the completion ran (c). No fixed-time wait; the
//  waits end on the completion itself (`awaitCallback`), on UIKit's own state (`awaitObserved`) or on the host
//  (`awaitHostIdle`, `awaitArrival`). "Not run a second time" is read after a route sent to the host has
//  arrived where the host has a coordinator to route through, and over a window (`awaitNothingMoreObserved`)
//  where it has none.
//
//  The screens are in a window of the app's scene (`AppHostWindow`), because only there does UIKit
//  animate, and the whole point is a transition that is still running.
//
//  1. `testBoundHostPop_*`  (`DismissProxy.dismissFromBoundHost`, both `popToViewController` spots)
//  2. `testUnwind_unobservedScreenInWindow_*`  (`NavigationHost.unwind`, the "not in a window, or
//     nobody here is told about its departure" branch, taken here with the screen in the window)
//  3. `testUnwind_nothingOnTheBooks_*`  (`NavigationHost.unwind`, empty books and no token of the
//     host's own while UIKit is running another transition). The completion does not wait for it
//     and does not run inside the call.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

/// A route that has not been presented yet (`.pending`, waiting behind a transition) has no `viewController` on its
/// record; the screen it will present is the one it was given.
private extension RouteRecord {
    func carries(_ screen: UIViewController) -> Bool {
        if viewController === screen { return true }
        if case .viewController(let given) = content { return given === screen }
        return false
    }
}

@MainActor
private final class R1cCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = NavigationStack<R1cCoordinator>(initial: \.main)
    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View { Text("r1c") }
}

/// Writes down when it appeared and what the navigation controller looked like when it was about to.
private final class R1cProbe: UIViewController {
    private(set) var didAppear = false
    var onWillAppear: (() -> Void)?

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        onWillAppear?()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        didAppear = true
    }
}

@MainActor
private extension XCTestCase {
    /// The arrival of the route that put `screen` on the host's books; the wait is the host's own.
    @discardableResult
    func awaitScreenArrival(_ screen: UIViewController, on host: NavigationHost, _ what: String,
                            file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard let id = host.records.first(where: { $0.carries(screen) })?.id else {
            XCTFail("the screen is not on the host's books: \(what)", file: file, line: line)
            return false
        }
        return awaitArrival(of: id, on: host, what, file: file, line: line)
    }

    /// A route sent to the host after everything under test, and awaited. Whatever was still going to be
    /// called before it has been called by the time it has arrived, so a count read after it is final.
    func awaitSentinel(_ coordinator: R1cCoordinator, _ what: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        let sentinel = UIViewController()
        coordinator.route(.push, to: sentinel)
        awaitScreenArrival(sentinel, on: coordinator.host, what, file: file, line: line)
    }
}

/// What the completion saw the moment it ran.
private struct Seen {
    /// (a) the screen that was closed is no longer in the navigation controller.
    let screenGone: Bool
    /// (b) UIKit has no transition coordinator on the navigation controller.
    let uikitIdle: Bool
}

@MainActor
final class R1CompletionContractTests: XCTestCase {

    private var window: UIWindow?
    private var hosts: [NavigationHost] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?
    private var misuse: [String] = []

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        misuse = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        // `assertionFailure` ends the process; DEBUG's half of a report goes to a recorder.
        PresentationMisuse.assertHandler = { [unowned self] message in self.misuse.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.misuse.append(message) }
    }

    override func tearDown() {
        hosts.forEach { $0.teardown() }
        hosts = []
        window?.rootViewController = nil
        window?.isHidden = true
        window = nil
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// A host nobody owns but this test, so the `DeferredMisuseReportLifetime` bookkeeping and the
    /// teardown are the same as the other hosted tests'.
    private func makeHost() -> NavigationHost {
        let host = R1cCoordinator().host
        DeferredMisuseReportLifetime.register(host)
        hosts.append(host)
        return host
    }

    private func show(_ root: UIViewController) {
        let window = AppHostWindow.make()
        window.rootViewController = root
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        self.window = window
    }

    /// Pushes without animation and waits until the screen is in the window and UIKit is still.
    private func pushStill(_ screen: UIViewController, onto nav: UINavigationController) {
        nav.pushViewController(screen, animated: false)
        // UIKit's own push, made before any host is bound, so nothing here reports its end.
        awaitObserved("the pushed screen is on the window and UIKit is still") { screen.viewIfLoaded?.window != nil && nav.transitionCoordinator == nil }
        XCTAssertNotNil(screen.viewIfLoaded?.window, "precondition: the screen is on the window")
        XCTAssertNil(nav.transitionCoordinator, "precondition: UIKit is still")
    }

    // MARK: - 1. DismissProxy.dismissFromBoundHost pops

    /// RED today. `NavigationCoordinatableView.swift`, `dismissFromBoundHost`, `index > 0` branch:
    /// `navigationController.popToViewController(_, animated: true)` is followed on the next line by
    /// `action?()`. In a window UIKit has installed the pop's transition coordinator by the time
    /// `popToViewController` returns (it is read the same turn), so (b) fails; (a) holds, because
    /// `viewControllers` is already updated when the call returns. Nothing in that code waits.
    func testBoundHostPop_completionWaitsForThePopToEnd() {
        let root = UIViewController()
        let nav = UINavigationController(rootViewController: root)
        show(nav)
        let screen = UIViewController()
        pushStill(screen, onto: nav)
        let host = makeHost()
        host.bind(base: screen)

        var seen: [Seen] = []
        var accepted = false
        awaitCallback("the pop's completion ran") { fulfill in
            accepted = DismissProxy.dismissFromBoundHost(host, context: PresentationContext(animated: true)) {
                seen.append(Seen(
                    screenGone: !nav.viewControllers.contains(screen),
                    uikitIdle: nav.transitionCoordinator == nil
                ))
                fulfill()
            }
        }
        XCTAssertTrue(accepted, "precondition: the close was taken")
        // The host's base is the screen just closed, so no route can be sent through it as a sentinel: a second
        // run of the completion is watched for over a window.
        awaitNothingMoreObserved("the completion ran a second time", happened: { seen.count > 1 })

        XCTAssertEqual(seen.count, 1, "(c) exactly once")
        XCTAssertEqual(seen.first?.screenGone, true, "(a) the screen is out of the stack when the completion runs")
        XCTAssertEqual(seen.first?.uikitIdle, true, "(b) UIKit has finished the pop when the completion runs")
        XCTAssertEqual(nav.viewControllers.count, 1)
    }

    /// A pop that is not animated starts no transition, so there is nothing to wait for; the action still
    /// runs after the call has returned, a turn later and once.
    func testBoundHostPop_notAnimated_actionRunsAfterTheCallReturns() {
        let root = UIViewController()
        let nav = UINavigationController(rootViewController: root)
        show(nav)
        let screen = UIViewController()
        pushStill(screen, onto: nav)
        let host = makeHost()
        host.bind(base: screen)

        var ran = 0
        var accepted = false
        awaitCallback("the action ran") { fulfill in
            accepted = DismissProxy.dismissFromBoundHost(host, context: PresentationContext(animated: false)) {
                ran += 1
                fulfill()
            }
            XCTAssertEqual(ran, 0, "not inside the call")
        }
        XCTAssertTrue(accepted, "precondition: the close was taken")
        // The host's base is the screen just closed, so no route can be sent through it as a sentinel.
        awaitNothingMoreObserved("the action ran a second time", happened: { ran > 1 })
        XCTAssertEqual(ran, 1, "a turn after the call, exactly once")
    }

    /// RED today, for the same reason, in the other `popToViewController`: the `outerNav.popToViewController`
    /// followed by `action?()` in the `enclosingNavigationPopTarget` branch. The screen is the root of
    /// an inner navigation controller held by a screen pushed on an outer one, so the pop that closes it
    /// is the outer controller's.
    func testBoundHostPop_enclosingNavigation_completionWaitsForThePopToEnd() {
        let outerRoot = UIViewController()
        let outerNav = UINavigationController(rootViewController: outerRoot)
        show(outerNav)

        let innerRoot = UIViewController()
        let innerNav = UINavigationController(rootViewController: innerRoot)
        let holder = UIViewController()
        holder.loadViewIfNeeded()
        holder.addChild(innerNav)
        innerNav.view.frame = holder.view.bounds
        innerNav.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.view.addSubview(innerNav.view)
        innerNav.didMove(toParent: holder)
        pushStill(holder, onto: outerNav)

        let host = makeHost()
        host.bind(base: innerRoot)

        var seen: [Seen] = []
        var accepted = false
        awaitCallback("the outer pop's completion ran") { fulfill in
            accepted = DismissProxy.dismissFromBoundHost(host, context: PresentationContext(animated: true)) {
                seen.append(Seen(
                    screenGone: !outerNav.viewControllers.contains(holder),
                    uikitIdle: outerNav.transitionCoordinator == nil
                ))
                fulfill()
            }
        }
        XCTAssertTrue(accepted, "precondition: the close was taken")
        // The host's base is inside the screen just closed, so no route can be sent through it as a sentinel.
        awaitNothingMoreObserved("the completion ran a second time", happened: { seen.count > 1 })

        XCTAssertEqual(seen.count, 1, "(c) exactly once")
        XCTAssertEqual(seen.first?.screenGone, true, "(a) the pushed screen is out of the outer stack")
        XCTAssertEqual(seen.first?.uikitIdle, true, "(b) UIKit has finished the outer pop")
        XCTAssertEqual(outerNav.viewControllers.count, 1)
    }

    // MARK: - 2. unwind, a screen in the window that this host is not told about

    /// RED today. `NavigationHost.unwind`, the `guard departing?.viewIfLoaded?.window != nil, isObserved`
    /// else-branch: the screen is in the window but was not opened here, so no probe is attached
    /// (`isObserved` is false) and the branch is taken. `uikitBusy` is read before the teardown, when UIKit
    /// is still, so it is false; `performTeardown` then starts an animated pop and
    /// `completion?()` runs on the next line. The pop's coordinator exists by then, so (b) fails; (a)
    /// holds because the stack is updated synchronously.
    func testUnwind_unobservedScreenInWindow_completionWaitsForThePopToEnd() {
        let base = UIViewController()
        let nav = UINavigationController(rootViewController: base)
        show(nav)
        let foreign = UIViewController()
        pushStill(foreign, onto: nav)
        let host = makeHost()
        host.bind(base: base)
        host.reconcile()
        XCTAssertEqual(host.records.count, 1, "precondition: the screen is on the host's books")
        XCTAssertNil(
            ScreenLifecycleAttachment.attached(to: foreign, receiver: host),
            "precondition: nobody here is told when it leaves"
        )
        XCTAssertFalse(host.hasActiveTransition, "precondition: this host has no transition")

        var seen: [Seen] = []
        awaitCallback("the unwind's completion ran") { fulfill in
            host.unwind(keepingFirst: 0, animated: true) {
                seen.append(Seen(
                    screenGone: !nav.viewControllers.contains(foreign),
                    uikitIdle: nav.transitionCoordinator == nil
                ))
                fulfill()
            }
        }
        // `makeHost()` keeps no coordinator, so no route can be sent through this host as a sentinel.
        awaitNothingMoreObserved("the completion ran a second time", happened: { seen.count > 1 })

        XCTAssertEqual(seen.count, 1, "(c) exactly once")
        XCTAssertEqual(seen.first?.screenGone, true, "(a) the screen is out of the stack when the completion runs")
        XCTAssertEqual(seen.first?.uikitIdle, true, "(b) UIKit has finished the pop when the completion runs")
        XCTAssertEqual(nav.viewControllers.count, 1)
    }

    // MARK: - 3. unwind, nothing on the books, UIKit busy with something else (suspect #11)

    /// `NavigationHost.unwind`, the `count < current.count` guard's else-branch: the books have nothing to close
    /// and this host has no token, while UIKit is running a transition under these screens that nobody here
    /// started (a foreign animated push). DRI decision: the completion does not wait for that transition, and
    /// it does not run inside the call either; it runs a turn after the call returned, exactly once. Whether
    /// the foreign push has ended is not asserted, because nothing waits for it.
    func testUnwind_nothingOnTheBooks_whileUIKitRunsAnotherTransition_completionRunsAfterTheCallReturns_withoutWaitingForIt() {
        let base = UIViewController()
        let nav = UINavigationController(rootViewController: base)
        show(nav)
        let host = makeHost()
        host.bind(base: base)

        let foreign = UIViewController()
        nav.pushViewController(foreign, animated: true)
        XCTAssertNotNil(nav.transitionCoordinator, "precondition: UIKit is running the push")
        XCTAssertFalse(host.hasActiveTransition, "precondition: the host was not told, it has no token")
        let onTheBooks = host.records.count
        XCTAssertEqual(onTheBooks, 1, "precondition: the pushed screen is the only one on the books")

        var completions = 0
        awaitCallback("the unwind's completion ran") { fulfill in
            // Everything on the books is kept, so there is nothing to close.
            host.unwind(keepingFirst: onTheBooks, animated: true) {
                completions += 1
                fulfill()
            }
            XCTAssertEqual(completions, 0, "not inside the call")
        }
        XCTAssertEqual(completions, 1, "a turn after the call")
        // `makeHost()` keeps no coordinator, so no route can be sent through this host as a sentinel.
        awaitNothingMoreObserved("the completion ran a second time", happened: { completions > 1 })
        XCTAssertEqual(completions, 1, "(c) exactly once")
    }

    /// DRI decision: a close with nothing on the books does not wait for a UIKit transition that is not the
    /// host's own (a foreign animated push); its completion runs at once. What is promised instead is that a
    /// route made from inside that completion is safe, because the queue waits for that transition as a
    /// signal before it puts the screen up.
    ///
    /// `host.unwind(keepingFirst: records.count)` and not the coordinator's `popLast`/`popTo`: those close
    /// from the coordinator's own stack, and a screen that was not opened here is a stand-in on the books
    /// that `popLast` would close, so no public call has "nothing to close" with a foreign push running.
    func testNothingToClose_whileAForeignPushRuns_routeFromTheActionGoesUpAfterThePushOnce() {
        let coordinator = R1cCoordinator()
        let nav = coordinator.navigationController()
        show(nav)
        nav.loadViewIfNeeded()
        let base = nav.viewControllers[0]
        let host = coordinator.host
        awaitHostIdle(of: [host], "the base is on the window and UIKit is still",
                      until: { base.viewIfLoaded?.window != nil && nav.transitionCoordinator == nil })
        DeferredMisuseReportLifetime.register(host)

        let foreign = R1cProbe()
        nav.pushViewController(foreign, animated: true)
        XCTAssertNotNil(nav.transitionCoordinator, "precondition: UIKit is running the push")
        XCTAssertFalse(host.hasActiveTransition, "precondition: the host was not told, it has no token")
        host.reconcile()
        let onTheBooks = host.records.count
        XCTAssertEqual(onTheBooks, 1, "precondition: the pushed screen is the only one on the books")

        let screen = R1cProbe()
        var foreignDoneAtAppear: [Bool] = []
        screen.onWillAppear = { [unowned foreign] in
            foreignDoneAtAppear.append(foreign.didAppear)
        }
        var completions = 0
        var busyAtCompletion: [Bool] = []
        awaitCallback("the unwind's completion ran and routed the screen") { fulfill in
            host.unwind(keepingFirst: onTheBooks, animated: true) {
                completions += 1
                busyAtCompletion.append(nav.transitionCoordinator != nil)
                coordinator.route(.push, to: screen, id: "from-the-action")
                fulfill()
            }
        }
        awaitScreenArrival(screen, on: host, "the screen routed from the action")
        awaitHostIdle(of: [host], "the screen is on the window and UIKit is still",
                      until: { screen.viewIfLoaded?.window != nil && nav.transitionCoordinator == nil })

        XCTAssertEqual(nav.viewControllers.filter { $0 === screen }.count, 1, "the new screen is up exactly once")
        XCTAssertEqual(
            nav.viewControllers.map { ObjectIdentifier($0) },
            [base, foreign, screen].map { ObjectIdentifier($0) },
            "on top of the foreign screen"
        )
        // A route sent after the screen and awaited: the completion's count is read after it.
        awaitSentinel(coordinator, "a route sent after the screen")

        XCTAssertEqual(completions, 1, "the completion ran once")
        XCTAssertEqual(busyAtCompletion, [true], "it did not wait: the foreign push was still running")
        XCTAssertEqual(foreignDoneAtAppear, [true], "it went up after the foreign push had ended")
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)")
        XCTAssertTrue(misuse.isEmpty, "nothing was misused: \(misuse)")
    }
}
