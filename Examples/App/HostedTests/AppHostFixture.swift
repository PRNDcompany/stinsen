//
//  AppHostFixture.swift
//  StinsenHostedTests
//
//  `Tests/StinsenTests/HostFixture.swift`, for the app host: the same anchor in a navigation
//  controller in a window, the same `settle` helpers, and the same bind. The one difference is
//  where the window comes from: `AppHostWindow.make()`, a window on the app's own scene,
//  instead of a `UIWindow(frame:)` with no scene.
//

import UIKit
import XCTest
@testable import Stinsen

/// Hosted tests restore global misuse hooks after clearing routes with deferred reports.
@MainActor
enum DeferredMisuseReportLifetime {
    private static var hosts: [NavigationHost]?

    static func begin() {
        precondition(hosts == nil, "a report lifetime is already active")
        hosts = []
    }

    static func register(_ host: NavigationHost) {
        hosts?.append(host)
    }

    static func end() {
        guard let owned = hosts else { return }
        for host in owned.reversed() { host.teardown() }
        hosts = nil
    }
}

@MainActor
final class AppHostFixture {

    let window: UIWindow
    let navigation: UINavigationController

    /// The screen the coordinator hangs its own off — the same role the SwiftUI anchor
    /// plays in a real app.
    let base = UIViewController()

    init<T: NavigationCoordinatable>(coordinator: T) {
        window = AppHostWindow.make()
        navigation = UINavigationController(rootViewController: base)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        base.loadViewIfNeeded()
        window.layoutIfNeeded()

        coordinator.host.bind(base: base)
        DeferredMisuseReportLifetime.register(coordinator.host)
        precondition(base.viewIfLoaded?.window != nil,
                     "fixture is not on screen; the coordinator would have nowhere to present")
    }

    /// Lets UIKit finish whatever transition is in flight.
    func settle(_ duration: TimeInterval = 0.8) {
        RunLoop.current.run(until: Date().addingTimeInterval(duration))
    }

    /// Pumps the run loop until `condition` holds, then stops.
    func settle(until condition: () -> Bool, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    deinit {
        window.isHidden = true
    }
}

// MARK: - Waiting for the event, not for the clock
//
// The `settle` helpers above wait on time: a fixed duration, or a condition polled every 20 ms. The
// helpers below wait on the thing itself, in this order of preference, and every one of them returns the
// moment its event has happened. A `timeout` is a ceiling that fails the test with what was being
// waited for; it is never a delay a passing test pays. None of them runs the run loop by hand or sleeps:
// they hand an `XCTestExpectation` to `XCTWaiter`, which does the waiting.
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
/// calls them straight from the test case (`extension XCTestCase` below); `AppHostFixture` forwards to the same ones.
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

extension AppHostFixture {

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
