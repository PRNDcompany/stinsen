//
//  MixedNavigationTests.swift
//  StinsenTests
//
//  A coordinator shares its screens with things it does not control: an app's own
//  `popViewController`, a `.sheet` from inside a screen, a `NavigationLink` with no stack
//  around it, `@Environment(\.dismiss)`, a back swipe. These put a coordinator in each of
//  those situations and ask whether it still says the right thing.
//
//  Two kinds of navigation container, because the answer differs and the difference is
//  the design:
//
//  - **Stinsen's own** (`coordinator.navigationController()`) carries a delegate proxy, so
//    a push or pop is noticed the moment UIKit finishes it, with no help from the screen.
//  - **Anyone else's** (a plain `UINavigationController` around `viewController()`, which
//    is what an app or a library builds) has none. It is brought up to date on the next
//    navigation call or lifecycle signal.
//
//  The screen that tells the two apart is `SilentScreen`: a container that does not
//  forward appearance callbacks, so its lifecycle probe never hears it leave. Anything
//  else would be noticed by the probe in either container and prove nothing about the
//  proxy.
//
//  Waits are conditions (`settle(until:)`), never durations: a fixed wait is a bet on how
//  busy the machine is. The one place a short timeout is used on purpose is a test that
//  asserts nothing happened, which can only ever be "nothing happened for a while".
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

// MARK: - Fixtures

/// A screen whose probe is silent. See the file header.
private final class SilentScreen: UIViewController {
    override var shouldAutomaticallyForwardAppearanceMethods: Bool { false }
}

/// What an app's navigation delegate looks like: counts what it is told and supplies its
/// own transition.
@MainActor
private final class RecordingDelegate: NSObject, UINavigationControllerDelegate {
    private(set) var willShowCount = 0
    private(set) var didShowCount = 0
    private(set) var animationQueries = 0
    let animator = StubAnimator()

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        willShowCount += 1
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        didShowCount += 1
    }

    func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        animationQueries += 1
        return animator
    }
}

@MainActor
private final class StubAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private(set) var runCount = 0

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0.05 }

    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        runCount += 1
        if let toView = transitionContext.view(forKey: .to) {
            transitionContext.containerView.addSubview(toView)
        }
        transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
    }
}

/// An optional callback the proxy does not implement itself, to see it handed through.
@MainActor
private final class OrientationDelegate: NSObject, UINavigationControllerDelegate {
    func navigationControllerSupportedInterfaceOrientations(_ navigationController: UINavigationController) -> UIInterfaceOrientationMask {
        .landscapeLeft
    }
}

/// Carries `@Environment(\.dismiss)` out of the view it belongs to.
@MainActor
private final class DismissHandoff {
    var dismiss: (() -> Void)?
}

private struct DismissingScreen: View {
    @Environment(\.dismiss) private var dismiss
    let handoff: DismissHandoff

    var body: some View {
        Text("modal").onAppear { handoff.dismiss = { dismiss() } }
    }
}

/// A SwiftUI `NavigationLink` with no `NavigationView` or `NavigationStack` around it,
/// driven by a flag so a test can press it.
@MainActor
private final class LinkModel: ObservableObject {
    @Published var isActive = false
}

private struct StacklessLinkScreen: View {
    @ObservedObject var model: LinkModel

    var body: some View {
        // The `isActive` initialiser is deprecated from iOS 16, and it is the one that can
        // be pressed from code on every OS this package supports.
        NavigationLink(destination: Text("destination"), isActive: $model.isActive) {
            Text("go")
        }
    }
}

/// A window, a navigation controller and a coordinator inside it.
@MainActor
private final class Rig {

    enum Container {
        /// `coordinator.navigationController()`.
        case stinsen
        /// What an app or a library builds: a plain controller around `viewController()`.
        case plain
    }

    let coordinator = TestNavigationCoordinator()
    let window: UIWindow
    let navigation: UINavigationController

    var base: UIViewController { navigation.viewControllers[0] }

    init(_ container: Container) {
        switch container {
        case .stinsen:
            navigation = coordinator.navigationController()
        case .plain:
            navigation = UINavigationController(rootViewController: coordinator.viewController())
        }
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()
    }

    deinit {
        window.isHidden = true
    }
}

// MARK: - Tests

@MainActor
final class MixedNavigationTests: XCTestCase {

    private var rig: Rig!

    private var coordinator: TestNavigationCoordinator { rig.coordinator }
    private var navigation: UINavigationController { rig.navigation }

    override func tearDown() {
        rig = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Pumps the run loop until `condition` holds, then stops.
    private func settle(until condition: () -> Bool, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func makeRig(_ container: Rig.Container) {
        rig = Rig(container)
        // The coordinator can present from `base` once it is in a window, and not before.
        settle(until: { self.rig.base.viewIfLoaded?.window != nil })
        XCTAssertNotNil(rig.base.viewIfLoaded?.window, "the rig never reached a window")
    }

    private func screen(_ title: String) -> UIViewController {
        let controller = UIViewController()
        controller.title = title
        return controller
    }

    private var titles: String {
        navigation.viewControllers.map { $0.title ?? "?" }.joined(separator: ", ")
    }

    /// Routes `controller` through the coordinator and waits until it is what the user sees.
    @discardableResult
    private func push(_ controller: UIViewController, id: String, onDismiss: (() -> Void)? = nil) -> UIViewController {
        coordinator.route(.push, to: controller, id: id, onDismiss: onDismiss)
        settle(until: {
            self.navigation.topViewController === controller
                && self.navigation.transitionCoordinator == nil
                && controller.viewIfLoaded?.window != nil
        })
        XCTAssertTrue(navigation.topViewController === controller, "\(id) never reached the top: \(titles)")
        return controller
    }

    /// Pops on the navigation controller itself and waits until UIKit has let go of the
    /// screen.
    @discardableResult
    private func popOutsideTheCoordinator() -> UIViewController? {
        guard let popped = navigation.popViewController(animated: false) else {
            XCTFail("nothing to pop")
            return nil
        }
        rig.window.layoutIfNeeded()
        settle(until: { !popped.isAttachedToHierarchy })
        XCTAssertFalse(popped.isAttachedToHierarchy, "\(popped.title ?? "screen") is still attached after the pop")
        return popped
    }

    private func presentSheet(from presenter: UIViewController) -> UIViewController {
        let sheet = screen("sheet")
        sheet.modalPresentationStyle = .pageSheet
        presenter.present(sheet, animated: false)
        rig.window.layoutIfNeeded()
        settle(until: { sheet.presentingViewController != nil && sheet.viewIfLoaded?.window != nil && !sheet.isBeingPresented })
        XCTAssertNotNil(sheet.presentingViewController, "the sheet never came up")
        return sheet
    }

    // MARK: - An outside pop, with and without Stinsen's container

    /// The proxy is what notices: the screen's probe is silent, and nothing else is asked
    /// of the coordinator.
    func testStinsenContainer_externalPop_firesOnDismissOnce_withoutAnotherCall() {
        makeRig(.stinsen)
        var fired = 0
        push(SilentScreen(), id: "silent", onDismiss: { fired += 1 })

        popOutsideTheCoordinator()
        settle(until: { fired > 0 })

        XCTAssertEqual(fired, 1, "noticed at the pop, with no navigation call and no lifecycle signal")
        XCTAssertTrue(coordinator.stack.value.isEmpty, "the stack is already right")
        XCTAssertNil(coordinator.stack.currentRouteKey)

        // Later reads and calls do not report it again.
        coordinator.host.reconcile()
        coordinator.host.reconcile()
        coordinator.popToRoot()
        XCTAssertEqual(fired, 1, "exactly once")
    }

    func testStinsenContainer_externalPop_ofAnOrdinaryScreen_firesOnDismissOnce() {
        makeRig(.stinsen)
        var fired = 0
        push(screen("ordinary"), id: "ordinary", onDismiss: { fired += 1 })

        popOutsideTheCoordinator()
        settle(until: { fired > 0 })

        XCTAssertEqual(fired, 1)
        XCTAssertTrue(coordinator.stack.value.isEmpty)

        coordinator.host.reconcile()
        coordinator.popToRoot()
        XCTAssertEqual(fired, 1, "the probe and the proxy both heard it, and it was reported once")
    }

    func testStinsenContainer_externalPopToRoot_reportsEveryScreenOnce_deepestFirst() {
        makeRig(.stinsen)
        var order: [String] = []
        push(screen("a"), id: "a", onDismiss: { order.append("a") })
        push(screen("b"), id: "b", onDismiss: { order.append("b") })
        push(SilentScreen(), id: "c", onDismiss: { order.append("c") })

        navigation.popToRootViewController(animated: false)
        rig.window.layoutIfNeeded()
        settle(until: { order.count >= 3 })

        XCTAssertEqual(order, ["c", "b", "a"], "deepest first, each once")
        XCTAssertTrue(coordinator.stack.value.isEmpty)
    }

    /// Not a gap to close: a container nobody at Stinsen made gets no proxy, so an outside
    /// pop is picked up by the next thing the coordinator is asked to do.
    func testOtherContainer_externalPop_isCaughtUpOnTheNextCall() {
        makeRig(.plain)
        XCTAssertNil(NavigationDelegateProxy.installed(on: navigation), "no proxy on a container Stinsen did not make")
        XCTAssertNil(navigation.delegate)

        var fired = 0
        push(SilentScreen(), id: "silent", onDismiss: { fired += 1 })

        popOutsideTheCoordinator()
        settle(until: { fired > 0 }, timeout: 0.5)
        XCTAssertEqual(fired, 0, "nothing told the coordinator, so it has not been told")
        XCTAssertNil(coordinator.stack.currentRouteKey, "a read still answers for what is on screen")

        coordinator.popToRoot()

        XCTAssertEqual(fired, 1, "the next call brought it up to date")
        XCTAssertTrue(coordinator.stack.value.isEmpty)

        coordinator.host.reconcile()
        XCTAssertEqual(fired, 1, "exactly once")
    }

    func testStinsenContainer_hasTheProxyInTheDelegateSlot() {
        makeRig(.stinsen)

        XCTAssertTrue(navigation.delegate is NavigationDelegateProxy)
        XCTAssertNotNil(NavigationDelegateProxy.installed(on: navigation))
    }

    // MARK: - The app's own delegate keeps working

    private func assertAppDelegateIsServed(
        _ delegate: RecordingDelegate,
        on navigation: UINavigationController,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let stranger = screen("stranger")
        navigation.pushViewController(stranger, animated: true)
        settle(until: {
            delegate.animator.runCount > 0
                && delegate.didShowCount > 0
                && navigation.transitionCoordinator == nil
        })

        XCTAssertGreaterThan(delegate.willShowCount, 0, "willShow reached the app's delegate", file: file, line: line)
        XCTAssertGreaterThan(delegate.didShowCount, 0, "didShow reached the app's delegate", file: file, line: line)
        XCTAssertGreaterThan(delegate.animationQueries, 0, "animationControllerFor reached the app's delegate", file: file, line: line)
        XCTAssertGreaterThan(delegate.animator.runCount, 0, "the app's own transition was the one that ran", file: file, line: line)
        XCTAssertTrue(navigation.topViewController === stranger, file: file, line: line)
    }

    func testAppDelegateSetBeforeTheProxy_isStillServed() {
        // A container someone else made, which already has a delegate when Stinsen arrives.
        // Nothing Stinsen creates looks like this yet; it is the entry point a library
        // container will use to opt in.
        let coordinator = TestNavigationCoordinator()
        let navigation = UINavigationController(rootViewController: coordinator.viewController())
        let app = RecordingDelegate()
        navigation.delegate = app
        NavigationDelegateProxy.install(on: navigation) { [weak host = coordinator.host] in host?.reconcile() }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer { window.isHidden = true }

        XCTAssertTrue(navigation.delegate is NavigationDelegateProxy)
        assertAppDelegateIsServed(app, on: navigation)
    }

    func testAppDelegateSetAfterTheProxy_isServed() {
        makeRig(.stinsen)
        let app = RecordingDelegate()

        navigation.delegate = app

        XCTAssertTrue(navigation.delegate is NavigationDelegateProxy, "the proxy goes back in the slot")
        assertAppDelegateIsServed(app, on: navigation)
    }

    func testReplacingTheAppDelegate_movesTheForwarding_andStinsenStillNotices() {
        makeRig(.stinsen)
        var fired = 0
        push(SilentScreen(), id: "silent", onDismiss: { fired += 1 })
        let first = RecordingDelegate()
        let second = RecordingDelegate()
        navigation.delegate = first
        navigation.delegate = second
        let firstDidShow = first.didShowCount

        popOutsideTheCoordinator()
        settle(until: { fired > 0 && second.didShowCount > 0 })

        XCTAssertEqual(first.didShowCount, firstDidShow, "the replaced delegate hears nothing more")
        XCTAssertGreaterThan(second.didShowCount, 0)
        XCTAssertEqual(fired, 1, "and the coordinator was still told")
    }

    func testClearingTheAppDelegate_doesNotSilenceStinsen() {
        makeRig(.stinsen)
        var fired = 0
        push(SilentScreen(), id: "silent", onDismiss: { fired += 1 })
        let app = RecordingDelegate()
        navigation.delegate = app

        navigation.delegate = nil

        XCTAssertTrue(navigation.delegate is NavigationDelegateProxy)
        popOutsideTheCoordinator()
        settle(until: { fired > 0 })
        XCTAssertEqual(fired, 1)
    }

    func testProxy_answersOnlyForTheOptionalCallbacksTheAppDelegateImplements() {
        makeRig(.stinsen)
        let orientations = #selector(UINavigationControllerDelegate.navigationControllerSupportedInterfaceOrientations(_:))

        XCTAssertEqual(navigation.delegate?.responds(to: orientations), false,
            "no app delegate: no opinion, so the view controllers decide as they always did")

        // The proxy holds its delegate weakly, as UIKit does, so these stay alive here.
        let silent = RecordingDelegate()
        navigation.delegate = silent
        XCTAssertEqual(navigation.delegate?.responds(to: orientations), false,
            "an app delegate with no opinion leaves it that way")

        let opinionated = OrientationDelegate()
        navigation.delegate = opinionated
        XCTAssertEqual(navigation.delegate?.responds(to: orientations), true)
        XCTAssertEqual(navigation.delegate?.navigationControllerSupportedInterfaceOrientations?(navigation), .landscapeLeft,
            "and the answer is the app's")
        withExtendedLifetime((silent, opinionated)) {}
    }

    func testInstallingTwice_returnsTheProxyAlreadyThere() {
        makeRig(.stinsen)
        let existing = NavigationDelegateProxy.installed(on: navigation)
        let app = RecordingDelegate()
        navigation.delegate = app

        let again = NavigationDelegateProxy.install(on: navigation) {}

        XCTAssertTrue(again === existing, "a second proxy would take the first for the app's delegate")
        let stranger = screen("stranger")
        navigation.pushViewController(stranger, animated: false)
        settle(until: { app.didShowCount > 0 })
        XCTAssertEqual(app.didShowCount, 1, "heard once")
    }

    // MARK: - A sheet the coordinator did not open

    func testSheetOverARoute_popLast_closesOnlyTheSheet() {
        makeRig(.stinsen)
        var aFired = 0, bFired = 0
        let a = push(screen("a"), id: "a", onDismiss: { aFired += 1 })
        let b = push(screen("b"), id: "b", onDismiss: { bFired += 1 })
        let sheet = presentSheet(from: b)

        coordinator.popLast()
        settle(until: { sheet.presentingViewController == nil && !sheet.isBeingDismissed })

        XCTAssertNil(sheet.presentingViewController, "the sheet was the top screen, so it is what popLast closed")
        XCTAssertTrue(navigation.viewControllers.elementsEqual([rig.base, a, b], by: ===), "[\(titles)]")
        XCTAssertEqual(aFired, 0)
        XCTAssertEqual(bFired, 0, "b was never asked to close")
        XCTAssertEqual(coordinator.stack.value.map(\.route.name), ["a", "b"])
    }

    func testSheetOverARoute_popToRoot_closesTheSheetAndEveryRoute() {
        makeRig(.stinsen)
        var aFired = 0, bFired = 0
        push(screen("a"), id: "a", onDismiss: { aFired += 1 })
        let b = push(screen("b"), id: "b", onDismiss: { bFired += 1 })
        let sheet = presentSheet(from: b)

        coordinator.popToRoot()
        settle(until: {
            sheet.presentingViewController == nil
                && self.navigation.viewControllers.count == 1
                && self.navigation.transitionCoordinator == nil
        })

        XCTAssertNil(sheet.presentingViewController)
        XCTAssertTrue(navigation.viewControllers.elementsEqual([rig.base], by: ===), "[\(titles)]")
        XCTAssertEqual(aFired, 1)
        XCTAssertEqual(bFired, 1)
        XCTAssertTrue(coordinator.stack.value.isEmpty)
    }

    func testSheetOverARoute_currentRouteKeyIsUnknown_andTheRouteIsStillInTheStack() {
        makeRig(.stinsen)
        coordinator.route(to: \.detailView)
        settle(until: { self.navigation.viewControllers.count == 2 && self.navigation.transitionCoordinator == nil })
        let top = navigation.topViewController
        XCTAssertNotNil(top)

        _ = presentSheet(from: top ?? rig.base)

        XCTAssertNil(coordinator.stack.currentRouteKey)
        XCTAssertTrue(coordinator.stack.isInStack(\TestNavigationCoordinator.detailView))
    }

    // MARK: - A NavigationLink with no stack around it

    /// **A measurement.** `values.md` §3 says whether a stackless `NavigationLink` pushes
    /// onto the outer `UINavigationController` is a guess, and this is the first time it is
    /// asked. What it asserts is what holds either way — the coordinator stays consistent
    /// with whatever UIKit ended up holding — and what happened is printed and attached so
    /// the answer can be written down.
    func testStacklessNavigationLink_whatItDoesToTheOuterNavigationController_andTheCoordinatorStaysConsistent() {
        makeRig(.stinsen)
        let model = LinkModel()
        let host = UIHostingController(rootView: StacklessLinkScreen(model: model))
        host.title = "link"
        push(host, id: "link")
        let before = navigation.viewControllers.count

        model.isActive = true
        settle(until: { self.navigation.viewControllers.count > before }, timeout: 1.5)
        settle(until: { self.navigation.transitionCoordinator == nil })

        let pushed = navigation.viewControllers.count > before
        let observation = "stackless NavigationLink, isActive = true: pushed onto the outer UINavigationController = \(pushed); "
            + "navigation holds [\(titles)]; coordinator counts \(coordinator.stack.value.count) screen(s)"
        print("NAVIGATION_LINK_OBSERVATION \(observation)")
        XCTContext.runActivity(named: observation) { activity in
            activity.add(XCTAttachment(string: observation))
        }

        // Either way, the screen the link opened (if it opened one) is a place in the order,
        // and rewinding takes it with everything else.
        XCTAssertEqual(coordinator.stack.value.count, pushed ? 2 : 1)
        XCTAssertEqual(coordinator.stack.currentRouteKey == nil, pushed,
            "a screen nobody here opened is on top exactly when the link pushed one")

        coordinator.popToRoot()
        settle(until: { self.navigation.viewControllers.count == 1 && self.navigation.transitionCoordinator == nil })

        XCTAssertTrue(navigation.viewControllers.elementsEqual([rig.base], by: ===), "[\(titles)]")
        XCTAssertTrue(coordinator.stack.value.isEmpty)
    }

    // MARK: - Dismissing a modal screen from inside

    private func routeModalAndWaitForIt(onDismiss: @escaping () -> Void, content: some View) -> UIViewController? {
        coordinator.route(.modal, to: content, id: "modal", onDismiss: onDismiss)
        settle(until: {
            guard let modal = self.coordinator.stack.value.last?.viewController else { return false }
            return modal.presentingViewController != nil && modal.viewIfLoaded?.window != nil && !modal.isBeingPresented
        })
        let modal = coordinator.stack.value.last?.viewController
        XCTAssertNotNil(modal?.presentingViewController, "the modal never came up")
        return modal
    }

    /// A modal screen closed from the inside is a sheet-style closure: it is reported at
    /// the latest on the next navigation call (`values.md` §4, promise 7c), and sooner when
    /// the screen's own lifecycle signal lands after UIKit has let go of it. Which of the
    /// two happened is printed; what is asserted is that by the next call it was reported,
    /// and only once.
    private func assertClosedExactlyOnce(fired: () -> Int, after what: String, file: StaticString = #filePath, line: UInt = #line) {
        settle(until: { fired() > 0 }, timeout: 1.5)
        let immediately = fired()
        print("DISMISS_OBSERVATION \(what): onDismiss runs before any further call = \(immediately == 1)")

        coordinator.popToRoot()
        coordinator.host.reconcile()

        XCTAssertEqual(fired(), 1, "reported once, by the next call at the latest", file: file, line: line)
        XCTAssertTrue(coordinator.stack.value.isEmpty, file: file, line: line)
    }

    /// The same path as `@Environment(\.dismiss)` — the screen closes itself and nothing
    /// asks the coordinator — driven through UIKit.
    func testModalScreen_dismissedThroughUIKit_firesOnDismissOnce() {
        makeRig(.stinsen)
        var fired = 0
        guard let modal = routeModalAndWaitForIt(onDismiss: { fired += 1 }, content: Text("modal")) else { return }

        modal.presentingViewController?.dismiss(animated: false)
        assertClosedExactlyOnce(fired: { fired }, after: "UIKit dismiss")
    }

    /// The real thing. It differs from the UIKit test only in who calls `dismiss`: SwiftUI
    /// asks the hosting controller's presenter on the screen's behalf.
    func testModalScreen_dismissedThroughEnvironmentDismiss_firesOnDismissOnce() {
        makeRig(.stinsen)
        var fired = 0
        let handoff = DismissHandoff()
        guard let modal = routeModalAndWaitForIt(onDismiss: { fired += 1 }, content: DismissingScreen(handoff: handoff)) else { return }
        settle(until: { handoff.dismiss != nil })
        XCTAssertNotNil(handoff.dismiss, "the view never appeared, so there is no dismiss action to call")

        handoff.dismiss?()
        settle(until: { modal.presentingViewController == nil })
        XCTAssertNil(modal.presentingViewController, "SwiftUI closed the modal")
        assertClosedExactlyOnce(fired: { fired }, after: "environment dismiss")
    }
}
