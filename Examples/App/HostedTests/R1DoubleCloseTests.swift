//
//  R1DoubleCloseTests.swift
//  StinsenHostedTests
//
//  R1. The two-tap path: a close asked for twice in a row. On Stinsen 2.1.1 an empty stack's
//  `popLast` / `popToRoot` never ran its action (the second call: 0 times). The contract on this
//  branch says "nothing to close from the start: the action runs once, after the call returns"
//  (`NavigationCoordinatable.dismissCoordinator` doc). This file pins what the second action does
//  when the first close is still the only thing there was to close.
//
//  D decision (R1.4e): a `popLast` / `popToRoot` asked while an earlier close is still under way (the
//  same turn, or the transition still running) has nothing new to close: the earlier close already took
//  the screens, so a2 is not run and its closure is let go. Once the earlier close has ended, the stack
//  is empty from the start and a2 runs once, after the call returns. 2.x ran a2 0 times at all three
//  moments; the settled case (a2 == 1) is where this branch differs from 2.x on purpose.
//
//  Six tests, a real `UINavigationController` in a window of the app's scene, `animated: true`
//  (`popLast` / `popToRoot` always close animated):
//    1-3  popLast(a1); popLast(a2)      at three moments of the second call
//    4-6  popToRoot(a1); popToRoot(a2)  at the same three moments
//  The moments: (same turn) back to back; (in flight) the first pop's `transitionCoordinator` is
//  still there; (settled) the first pop has ended and UIKit is still.
//
//  Starting state. 1-3: root + x. 4-6: root + x + y (popToRoot has something to do for both).
//  Each test then settles to quiet and records a1, a2, the stack's titles, x's `onDismiss` count,
//  the coordinator's `failures` and the misuse reports; one line `R1DOUBLE {json}`.
//
//  Expected values: a1 == 1; a2 == 0 in the same turn and in flight, a2 == 1 settled; stack == ["root"],
//  x closed, x's onDismiss == 1, no failure, no misuse. The in-flight tests also check that the closure
//  of a2 is let go when the call returns.
//
//  Waits end on their event (`awaitHostIdle`); nothing is timed. "a2 never comes" cannot be waited
//  for, so the end is: the stack is as expected, UIKit is still, the host has nothing queued, then a
//  route sent to the host afterwards has arrived (`awaitSentinel`), and the counts are read after it.
//
//  What 2.1.1 does with the second call (read from the code, not run; 2.1.1 is SwiftUI-based)
//  `git show 2.1.1:Sources/NavigationCoordinatable/NavigationCoordinatable.swift`
//    :337-349  popLast(a)  = popTo(stack.value.count - 2, a)
//              popTo(i, a) = { if a != nil { dismissalAction[i] = a }          // stored first
//                              guard i + 1 <= stack.value.count else { return }
//                              if i == -1 { value = []; poppedTo.send(-1) }
//                              else if i >= 0 { value = prefix(i + 1); poppedTo.send(i) } }
//              disappear(id) = { dismissalAction[id]?(); dismissalAction[id] = nil }   // the only caller
//    `stack.value` is `@Published` and written in the call (`NavigationStack.swift`), so it is already
//    shorter when the call returns, same turn; `poppedTo.send` reaches the `PresentationHelper` sink
//    through `receive(on: DispatchQueue.main)`, a turn later, and only that sink dismisses the UIKit
//    screen. `disappear` is called by the presentation's own `onDissmissed`, when UIKit lets the
//    screen go, not by `popTo`.
//    So with one screen on the stack the second `popLast` is `popTo(-2, a2)`: `dismissalAction[-2] = a2`
//    and `-2 + 1 <= 0` passes, neither branch runs: nothing is closed, and nobody ever reads key -2.
//    That is the whole of the "second is 0" at any of the three moments. The first `popLast` is
//    `popTo(-1, a1)`: `dismissalAction[-1] = a1`, `value = []`, and `disappear(-1)` runs a1 once when
//    the screen goes.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

// MARK: - Fixtures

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
private final class R1dScreen: UIViewController {
    let name: String

    init(_ name: String) {
        self.name = name
        super.init(nibName: nil, bundle: nil)
        title = name
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
    }
}

@MainActor
private final class R1dCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = NavigationStack<R1dCoordinator>(initial: \.main)
    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View { Text("r1d") }
}

@MainActor
private final class R1dProbe {}

private enum Moment: String {
    case sameTurn, inFlight, settled
}

@MainActor
final class R1DoubleCloseTests: XCTestCase {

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

    // MARK: - popLast twice

    /// root + x; `popLast(a1); popLast(a2)` back to back.
    ///
    /// 2.1.1: the first call empties `stack.value` before it returns (`@Published`, written in the
    /// call), so the second call sees `count == 0`: `popTo(-2, a2)`, stored at key -2, nothing closed,
    /// a2 never read. a1 runs once when the screen goes. D decision: the first close already took x, so
    /// a1 1, a2 0.
    func testPopLast_twice_sameTurn() {
        run(name: "popLast_sameTurn", moment: .sameTurn, toRoot: false)
    }

    /// root + x; `popLast(a1)`, then `popLast(a2)` while the first pop's `transitionCoordinator` is
    /// still there.
    ///
    /// 2.1.1: same as the same-turn case, `stack.value` was emptied by the first call and does not
    /// come back; the second is `popTo(-2, a2)`, 0 calls. In flight the UIKit pop may not have been
    /// started yet (the `poppedTo` sink is a turn behind), which changes nothing for the books.
    /// D decision: a1 1, a2 0, and a2's closure is let go when the call returns.
    func testPopLast_twice_whileTheFirstPopIsInFlight() {
        run(name: "popLast_inFlight", moment: .inFlight, toRoot: false)
    }

    /// root + x; `popLast(a1)`, wait until the pop has ended and UIKit is still, then `popLast(a2)`.
    ///
    /// 2.1.1: `disappear(-1)` has run a1 and cleared key -1; the second is `popTo(-2, a2)`, empty
    /// stack, a2 stored and never run: 2.x gives a2 0. D decision: the stack is empty from the start
    /// now, nothing is under way, so "nothing to close" holds and a2 runs once: a1 1, a2 1.
    func testPopLast_twice_afterTheFirstPopSettled() {
        run(name: "popLast_settled", moment: .settled, toRoot: false)
    }

    // MARK: - popToRoot twice

    /// root + x + y; `popToRoot(a1); popToRoot(a2)` back to back.
    ///
    /// 2.1.1 differs from the expectation asserted here, by the code: `popToRoot` is `popTo(-1, a)`
    /// and the guard `-1 + 1 <= count` also passes on an empty stack, so the second call writes
    /// `dismissalAction[-1] = a2` over a1 before `disappear(-1)` has read it (a turn later at the
    /// earliest) and runs `value = []` again. By that reading 2.1.1 runs a2 once and a1 never here.
    /// D decision: the first close already took x and y, so a1 1, a2 0.
    func testPopToRoot_twice_sameTurn() {
        run(name: "popToRoot_sameTurn", moment: .sameTurn, toRoot: true)
    }

    /// root + x + y; `popToRoot(a1)`, then `popToRoot(a2)` while the first pop's `transitionCoordinator`
    /// is still there.
    ///
    /// 2.1.1: same key -1 as above; if `disappear(-1)` has not run yet (the pop is still moving), a2
    /// replaces a1 and runs, a1 never does; if it has, a1 ran and a2 is stored for nobody. Which
    /// depends on when the presentation's `onDissmissed` fires, not run here. D decision: a1 1, a2 0, and
    /// a2's closure is let go when the call returns.
    func testPopToRoot_twice_whileTheFirstPopIsInFlight() {
        run(name: "popToRoot_inFlight", moment: .inFlight, toRoot: true)
    }

    /// root + x + y; `popToRoot(a1)`, wait until it has ended, then `popToRoot(a2)`.
    ///
    /// 2.1.1: `disappear(-1)` already ran a1 and cleared key -1, so the second `popTo(-1, a2)` stores
    /// a2 at -1, `value = []` again, and nothing will call `disappear(-1)`: 2.x gives a2 0. D decision:
    /// nothing is under way and nothing is left to close, so a2 runs once: a1 1, a2 1.
    func testPopToRoot_twice_afterTheFirstPopSettled() {
        run(name: "popToRoot_settled", moment: .settled, toRoot: true)
    }

    // MARK: - Close asked for again from other places

    /// root + x; `popLast(a1)` whose own closure asks `popLast(a2)`.
    ///
    /// The earlier close ends before a1 is called, so a2 is asked after the end: the stack is empty from
    /// the start, and a2 runs once, after the call returns (same as the settled case). Order a1, a2.
    func testPopLast_againFromInsideTheFirstAction_runsOnce() {
        let (coordinator, nav, host) = makeHosted()
        var xDismissed = 0
        coordinator.route(.push, to: R1dScreen("x"), onDismiss: { xDismissed += 1 })
        awaitHostIdle(of: [host], "x is on the stack and the host is still",
                      until: { nav.viewControllers.count == 2 && self.quiet(nav, host) })
        guard nav.viewControllers.count == 2, quiet(nav, host) else {
            XCTFail("[setup] x is not on the stack and still: \(titles(nav))")
            return
        }

        var order: [String] = []
        var a2ReturnedFirst = false
        coordinator.popLast {
            order.append("a1")
            coordinator.popLast { order.append("a2") }
            a2ReturnedFirst = order == ["a1"]
        }
        awaitHostIdle(of: [host], "a1 ran and the close is over",
                      until: { order.count >= 1 && nav.viewControllers.count == 1 && self.quiet(nav, host) })

        let stack = titles(nav)
        XCTAssertEqual(stack, ["root"], "only the root is left")
        // A route sent after the close and awaited: whatever the close was still going to call has been called.
        awaitSentinel(coordinator, "a route sent after the close")

        let json: [String: Any] = [
            "name": "popLast_fromInsideA1", "order": order, "stack": stack, "onDismiss": xDismissed,
            "a2ReturnedFirst": a2ReturnedFirst,
            "failures": coordinator.failures.map { "\($0.route): \($0.reason)" }, "misuse": misuse,
        ]
        let data = try! JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        print("R1DOUBLE \(String(data: data, encoding: .utf8)!)")

        XCTAssertEqual(order, ["a1", "a2"], "a1 once, then a2 once")
        XCTAssertTrue(a2ReturnedFirst, "a2 does not run before the call that asked for it has returned")
        XCTAssertEqual(xDismissed, 1, "x's onDismiss runs once")
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)")
        XCTAssertTrue(misuse.isEmpty, "nothing was misused: \(misuse)")
    }

    /// The host is still bringing x up (`route(.push)` just returned, x has not arrived):
    /// `popLast(a1); popLast(a2)`.
    ///
    /// Both calls mean "close x", and x is one screen, so D reads it as the other two-in-a-row cases do:
    /// a1 1, a2 0, x's onDismiss 1, only the root is left. The first call waits for the arrival
    /// (`closeWhenIdle`) and has already taken x's record out of the books.
    func testPopLast_twice_whileTheHostIsStillBringingAScreenUp() {
        let (coordinator, nav, host) = makeHosted()
        var xDismissed = 0
        coordinator.route(.push, to: R1dScreen("x"), onDismiss: { xDismissed += 1 })
        guard host.hasActiveTransition, nav.viewControllers.count < 3 else {
            XCTFail("[setup] the host is not bringing x up: transition \(host.hasActiveTransition)")
            return
        }

        var a1 = 0
        var a2 = 0
        coordinator.popLast { a1 += 1 }
        coordinator.popLast { a2 += 1 }
        awaitHostIdle(of: [host], "a1 ran and the close is over",
                      until: { a1 > 0 && nav.viewControllers.count == 1 && self.quiet(nav, host) })

        let stack = titles(nav)
        XCTAssertEqual(stack, ["root"], "only the root is left")
        // A route sent after the close and awaited: whatever the close was still going to call has been called.
        awaitSentinel(coordinator, "a route sent after the close")

        let json: [String: Any] = [
            "name": "popLast_whileArriving", "a1": a1, "a2": a2, "stack": stack, "onDismiss": xDismissed,
            "failures": coordinator.failures.map { "\($0.route): \($0.reason)" }, "misuse": misuse,
        ]
        let data = try! JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        print("R1DOUBLE \(String(data: data, encoding: .utf8)!)")

        XCTAssertEqual(a1, 1, "a1 runs once")
        XCTAssertEqual(a2, 0, "a2: the first call is already closing the one screen there is")
        XCTAssertEqual(xDismissed, 1, "x's onDismiss runs once")
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)")
        XCTAssertTrue(misuse.isEmpty, "nothing was misused: \(misuse)")
    }

    /// root + x; `popLast(a1)` is under way, then `route(.push, y)`, then `popLast(a2)`.
    ///
    /// y is a screen the first close did not take, so a2 has something of its own to close: it closes y,
    /// once, y's onDismiss runs once, and only the root is left.
    func testPopLast_afterANewRouteArrivedDuringAClose_closesTheNewScreenOnce() {
        let (coordinator, nav, host) = makeHosted()
        var xDismissed = 0
        var yDismissed = 0
        coordinator.route(.push, to: R1dScreen("x"), onDismiss: { xDismissed += 1 })
        awaitHostIdle(of: [host], "x is on the stack and the host is still",
                      until: { nav.viewControllers.count == 2 && self.quiet(nav, host) })
        guard nav.viewControllers.count == 2, quiet(nav, host) else {
            XCTFail("[setup] x is not on the stack and still: \(titles(nav))")
            return
        }

        var a1 = 0
        var a2 = 0
        coordinator.popLast { a1 += 1 }
        coordinator.route(.push, to: R1dScreen("y"), onDismiss: { yDismissed += 1 })
        coordinator.popLast { a2 += 1 }
        awaitHostIdle(of: [host], "a1 and a2 ran and the closes are over",
                      until: { a1 > 0 && a2 > 0 && nav.viewControllers.count == 1 && self.quiet(nav, host) })

        let stack = titles(nav)
        XCTAssertEqual(stack, ["root"], "only the root is left")
        // A route sent after the closes and awaited: whatever they were still going to call has been called.
        awaitSentinel(coordinator, "a route sent after the closes")

        let json: [String: Any] = [
            "name": "popLast_newRouteDuringClose", "a1": a1, "a2": a2, "stack": stack,
            "onDismiss": xDismissed, "onDismissY": yDismissed,
            "failures": coordinator.failures.map { "\($0.route): \($0.reason)" }, "misuse": misuse,
        ]
        let data = try! JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        print("R1DOUBLE \(String(data: data, encoding: .utf8)!)")

        XCTAssertEqual(a1, 1, "a1 runs once")
        XCTAssertEqual(a2, 1, "a2 closes y, once")
        XCTAssertEqual(xDismissed, 1, "x's onDismiss runs once")
        XCTAssertEqual(yDismissed, 1, "y's onDismiss runs once")
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)")
        XCTAssertTrue(misuse.isEmpty, "nothing was misused: \(misuse)")
    }

    private func makeHosted() -> (R1dCoordinator, UINavigationController, NavigationHost) {
        let coordinator = R1dCoordinator()
        let nav = coordinator.navigationController()
        let window = AppHostWindow.make()
        window.rootViewController = nav
        window.makeKeyAndVisible()
        nav.loadViewIfNeeded()
        window.layoutIfNeeded()
        self.window = window
        let host = coordinator.host
        DeferredMisuseReportLifetime.register(host)
        hosts.append(host)
        awaitHostIdle(of: [host], "the root screen is in the window",
                      until: { nav.viewControllers.first?.viewIfLoaded?.window != nil })
        return (coordinator, nav, host)
    }

    // MARK: - Scenario

    private func run(name: String, moment: Moment, toRoot: Bool) {
        let coordinator = R1dCoordinator()
        let nav = coordinator.navigationController()
        let window = AppHostWindow.make()
        window.rootViewController = nav
        window.makeKeyAndVisible()
        nav.loadViewIfNeeded()
        window.layoutIfNeeded()
        self.window = window
        let host = coordinator.host
        DeferredMisuseReportLifetime.register(host)
        hosts.append(host)
        awaitHostIdle(of: [host], "the root screen is in the window",
                      until: { nav.viewControllers.first?.viewIfLoaded?.window != nil })

        var xDismissed = 0
        var yDismissed = 0
        let x = R1dScreen("x")
        let y = R1dScreen("y")
        coordinator.route(.push, to: x, onDismiss: { xDismissed += 1 })
        awaitHostIdle(of: [host], "x is on the stack and the host is still",
                      until: { nav.viewControllers.count == 2 && self.quiet(nav, host) })
        if toRoot {
            coordinator.route(.push, to: y, onDismiss: { yDismissed += 1 })
            awaitHostIdle(of: [host], "y is on the stack and the host is still",
                          until: { nav.viewControllers.count == 3 && self.quiet(nav, host) })
        }
        let startCount = toRoot ? 3 : 2
        guard nav.viewControllers.count == startCount, quiet(nav, host) else {
            XCTFail("[setup] the screens are not on the stack and still: \(titles(nav))")
            return
        }

        var a1 = 0
        var a2 = 0
        func close(_ action: @escaping () -> Void) {
            if toRoot { coordinator.popToRoot(action) } else { coordinator.popLast(action) }
        }

        close { a1 += 1 }
        var transitionAtSecondCall = nav.transitionCoordinator != nil
        switch moment {
        case .sameTurn:
            break
        case .inFlight:
            guard nav.transitionCoordinator != nil else {
                XCTFail("[setup] the first close started no UIKit transition, so there is no 'in flight'")
                return
            }
            // One run loop turn, so the pop's own sink (a turn behind the call) has had its turn; the pop itself is
            // 0.35 s long, and what is asked below is whether it is still going.
            awaitCallback("one run loop turn after the first close") { fulfill in DispatchQueue.main.async { fulfill() } }
            transitionAtSecondCall = nav.transitionCoordinator != nil
            guard transitionAtSecondCall else {
                XCTFail("[setup] the first pop had already ended after a few turns, so the second call is not in flight")
                return
            }
        case .settled:
            awaitHostIdle(of: [host], "the first close is over and the host is still",
                          until: { a1 > 0 && nav.viewControllers.count == 1 && self.quiet(nav, host) })
            transitionAtSecondCall = nav.transitionCoordinator != nil
            guard a1 > 0, quiet(nav, host) else {
                XCTFail("[setup] the first close has not ended: a1 \(a1), stack \(titles(nav))")
                return
            }
        }
        let a1BeforeSecond = a1
        // Whether the closure of a2 is gone once the call has returned; only asked in flight.
        weak var probe: R1dProbe?
        autoreleasepool {
            let held = R1dProbe()
            probe = held
            close { a2 += 1; _ = held }
        }
        if moment == .inFlight {
            XCTAssertNil(probe, "a2 is not run, so its closure is let go when the call returns")
        }

        awaitHostIdle(of: [host], "both closes are over and the host is still",
                      until: { a1 > 0 && nav.viewControllers.count == 1 && self.quiet(nav, host) })

        // The stack is read and asserted before the sentinel, which adds a screen of its own.
        let stack = titles(nav)
        XCTAssertEqual(stack, ["root"], "only the root is left")
        XCTAssertFalse(nav.viewControllers.contains { $0 === x }, "x is closed")
        // A route sent after the closes and awaited: whatever they were still going to call has been called.
        awaitSentinel(coordinator, "a route sent after the closes")

        let json: [String: Any] = [
            "name": name,
            "moment": moment.rawValue,
            "a1": a1,
            "a2": a2,
            "a1BeforeSecondCall": a1BeforeSecond,
            "transitionAtSecondCall": transitionAtSecondCall,
            "stack": stack,
            "onDismiss": xDismissed,
            "onDismissY": toRoot ? yDismissed as Any : NSNull(),
            "failures": coordinator.failures.map { "\($0.route): \($0.reason)" },
            "misuse": misuse,
        ]
        let data = try! JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        print("R1DOUBLE \(String(data: data, encoding: .utf8)!)")

        XCTAssertEqual(a1, 1, "a1 runs once")
        if moment == .settled {
            XCTAssertEqual(a2, 1, "a2: nothing to close from the start, once (2.x: 0)")
        } else {
            XCTAssertEqual(a2, 0, "a2: the earlier close took everything, so there is nothing new to close")
        }
        XCTAssertEqual(xDismissed, 1, "x's onDismiss runs once")
        if toRoot { XCTAssertEqual(yDismissed, 1, "y's onDismiss runs once") }
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)")
        XCTAssertTrue(misuse.isEmpty, "nothing was misused: \(misuse)")
    }

    // MARK: - Helpers

    private func titles(_ nav: UINavigationController) -> [String] {
        nav.viewControllers.map { ($0 as? R1dScreen)?.name ?? "root" }
    }

    /// Nothing in flight: no UIKit transition, nothing queued.
    private func quiet(_ nav: UINavigationController, _ host: NavigationHost) -> Bool {
        nav.transitionCoordinator == nil
            && nav.presentedViewController?.transitionCoordinator == nil
            && host.debugPendingRecordCount == 0
    }

    /// A route sent to the host after everything under test, and awaited. Whatever the earlier closes were
    /// still going to call has been called by the time it has arrived, so a count read after it is final.
    private func awaitSentinel(_ coordinator: R1dCoordinator, _ what: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let sentinel = R1dScreen("sentinel")
        coordinator.route(.push, to: sentinel)
        guard let id = coordinator.host.records.first(where: { $0.carries(sentinel) })?.id else {
            XCTFail("the sentinel was not put on the host's books: \(what)", file: file, line: line)
            return
        }
        awaitArrival(of: id, on: coordinator.host, what, file: file, line: line)
    }
}
