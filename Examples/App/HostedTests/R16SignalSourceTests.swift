//
//  R16SignalSourceTests.swift
//  StinsenHostedTests
//
//  R1.6 (a). Where the host hears a screen's appearance from, once the injected probe is on its way out.
//  Written before the Sources change (`.local/r1/r1.6a/sources.diff`): red on HEAD, green with the diff.
//
//  1. `testForeignScreenBusyWithNoCoordinator_*` (C1, the noCoordinator branch of
//     `NavigationHost.wakeWhenBusyContextSettles`)
//     A navigation controller the app made (no `NavigationDelegateProxy`, nobody here owns it), the host
//     bound to its root, and a screen the app pushed itself on top. That screen is busy with no
//     `transitionCoordinator`, which `resolveContext` reads as `.busy`, and the host has no probe on it,
//     so nothing tells the host when the busy is over. HEAD: the route waits for the give-up check
//     (`transitionTimeout`, 3s) and then fails. With C1 the host looks once, a turn later.
//     Not made with real UIKit: a real `present(animated: false)` was measured with `isBeingPresented`
//     true for ~0.2s after it returned (`.local/p4/hosted-*.log`, HOSTED_PRESENT), and whether UIKit gives
//     it a `transitionCoordinator` is not measured. A stand-in overrides `isBeingPresented` instead, the
//     way `BusyControlViewController` in `TransitionArrivalTests` does, and its busy ends with no
//     appearance event, as a foreign screen's does for a host that is not listening to it.
//  2. `testForeignScreenBusyWithNoCoordinator_looksOnlyOnce` (the same branch: no new poll)
//     The busy does not end. The branch is entered by the route and by the one wake, not by every turn.
//  3. `testLibraryAnchor_*` (a1: `IntrospectionUIViewController` reports itself)
//     The SwiftUI entry point (`coordinator.view()`): its anchor is a library screen, so the host is told
//     by the screen itself and no `ScreenProbe` child is put in it. The app-facing callbacks of the
//     coordinator still come, once each.
//
//  4. `testModalThenNextRoute_*` (R1.6a2: the tail after a library modal arrives)
//     A library modal, then, from the first screen's `screenDidAppear` (the turn the host's own
//     `didAppear` handling has just run), the next modal. UIKit still reads the first screen as
//     `isBeingPresented` there. Written to see whether that tail reaches the noCoordinator branch: it
//     does not. Measured green before any Sources change, animated false and true (busy, but UIKit
//     gives a `transitionCoordinator`, so the hooked wake carries it). Kept as guards of that path;
//     no Sources change was made for it.
//
//  Waits end on their event (`awaitHostIdle`, `awaitCallback`, `awaitArrival`); nothing is timed. A count that must
//  not grow is read after a route sent to the host afterwards has arrived (`awaitSentinel`), or, where the host
//  can take no route, over a window (`awaitNothingMoreObserved`).
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

// MARK: - Fixtures

/// A screen that can read as mid-presentation with no transition coordinator behind it.
private final class R16BusyScreen: UIViewController {
    var simulatedBusy = false

    override var isBeingPresented: Bool {
        simulatedBusy || super.isBeingPresented
    }
}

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
private final class R16Coordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = NavigationStack<R16Coordinator>(initial: \.main)
    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    enum Seen: Equatable {
        case willAppear, didAppear, willDisappear
        case didDisappear(ScreenDisappearReason)
    }
    /// What the app-facing callbacks said, in order.
    private(set) var seen: [(event: Seen, viewController: UIViewController)] = []

    func screenWillAppear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        seen.append((.willAppear, viewController))
    }

    /// Runs inside `screenDidAppear`, after the event is recorded.
    var onDidAppear: ((UIViewController) -> Void)?

    func screenDidAppear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        seen.append((.didAppear, viewController))
        onDidAppear?(viewController)
    }

    func screenWillDisappear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        seen.append((.willDisappear, viewController))
    }

    func screenDidDisappear(_ route: RouteKey, viewController: UIViewController, reason: ScreenDisappearReason) {
        seen.append((.didDisappear(reason), viewController))
    }

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View { Text("r16") }
}

@MainActor
final class R16SignalSourceTests: XCTestCase {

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

    // MARK: - 1. C1: a busy on a screen the host does not listen to

    /// RED on HEAD. The route is asked for while the app's own screen on top reads as busy; the busy
    /// ends in the same turn, with no appearance event the host can hear. Nothing wakes the queue, so the
    /// route goes up only when the give-up check (3s) has failed it, and the test stops waiting after 1s.
    /// With C1 the branch schedules one look a turn later, finds the context ready and pushes.
    func testForeignScreenBusyWithNoCoordinator_routeGoesUpLongBeforeTheGiveUpCheck() {
        guard let rig = makeForeignBusyRig() else { return }
        let before = NavigationHost.busySignalStats[.noCoordinator, default: 0]

        let next = UIViewController()
        rig.coordinator.route(.push, to: next)

        let entered = NavigationHost.busySignalStats[.noCoordinator, default: 0] - before
        guard entered >= 1, rig.host.debugPendingRecordCount == 1 else {
            XCTFail("[setup] the route was not held up by a busy with no coordinator: entered \(entered), pending \(rig.host.debugPendingRecordCount)")
            return
        }
        // The busy ends in this turn, before anything that was scheduled by the route has run.
        rig.foreign.simulatedBusy = false

        awaitScreenArrival(next, on: rig.host, "the route is on the host's stack", timeout: 1)
        let arrived = rig.nav.viewControllers.contains { $0 === next }
        XCTAssertTrue(arrived, "the route is on the stack within 1s, long before the 3s give-up check")
        XCTAssertTrue(rig.coordinator.failures.isEmpty, "no failure reported: \(rig.coordinator.failures)")
        XCTAssertTrue(misuse.isEmpty, "nothing was misused: \(misuse)")
    }

    /// RED on HEAD (the branch is entered once there, not twice). The busy does not end. The branch is
    /// entered by the route (1) and by the one wake a turn later (2) and not again: no poll, however
    /// many turns go by. Whether the wake is a poll is exactly this count: a wake that rescheduled itself
    /// would enter the branch every turn.
    func testForeignScreenBusyWithNoCoordinator_looksOnlyOnce() {
        guard let rig = makeForeignBusyRig() else { return }
        let before = NavigationHost.busySignalStats[.noCoordinator, default: 0]

        rig.coordinator.route(.push, to: UIViewController())
        // The busy never ends, so the route stays pending and no later route can arrive to show that nothing more
        // comes: the count is watched over a window instead, and read once it is over.
        awaitNothingMoreObserved("the branch is entered again after the route's own look and the one wake after it",
                                 happened: { NavigationHost.busySignalStats[.noCoordinator, default: 0] - before > 2 })

        let entered = NavigationHost.busySignalStats[.noCoordinator, default: 0] - before
        XCTAssertEqual(entered, 2, "the route's own look, then one more a turn later; not one per turn")
        XCTAssertEqual(rig.host.debugPendingRecordCount, 1, "the busy has not ended, so the route is still waiting")
    }

    private struct ForeignBusyRig {
        let coordinator: R16Coordinator
        let host: NavigationHost
        let nav: UINavigationController
        let foreign: R16BusyScreen
    }

    /// A navigation controller of the app's own with the host bound to its root, and a screen the app
    /// pushed on top without telling the host, still, in the window, and now reading as busy.
    private func makeForeignBusyRig() -> ForeignBusyRig? {
        let coordinator = R16Coordinator()
        let base = UIViewController()
        let nav = UINavigationController(rootViewController: base)
        show(nav)
        let host = coordinator.host
        DeferredMisuseReportLifetime.register(host)
        hosts.append(host)
        host.bind(base: base)

        let foreign = R16BusyScreen()
        nav.pushViewController(foreign, animated: false)
        awaitHostIdle(of: [host], "the app's screen is on the window and still",
                      until: { foreign.viewIfLoaded?.window != nil && nav.transitionCoordinator == nil })
        guard foreign.viewIfLoaded?.window != nil, nav.transitionCoordinator == nil else {
            XCTFail("[setup] the app's screen is not on the window and still")
            return nil
        }
        guard ScreenLifecycleAttachment.attached(to: foreign, receiver: host) == nil else {
            XCTFail("[setup] the host listens to the app's screen")
            return nil
        }
        foreign.simulatedBusy = true
        return ForeignBusyRig(coordinator: coordinator, host: host, nav: nav, foreign: foreign)
    }

    // MARK: - 2. a1: the anchor of `view()` reports itself

    /// RED on HEAD: the anchor has a `ScreenProbe` child and the host's observation of it is that probe.
    /// With a1 the anchor is a `ScreenLifecycleReporting` screen: no probe, the observation is the
    /// reporter's. The callbacks of the coordinator are the same either way (and are what keeps this
    /// from being a test of a type name): the anchor appeared, then, when a screen is pushed over it,
    /// it was told it would disappear and did, covered, once each.
    func testLibraryAnchor_reportsItself_andTheCoordinatorStillHearsIt() {
        let coordinator = R16Coordinator()
        let anchored = UIHostingController(rootView: coordinator.view())
        let nav = UINavigationController(rootViewController: anchored)
        let host = coordinator.host
        DeferredMisuseReportLifetime.register(host)
        hosts.append(host)

        awaitCallback("the anchor reported didAppear") { fulfill in
            coordinator.onDidAppear = { [unowned coordinator] _ in
                coordinator.onDidAppear = nil
                fulfill()
            }
            show(nav)
        }
        guard let base = host.base, base is IntrospectionUIViewController,
              coordinator.seen.contains(where: { $0.event == .didAppear && $0.viewController === base }) else {
            XCTFail("[setup] the host is not bound to the anchor of view(), or it did not appear: \(String(describing: host.base))")
            return
        }

        XCTAssertFalse(base.children.contains { $0 is ScreenProbe }, "no probe is injected into a library screen")
        let observation = ScreenLifecycleAttachment.attached(to: base, receiver: host)
        XCTAssertNotNil(observation, "the host has an observation of the anchor")
        XCTAssertFalse(observation is ScreenProbe, "and it is the screen's own report, not a probe's")

        coordinator.route(.push, to: UIViewController())
        awaitHostIdle(of: [host], "the pushed screen is up and the host has nothing pending",
                      until: { nav.viewControllers.count == 2 && nav.transitionCoordinator == nil && host.debugPendingRecordCount == 0 })
        // A route sent after the push and awaited: the anchor's disappearance reports came before it.
        awaitSentinel(coordinator, "a route sent after the push")

        let anchorEvents = coordinator.seen.filter { $0.viewController === base }.map(\.event)
        XCTAssertEqual(anchorEvents.filter { $0 == .didAppear }.count, 1, "appeared once: \(anchorEvents)")
        XCTAssertEqual(anchorEvents.filter { $0 == .willDisappear }.count, 1, "will-disappear once: \(anchorEvents)")
        XCTAssertEqual(
            anchorEvents.filter { $0 == .didDisappear(.covered) }.count, 1,
            "did-disappear once, covered: \(anchorEvents)"
        )
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)")
        XCTAssertTrue(misuse.isEmpty, "nothing was misused: \(misuse)")
    }

    // MARK: - 3. R1.6a2: the tail after a library modal is carried by the transition coordinator

    /// The next route is asked for in the first modal's `screenDidAppear`, the turn after the host's
    /// `didAppear` handling. It must go up within 2s (the give-up check is 3s) and never through the
    /// noCoordinator branch. Each transition ends once: `.transitionEnded` wakes are counted, and a
    /// completion that came on top of `didAppear` (or the other way round) would make a third.
    func testModalThenNextRoute_animatedFalse() {
        modalThenNextRoute(animated: false)
    }

    func testModalThenNextRoute_animatedTrue() {
        modalThenNextRoute(animated: true)
    }

    private func modalThenNextRoute(animated: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let coordinator = R16Coordinator()
        let base = UIViewController()
        show(base)
        let host = coordinator.host
        DeferredMisuseReportLifetime.register(host)
        hosts.append(host)
        host.bind(base: base)

        let first = UIViewController()
        let second = UIViewController()
        var asked = false
        let noCoordinatorBefore = NavigationHost.busySignalStats[.noCoordinator, default: 0]
        let endedBefore = NavigationHost.wakeStats[.transitionEnded]?.wakes ?? 0

        awaitCallback("the first modal reported didAppear and asked for the second", file: file, line: line) { fulfill in
            coordinator.onDidAppear = { [unowned coordinator] screen in
                guard screen === first, !asked else { return }
                asked = true
                host.restorationContext = PresentationContext(animated: animated)
                coordinator.route(.modal, to: second)
                host.restorationContext = nil
                fulfill()
            }
            host.restorationContext = PresentationContext(animated: animated)
            coordinator.route(.modal, to: first)
            host.restorationContext = nil
        }
        guard asked else {
            XCTFail("[setup] the first modal never reported didAppear", file: file, line: line)
            return
        }

        awaitScreenArrival(second, on: host, "the second modal is up", timeout: 2, file: file, line: line)
        XCTAssertTrue(second.presentingViewController === first, "the next route is up within 2s, long before the 3s give-up check", file: file, line: line)

        awaitHostIdle(of: [host], "the queue is free", until: { !host.hasActiveTransition }, timeout: 2, file: file, line: line)
        // Any route sent now would add an end of its own to the count measured, so the count is watched over a
        // window: a third end, or a second signal turned into one, would show in it.
        awaitNothingMoreObserved("a transition end beyond the one each modal has",
                                 file: file, line: line,
                                 happened: { (NavigationHost.wakeStats[.transitionEnded]?.wakes ?? 0) - endedBefore > 2 })
        let entered = NavigationHost.busySignalStats[.noCoordinator, default: 0] - noCoordinatorBefore
        let ended = (NavigationHost.wakeStats[.transitionEnded]?.wakes ?? 0) - endedBefore
        XCTAssertEqual(entered, 0, "the next route never met a busy with no coordinator", file: file, line: line)
        XCTAssertEqual(ended, 2, "two modals, two ends: one each, however many signals came", file: file, line: line)
        XCTAssertFalse(host.hasActiveTransition, "the queue is free", file: file, line: line)
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)", file: file, line: line)
        XCTAssertTrue(misuse.isEmpty, "nothing was misused: \(misuse)", file: file, line: line)
    }

    // MARK: - Helpers

    private func show(_ root: UIViewController) {
        let window = AppHostWindow.make()
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.loadViewIfNeeded()
        window.layoutIfNeeded()
        self.window = window
    }

    /// The arrival of the route that put `screen` on the host's books. The wait is the host's own, so it ends on
    /// the arrival signal.
    @discardableResult
    private func awaitScreenArrival(_ screen: UIViewController, on host: NavigationHost, _ what: String,
                                    timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard let id = host.records.first(where: { $0.carries(screen) })?.id else {
            XCTFail("the screen is not on the host's books: \(what)", file: file, line: line)
            return false
        }
        return awaitArrival(of: id, on: host, what, timeout: timeout, file: file, line: line)
    }

    /// A route sent to the host after everything under test, and awaited. Whatever was still going to be
    /// reported before it has been reported by the time it has arrived.
    private func awaitSentinel(_ coordinator: R16Coordinator, _ what: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let sentinel = UIViewController()
        coordinator.route(.push, to: sentinel)
        awaitScreenArrival(sentinel, on: coordinator.host, what, file: file, line: line)
    }
}
