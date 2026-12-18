//
//  HostFixture.swift
//  StinsenRouteLineRuntimeTests
//
//  A real window, a real navigation controller, and a coordinator bound to it.
//
//  Most tests need no hierarchy at all: a coordinator with nothing bound records its
//  screens and answers every query, which is the deep-link case and worth keeping
//  cheap. But the questions this refactor turns on — "did UIKit still have it?", "what
//  happens when something else closes a screen?" — cannot be asked of a coordinator
//  that has never met UIKit. Those need this.
//

import UIKit
import XCTest
@testable import Stinsen

@MainActor
final class HostFixture {

    let window: UIWindow
    let navigation: UINavigationController

    /// The screen the coordinator hangs its own off — the same role the SwiftUI anchor
    /// plays in a real app.
    let base = UIViewController()

    init<T: NavigationCoordinatable>(coordinator: T) {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        navigation = UINavigationController(rootViewController: base)
        window.rootViewController = navigation
        // Visible, not merely allocated: `presentationContext()` refuses to present from
        // a view controller that is not in a window, which is exactly the guard that
        // stops a coordinator putting a screen onto something already gone.
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        base.loadViewIfNeeded()
        // Without a layout pass `base.view` has not been added to the window yet, and a
        // host with no presentation context records screens instead of presenting them —
        // which would make every test here quietly measure the deep-link path instead.
        window.layoutIfNeeded()

        coordinator.host.bind(base: base)
        DeferredMisuseReportLifetime.register(coordinator.host)
        // Asks about the fixture, not about the queue. `presentationContext()` used to
        // stand in for this and conflated two things: a coordinator that already had a
        // screen recorded puts it up during `bind`, and from inside that transition the
        // context is legitimately nil — so a fixture built for a deep-link test tripped a
        // precondition about being off screen while being perfectly on screen.
        precondition(base.viewIfLoaded?.window != nil,
                     "fixture is not on screen; the coordinator would have nowhere to present")
    }

    deinit {
        window.isHidden = true
    }
}

// MARK: - Waiting for the event, not for the clock
//
// These wait on the thing itself, in this order of preference, and every one of them returns the
// moment its event has happened. A `timeout` is a ceiling that fails the test with what was being
// waited for; it is never a delay a passing test pays. None of them runs the run loop by hand or sleeps:
// they hand an `XCTestExpectation` to `XCTWaiter`, which does the waiting. An `async` test cannot do that and
// still let the host finish, so `awaitHostIdleAsync` and `awaitObservedAsync` suspend on the same events instead.
//
//   1. The outcome announced itself          -> `awaitCallback`
//   2. A later route's arrival (a sentinel)  -> `awaitArrival(of:on:)`
//   3. The host has nothing left in flight   -> `awaitHostIdle(of:until:)`
//   4. Nothing above exists                  -> `awaitObserved(until:)`
//   "Nothing more happens", sentinel first   -> `awaitNothingMore`, `awaitNothingMoreObserved`

/// What a re-arming wait needs to know once its caller has stopped waiting.
@MainActor
private final class AwaitState {
    var finished = false
    var arrived = false
}

/// The waits themselves. They need no fixture, so a test that builds its own window and navigation controller
/// calls them straight from the test case (`extension XCTestCase` below); `HostFixture` forwards to the same ones.
@MainActor
enum Await {

    /// Layer 1, the outcome event. Use when what the test waits for reports itself through a callback it
    /// can hook (`onDismiss`, a route's completion, a delegate call): `start` receives `fulfill` to call
    /// from that callback, and runs once the wait is set up, so it is also the place to make the call
    /// that causes the event. Returns whether the event came before `timeout`.
    @discardableResult
    static func awaitCallback(
        _ what: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        start: (_ fulfill: @escaping () -> Void) -> Void
    ) -> Bool {
        let expectation = XCTestExpectation(description: what)
        // A callback that comes twice (the very thing some tests are about) fulfils once.
        let once = AwaitState()
        start {
            guard !once.finished else { return }
            once.finished = true
            expectation.fulfill()
        }
        return finishAwaiting(expectation, what, timeout, true, file, line)
    }

    /// Layer 2, a sentinel route. Use when the state the test needs holds once a particular route has
    /// arrived (`id` is that route's record id): the host's own arrival wait ends on the arrival signal,
    /// so the test sees everything that came before it. Prefer a sentinel route over a condition on
    /// UIKit state whenever the test can route one. Returns false when the route failed or never arrived.
    @discardableResult
    static func awaitArrival(
        of id: UUID,
        on host: NavigationHost,
        _ what: String,
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let expectation = XCTestExpectation(description: what)
        let state = AwaitState()
        Task { @MainActor in
            let arrived = await host.waitForArrival(of: id)
            state.arrived = arrived
            expectation.fulfill()
        }
        let finished = finishAwaiting(expectation, what, timeout, failsOnTimeout, file, line)
        if finished, !state.arrived {
            XCTFail("the route never arrived (it failed or was dropped): \(what)", file: file, line: line)
        }
        return finished && state.arrived
    }

    /// Layer 3, the host is idle. Use when a transition the host is part of has to be over: runs once none
    /// of `hosts` has a transition in flight and UIKit has finished the ones under them
    /// (`NavigationHost.afterTransitions`). When it wakes it asks `condition` (for example "no record is
    /// pending"); if that is still false it hangs itself on the next idle, so it asks once per run loop
    /// turn while the hosts stay idle and the condition stays false, and stops at `timeout`.
    @discardableResult
    static func awaitHostIdle(
        of hosts: [NavigationHost],
        _ what: String,
        until condition: @escaping () -> Bool = { true },
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let expectation = XCTestExpectation(description: what)
        let state = AwaitState()
        func arm() {
            NavigationHost.afterTransitions(of: hosts) {
                guard !state.finished else { return }
                if condition() {
                    expectation.fulfill()
                } else {
                    arm()
                }
            }
        }
        arm()
        let finished = finishAwaiting(expectation, what, timeout, failsOnTimeout, file, line)
        state.finished = true
        return finished
    }

    /// Layer 4, the observer. Use only when no callback, route or host signal exists for what the test
    /// waits for (a view reaching a window, a presented controller, an object being freed). Asks
    /// `condition` once now and then at the end of every run loop turn (a `CFRunLoopObserver` on
    /// `.beforeWaiting`), so it returns on the turn the condition becomes true and not on a timer.
    @discardableResult
    static func awaitObserved(
        _ what: String,
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: @escaping () -> Bool
    ) -> Bool {
        if condition() { return true }
        let expectation = XCTestExpectation(description: what)
        let observer = observeTurnEnds {
            if condition() { expectation.fulfill() }
        }
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        return finishAwaiting(expectation, what, timeout, failsOnTimeout, file, line)
    }

    /// Layer 3 for an `async` test: the same wait as `awaitHostIdle`, suspending instead of blocking. An `async`
    /// test body cannot hand the run loop to an `XCTWaiter` and have the host finish its transition meanwhile,
    /// so it suspends and the host's idle wake resumes it. `timeout` is a ceiling.
    @discardableResult
    static func awaitHostIdleAsync(
        of hosts: [NavigationHost],
        _ what: String,
        until condition: @escaping () -> Bool = { true },
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> Bool {
        let state = AwaitState()
        let finished = await suspendAwaiting(timeout: timeout) { resume in
            @MainActor func arm() {
                NavigationHost.afterTransitions(of: hosts) {
                    guard !state.finished else { return }
                    if condition() {
                        resume()
                    } else {
                        arm()
                    }
                }
            }
            arm()
        }
        state.finished = true
        if !finished, failsOnTimeout {
            XCTFail("gave up after the \(timeout) s ceiling waiting for: \(what)", file: file, line: line)
        }
        return finished
    }

    /// Layer 4 for an `async` test: `awaitObserved`, suspending instead of blocking.
    @discardableResult
    static func awaitObservedAsync(
        _ what: String,
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: @escaping () -> Bool
    ) async -> Bool {
        if condition() { return true }
        var observer: CFRunLoopObserver?
        let finished = await suspendAwaiting(timeout: timeout) { resume in
            observer = observeTurnEnds {
                if condition() { resume() }
            }
        }
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        if !finished, failsOnTimeout {
            XCTFail("gave up after the \(timeout) s ceiling waiting for: \(what)", file: file, line: line)
        }
        return finished
    }

    /// Suspends until `arm`'s `resume` is called (true) or `timeout` passes (false), whichever comes first.
    private static func suspendAwaiting(
        timeout: TimeInterval,
        arm: (_ resume: @escaping () -> Void) -> Void
    ) async -> Bool {
        let state = AwaitState()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            arm {
                guard !state.finished else { return }
                state.finished = true
                continuation.resume(returning: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                MainActor.assumeIsolated {
                    guard !state.finished else { return }
                    state.finished = true
                    continuation.resume(returning: false)
                }
            }
        }
    }

    /// "Nothing more happens", callback form. Prefer a sentinel route (route something afterwards and
    /// `awaitArrival` it: everything that was going to happen first has happened). When there is none,
    /// `watch` receives `fire` to call from the callback that must not run again; the test fails with
    /// `reason` if it runs within `window`. The window is the one place a passing test waits out a
    /// duration, because absence has no event to end it.
    static func awaitNothingMore(
        _ reason: String,
        for window: TimeInterval = 0.3,
        file: StaticString = #filePath,
        line: UInt = #line,
        watch: (_ fire: @escaping () -> Void) -> Void
    ) {
        let expectation = XCTestExpectation(description: reason)
        expectation.isInverted = true
        let once = AwaitState()
        watch {
            guard !once.finished else { return }
            once.finished = true
            expectation.fulfill()
        }
        failIfHappened(expectation, reason, window, file, line)
    }

    /// `awaitNothingMore` for what has no callback to hook: `happened` is asked at the end of every run
    /// loop turn during `window`, and the test fails with `reason` the first time it is true.
    static func awaitNothingMoreObserved(
        _ reason: String,
        for window: TimeInterval = 0.3,
        file: StaticString = #filePath,
        line: UInt = #line,
        happened: @escaping () -> Bool
    ) {
        let expectation = XCTestExpectation(description: reason)
        expectation.isInverted = true
        let observer = observeTurnEnds {
            if happened() { expectation.fulfill() }
        }
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        failIfHappened(expectation, reason, window, file, line)
    }

    private static func observeTurnEnds(_ body: @escaping () -> Void) -> CFRunLoopObserver {
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, 0
        ) { _, _ in
            MainActor.assumeIsolated { body() }
        }!
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        return observer
    }

    private static func finishAwaiting(
        _ expectation: XCTestExpectation,
        _ what: String,
        _ timeout: TimeInterval,
        _ failsOnTimeout: Bool,
        _ file: StaticString,
        _ line: UInt
    ) -> Bool {
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
        if result != .completed, failsOnTimeout {
            XCTFail("gave up after the \(timeout) s ceiling waiting for: \(what)", file: file, line: line)
        }
        return result == .completed
    }

    private static func failIfHappened(
        _ expectation: XCTestExpectation,
        _ reason: String,
        _ window: TimeInterval,
        _ file: StaticString,
        _ line: UInt
    ) {
        let result = XCTWaiter().wait(for: [expectation], timeout: window)
        if result != .completed {
            XCTFail("it happened again within \(window) s: \(reason)", file: file, line: line)
        }
    }
}

/// The same waits, callable from any test case without a fixture: `awaitCallback(...)`, `awaitHostIdle(of:...)`.
@MainActor
extension XCTestCase {

    @discardableResult
    func awaitCallback(
        _ what: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        start: (_ fulfill: @escaping () -> Void) -> Void
    ) -> Bool {
        Await.awaitCallback(what, timeout: timeout, file: file, line: line, start: start)
    }

    @discardableResult
    func awaitArrival(
        of id: UUID,
        on host: NavigationHost,
        _ what: String,
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        Await.awaitArrival(of: id, on: host, what, timeout: timeout, failsOnTimeout: failsOnTimeout, file: file, line: line)
    }

    @discardableResult
    func awaitHostIdle(
        of hosts: [NavigationHost],
        _ what: String,
        until condition: @escaping () -> Bool = { true },
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        Await.awaitHostIdle(of: hosts, what, until: condition, timeout: timeout, failsOnTimeout: failsOnTimeout, file: file, line: line)
    }

    @discardableResult
    func awaitObserved(
        _ what: String,
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: @escaping () -> Bool
    ) -> Bool {
        Await.awaitObserved(what, timeout: timeout, failsOnTimeout: failsOnTimeout, file: file, line: line, until: condition)
    }

    @discardableResult
    func awaitHostIdleAsync(
        of hosts: [NavigationHost],
        _ what: String,
        until condition: @escaping () -> Bool = { true },
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> Bool {
        await Await.awaitHostIdleAsync(of: hosts, what, until: condition, timeout: timeout, failsOnTimeout: failsOnTimeout, file: file, line: line)
    }

    @discardableResult
    func awaitObservedAsync(
        _ what: String,
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: @escaping () -> Bool
    ) async -> Bool {
        await Await.awaitObservedAsync(what, timeout: timeout, failsOnTimeout: failsOnTimeout, file: file, line: line, until: condition)
    }

    func awaitNothingMore(
        _ reason: String,
        for window: TimeInterval = 0.3,
        file: StaticString = #filePath,
        line: UInt = #line,
        watch: (_ fire: @escaping () -> Void) -> Void
    ) {
        Await.awaitNothingMore(reason, for: window, file: file, line: line, watch: watch)
    }

    func awaitNothingMoreObserved(
        _ reason: String,
        for window: TimeInterval = 0.3,
        file: StaticString = #filePath,
        line: UInt = #line,
        happened: @escaping () -> Bool
    ) {
        Await.awaitNothingMoreObserved(reason, for: window, file: file, line: line, happened: happened)
    }
}

extension HostFixture {

    @discardableResult
    func awaitCallback(
        _ what: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        start: (_ fulfill: @escaping () -> Void) -> Void
    ) -> Bool {
        Await.awaitCallback(what, timeout: timeout, file: file, line: line, start: start)
    }

    @discardableResult
    func awaitArrival(
        of id: UUID,
        on host: NavigationHost,
        _ what: String,
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        Await.awaitArrival(of: id, on: host, what, timeout: timeout, failsOnTimeout: failsOnTimeout, file: file, line: line)
    }

    @discardableResult
    func awaitHostIdle(
        of hosts: [NavigationHost],
        _ what: String,
        until condition: @escaping () -> Bool = { true },
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        Await.awaitHostIdle(of: hosts, what, until: condition, timeout: timeout, failsOnTimeout: failsOnTimeout, file: file, line: line)
    }

    @discardableResult
    func awaitObserved(
        _ what: String,
        timeout: TimeInterval = 5,
        failsOnTimeout: Bool = true,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: @escaping () -> Bool
    ) -> Bool {
        Await.awaitObserved(what, timeout: timeout, failsOnTimeout: failsOnTimeout, file: file, line: line, until: condition)
    }

    func awaitNothingMore(
        _ reason: String,
        for window: TimeInterval = 0.3,
        file: StaticString = #filePath,
        line: UInt = #line,
        watch: (_ fire: @escaping () -> Void) -> Void
    ) {
        Await.awaitNothingMore(reason, for: window, file: file, line: line, watch: watch)
    }

    func awaitNothingMoreObserved(
        _ reason: String,
        for window: TimeInterval = 0.3,
        file: StaticString = #filePath,
        line: UInt = #line,
        happened: @escaping () -> Bool
    ) {
        Await.awaitNothingMoreObserved(reason, for: window, file: file, line: line, happened: happened)
    }
}
