//
//  R1InteractiveTransitionTests.swift
//  StinsenHostedTests
//
//  R1.3t. Does the busy signal (`NavigationHost.wakeWhenBusyContextSettles`, R1.3a) arrive when an
//  interactive transition ends, finished or cancelled? R1.3a puts a completion on the
//  `transitionCoordinator` of whatever made the context busy; before the retry clock is taken away
//  this shows that an interactive coordinator reports its end to it.
//
//  Four tests: interactive pop and interactive modal dismissal, each finished and cancelled. In each,
//  a library route (`route(.push, to:)`) is requested while the transition is held half-way
//  (`update(0.3)`), so the host has to queue it; then the transition is finished or cancelled.
//
//  Contract asserted
//  - the route is on the navigation stack exactly once, in the place the outcome says:
//      pop finished     [root, target]            pop cancelled     [root, popped, target]
//      dismiss finished [root, target], no modal   dismiss cancelled [root, target], modal still up
//  - `busySignalStats[.hooked] == 1` while it is held (the route was held up by that coordinator, once)
//  - `busySignalStats[.fired] >= 1` (that coordinator reported its end)
//
//  Every value is printed as one line, `R1INTERACTIVE {json}`.
//
//  How the interaction is made. The pop borrows `navigationController.delegate` the way the library's
//  own animators do: `NavigationCoordinatable.navigationController()` puts a `NavigationDelegateProxy`
//  in the slot, assigning another delegate makes the proxy remember it and forward `animationControllerFor`
//  / `interactionControllerFor` to it, and assigning the proxy back ends the borrow. The test
//  saves `nav.delegate` (the proxy), assigns its own delegate, and restores the saved one at the end.
//  The sheet needs no navigation delegate: the modal's `transitioningDelegate` supplies the
//  interactive dismissal.
//
//  A hosted test cannot synthesise the touch of a back swipe or a sheet drag, so the transition is
//  started from code with the same UIKit machinery: a `UIPercentDrivenInteractiveTransition` handed back
//  by the delegate makes UIKit build an interactive `transitionCoordinator` (`isInteractive == true`),
//  which is the object the gesture would have produced.
//
//  Waits end on their event (`awaitHostIdle`, `awaitObserved`) with a ceiling; there is no fixed-time wait.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

// MARK: - Fixtures

@MainActor
private final class R1IScreen: UIViewController {
    let name: String
    private(set) var appearCount = 0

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

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        appearCount += 1
    }
}

@MainActor
private final class R1ICoordinator: NavigationCoordinatable {
    let stack = NavigationStack<R1ICoordinator>(initial: \.main)
    @Root var main = makeMain

    func makeMain() -> some View { Text("r1i") }
}

/// Slides the departing screen away (pop: to the right, dismiss: down) with `UIView.animate`.
@MainActor
private final class R1IAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    enum Kind { case pop, dismiss }
    let kind: Kind

    init(_ kind: Kind) { self.kind = kind }

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0.4 }

    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        guard let from = transitionContext.view(forKey: .from) else {
            transitionContext.completeTransition(false)
            return
        }
        if kind == .pop, let to = transitionContext.view(forKey: .to), to.superview !== container {
            container.insertSubview(to, belowSubview: from)
        }
        let start = from.frame
        UIView.animate(withDuration: transitionDuration(using: transitionContext), animations: {
            switch self.kind {
            case .pop: from.frame.origin.x = start.width
            case .dismiss: from.frame.origin.y = start.height
            }
        }, completion: { _ in
            let cancelled = transitionContext.transitionWasCancelled
            if cancelled { from.frame = start }
            transitionContext.completeTransition(!cancelled)
        })
    }
}

@MainActor
private final class R1INavDelegate: NSObject, UINavigationControllerDelegate {
    let interaction = UIPercentDrivenInteractiveTransition()
    private let animator = R1IAnimator(.pop)

    func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        operation == .pop ? animator : nil
    }

    func navigationController(
        _ navigationController: UINavigationController,
        interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning
    ) -> (any UIViewControllerInteractiveTransitioning)? {
        animationController === animator ? interaction : nil
    }
}

@MainActor
private final class R1IModalDelegate: NSObject, UIViewControllerTransitioningDelegate {
    let interaction = UIPercentDrivenInteractiveTransition()
    private let animator = R1IAnimator(.dismiss)

    func animationController(forDismissed dismissed: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        animator
    }

    func interactionControllerForDismissal(
        using animator: any UIViewControllerAnimatedTransitioning
    ) -> (any UIViewControllerInteractiveTransitioning)? {
        interaction
    }
}

// MARK: - Tests

@MainActor
final class R1InteractiveTransitionTests: XCTestCase {

    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?
    private var misuse: [String] = []
    private var closers: [() -> Void] = []

    override func setUp() {
        super.setUp()
        misuse = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        // `assertionFailure` ends the process; DEBUG's half of a report goes to a recorder.
        PresentationMisuse.assertHandler = { [unowned self] message in self.misuse.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.misuse.append(message) }
    }

    override func tearDown() {
        closers.reversed().forEach { $0() }
        closers = []
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    func testInteractivePop_finished_routeQueuedDuringItGoesUpOnce() {
        runPop(finish: true)
    }

    func testInteractivePop_cancelled_routeQueuedDuringItGoesUpOnce() {
        runPop(finish: false)
    }

    func testInteractiveSheetDismiss_finished_routeQueuedDuringItGoesUpOnce() {
        runSheet(finish: true)
    }

    func testInteractiveSheetDismiss_cancelled_routeQueuedDuringItGoesUpOnce() {
        runSheet(finish: false)
    }

    // MARK: - Scenarios

    private func runPop(finish: Bool) {
        let name = "pop_" + (finish ? "finished" : "cancelled")
        let (coordinator, window, nav) = makeRig()
        let host = coordinator.host

        let popped = R1IScreen("popped")
        coordinator.route(.push, to: popped)
        awaitHostIdle(of: [host], "the screen to pop is on the stack and the host is still",
                      until: { nav.viewControllers.count == 2 && self.quiet(nav, host) }, timeout: 3)
        guard setup(nav.viewControllers.last === popped && quiet(nav, host), "the screen to pop is not on the stack and still") else { return }
        let root = nav.viewControllers[0]

        let saved = nav.delegate
        let delegate = R1INavDelegate()
        defer { nav.delegate = saved }
        nav.delegate = delegate
        let readsBackAsSaved = nav.delegate === saved

        resetStats()
        nav.popViewController(animated: true)
        // UIKit's own transition, begun by the pop the test just asked for; no callback or route reports it.
        awaitObserved("the pop's interactive transition has begun", timeout: 3) { nav.transitionCoordinator?.isInteractive == true }
        guard setup(nav.transitionCoordinator?.isInteractive == true, "no interactive transitionCoordinator after popViewController") else { return }
        delegate.interaction.update(0.3)

        let target = R1IScreen("target")
        coordinator.route(.push, to: target)
        let hookedHeld = NavigationHost.busySignalStats[.hooked, default: 0]
        let pendingHeld = host.debugPendingRecordCount

        if finish { delegate.interaction.finish() } else { delegate.interaction.cancel() }
        awaitHostIdle(of: [host], "the target is on the stack and the host is still", until: {
            nav.viewControllers.contains { $0 === target } && self.quiet(nav, host)
        })

        let expected: [UIViewController] = finish ? [root, target] : [root, popped, target]
        report(name, [
            "interactiveCoordinator": true,
            "navDelegateReadsBackAsSavedProxy": readsBackAsSaved,
            "hookedWhileHeld": hookedHeld,
            "pendingWhileHeld": pendingHeld,
            "stackNames": nav.viewControllers.map { ($0 as? R1IScreen)?.name ?? "root" },
            "expectedNames": expected.map { ($0 as? R1IScreen)?.name ?? "root" },
            "targetAppearCount": target.appearCount,
        ])
        contract(nav.viewControllers.count == expected.count
                 && zip(nav.viewControllers, expected).allSatisfy { $0 === $1 },
                 "route is not on the stack exactly once in its place: \(nav.viewControllers.map { ($0 as? R1IScreen)?.name ?? "root" })")
        assertSignal(hookedHeld: hookedHeld)
        _ = window
    }

    private func runSheet(finish: Bool) {
        let name = "sheetDismiss_" + (finish ? "finished" : "cancelled")
        let (coordinator, window, nav) = makeRig()
        let host = coordinator.host
        let root = nav.viewControllers[0]

        let modalDelegate = R1IModalDelegate()
        // Cancelled: the modal stays the front-most screen, so the queued push needs a navigation
        // controller inside it. Finished: the modal is gone and the push goes to the root stack.
        let content = R1IScreen("modal")
        let modalNav: UINavigationController? = finish ? nil : UINavigationController(rootViewController: content)
        let modal: UIViewController = modalNav ?? content
        modal.modalPresentationStyle = .overFullScreen
        modal.transitioningDelegate = modalDelegate
        coordinator.route(.modal, to: modal)
        awaitHostIdle(of: [host], "the modal is presented and the host is still",
                      until: { nav.presentedViewController === modal && self.quiet(nav, host) && modal.transitionCoordinator == nil }, timeout: 3)
        guard setup(nav.presentedViewController === modal && quiet(nav, host), "the modal is not presented and still") else { return }

        resetStats()
        modal.dismiss(animated: true)
        // UIKit's own transition, begun by the dismissal the test just asked for; no callback or route reports it.
        awaitObserved("the dismissal's interactive transition has begun", timeout: 3) { modal.transitionCoordinator?.isInteractive == true }
        guard setup(modal.transitionCoordinator?.isInteractive == true, "no interactive transitionCoordinator after dismiss(animated:)") else { return }
        modalDelegate.interaction.update(0.3)

        let target = R1IScreen("target")
        coordinator.route(.push, to: target)
        let hookedHeld = NavigationHost.busySignalStats[.hooked, default: 0]
        let pendingHeld = host.debugPendingRecordCount

        if finish { modalDelegate.interaction.finish() } else { modalDelegate.interaction.cancel() }
        awaitHostIdle(of: [host], "the target is up, the dismissal is over and the host is still", until: {
            (finish ? nav.viewControllers.contains { $0 === target } : (modalNav?.viewControllers.contains { $0 === target } ?? false))
                && self.quiet(nav, host)
                && modal.transitionCoordinator == nil
                && (finish ? nav.presentedViewController == nil : nav.presentedViewController === modal)
        })

        let names = nav.viewControllers.map { ($0 as? R1IScreen)?.name ?? "root" }
        let modalNames = (modalNav?.viewControllers ?? []).map { ($0 as? R1IScreen)?.name ?? String(describing: type(of: $0)) }
        report(name, [
            "interactiveCoordinator": true,
            "hookedWhileHeld": hookedHeld,
            "pendingWhileHeld": pendingHeld,
            "stackNames": names,
            "modalStackNames": modalNames,
            "modalStillPresented": nav.presentedViewController === modal,
            "targetAppearCount": target.appearCount,
        ])
        if finish {
            contract(nav.viewControllers.count == 2 && nav.viewControllers[0] === root && nav.viewControllers[1] === target,
                     "route is not on the stack exactly once in its place: \(names)")
        } else {
            let inModal = modalNav?.viewControllers ?? []
            // What the library puts between the modal's own screen and the route (an unnamed
            // screen in the first run) is not this test's question; the route going up once,
            // on top of the modal that stayed, is.
            contract(inModal.first === content && inModal.last === target
                     && inModal.filter({ $0 === target }).count == 1
                     && nav.viewControllers.count == 1 && nav.viewControllers[0] === root,
                     "route is not in the modal's stack exactly once: modal \(modalNames), root \(names)")
        }
        contract(misuse.isEmpty, "misuse reported: \(misuse)")
        contract(finish ? nav.presentedViewController == nil : nav.presentedViewController === modal,
                 finish ? "the finished dismissal left the modal up" : "the cancelled dismissal did not leave the modal up")
        assertSignal(hookedHeld: hookedHeld)
        _ = window
    }

    // MARK: - Contract

    private func assertSignal(hookedHeld: Int) {
        let busy = NavigationHost.busySignalStats
        contract(hookedHeld == 1, "busySignalStats[.hooked] was \(hookedHeld) while the transition was held, not 1")
        contract(busy[.fired, default: 0] >= 1, "busySignalStats[.fired] is \(busy[.fired, default: 0]): the coordinator never reported its end")
    }

    // Q1.6 hole found in R1.3t (DRI 2026-12-16): a container the app hands to a route keeps
    // the children the app gave it. The library's appearance probe is added with addChild,
    // and for a UINavigationController that is a push, so the probe became the top screen
    // (an invisible one) of the app's own stack. Red until R1.6 removes the probe; part of
    // R1.6's acceptance.
    func testAppNavigationControllerAsModalRoute_keepsTheScreensTheAppGaveIt() {
        let (coordinator, _, nav) = makeRig()
        let content = R1IScreen("content")
        let appNav = UINavigationController(rootViewController: content)
        appNav.modalPresentationStyle = .fullScreen
        coordinator.route(.modal, to: appNav)
        awaitHostIdle(of: [coordinator.host], "the app's navigation controller is presented",
                      until: { nav.presentedViewController === appNav && appNav.transitionCoordinator == nil && appNav.viewIfLoaded?.window != nil }, timeout: 3)
        guard setup(nav.presentedViewController === appNav, "the app's navigation controller was not presented") else { return }
        let stack = appNav.viewControllers.map { String(describing: type(of: $0)) }
        contract(appNav.viewControllers.count == 1 && appNav.viewControllers[0] === content,
                 "the app's navigation stack is not what it gave: \(stack)")
        contract(appNav.topViewController === content,
                 "the top screen is not the app's: \(appNav.topViewController.map { String(describing: type(of: $0)) } ?? "nil")")
    }

    func testAppTabBarControllerAsModalRoute_keepsTheTabsTheAppGaveIt() {
        let (coordinator, _, nav) = makeRig()
        let first = R1IScreen("tab1")
        let second = R1IScreen("tab2")
        let appTabs = UITabBarController()
        appTabs.viewControllers = [first, second]
        appTabs.selectedIndex = 0
        appTabs.modalPresentationStyle = .fullScreen
        coordinator.route(.modal, to: appTabs)
        awaitHostIdle(of: [coordinator.host], "the app's tab bar controller is presented",
                      until: { nav.presentedViewController === appTabs && appTabs.transitionCoordinator == nil && appTabs.viewIfLoaded?.window != nil }, timeout: 3)
        guard setup(nav.presentedViewController === appTabs, "the app's tab bar controller was not presented") else { return }
        let tabs = (appTabs.viewControllers ?? []).map { String(describing: type(of: $0)) }
        contract((appTabs.viewControllers ?? []).count == 2
                 && appTabs.viewControllers?[0] === first && appTabs.viewControllers?[1] === second,
                 "the app's tabs are not what it gave: \(tabs)")
        contract(appTabs.selectedViewController === first,
                 "the selected tab is not the app's: \(appTabs.selectedViewController.map { String(describing: type(of: $0)) } ?? "nil")")
    }

    // MARK: - Helpers

    private func makeRig() -> (R1ICoordinator, UIWindow, UINavigationController) {
        let coordinator = R1ICoordinator()
        let nav = coordinator.navigationController()
        let window = AppHostWindow.make()
        window.rootViewController = nav
        window.makeKeyAndVisible()
        nav.loadViewIfNeeded()
        window.layoutIfNeeded()
        closers.append { window.isHidden = true; window.rootViewController = nil }
        awaitHostIdle(of: [coordinator.host], "the root screen is in the window",
                      until: { nav.viewControllers.first?.viewIfLoaded?.window != nil }, timeout: 3)
        return (coordinator, window, nav)
    }

    /// Nothing in flight: no UIKit transition, nothing queued.
    private func quiet(_ nav: UINavigationController, _ host: NavigationHost) -> Bool {
        nav.transitionCoordinator == nil
            && nav.presentedViewController?.transitionCoordinator == nil
            && host.debugPendingRecordCount == 0
    }

    private func resetStats() {
        NavigationHost.resetWakeStats()
        NavigationHost.resetBusySignalStats()
    }

    private func report(_ name: String, _ extra: [String: Any]) {
        var out = extra
        out["test"] = name
        var wake: [String: [String: Int]] = [:]
        for (reason, stat) in NavigationHost.wakeStats {
            wake[reason.rawValue] = ["wakes": stat.wakes, "progressed": stat.progressed]
        }
        var busy: [String: Int] = [:]
        for (signal, count) in NavigationHost.busySignalStats { busy[signal.rawValue] = count }
        out["wakeStats"] = wake
        out["busySignalStats"] = busy
        out["misuse"] = misuse
        let data = try! JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
        print("R1INTERACTIVE " + String(decoding: data, as: UTF8.self))
        fflush(stdout)
    }

    @discardableResult
    private func setup(_ condition: @autoclosure () -> Bool, _ message: String,
                       file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let holds = condition()
        if !holds { XCTFail("[setup] \(message)", file: file, line: line) }
        return holds
    }

    private func contract(_ condition: @autoclosure () -> Bool, _ message: String,
                          file: StaticString = #filePath, line: UInt = #line) {
        if !condition() { XCTFail("[contract] \(message)", file: file, line: line) }
    }
}
