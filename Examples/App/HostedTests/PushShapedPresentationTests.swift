//
//  PushShapedPresentationTests.swift
//  StinsenHostedTests
//
//  U1-D-hosted. The four tests of `Tests/StinsenTests/PushShapedPresentationTests.swift` that put
//  a modal up and wait for UIKit to finish it: a push goes into the navigation container the
//  frontmost screen holds, whether that is a modal's own or a child coordinator's shown modally.
//  A bare XCTest host never finishes a present transition, so they could not stand there; the
//  example app (TEST_HOST) can.
//
//  Moved, not rewritten: the original names and bodies, and the helpers they call. What differs
//  is the fixture: `HostFixture` here is `AppHostFixture`, a window on the app's scene. The
//  promise asked is in the original's header; `ScreenChainTests` asks the same rule without a window.
//
//  `TestChildCoordinator` is `Tests/StinsenTests/TestCoordinators.swift`, referenced.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

/// The one swap: the original's `HostFixture` builds a window with no scene.
private typealias HostFixture = AppHostFixture

@MainActor
final class PushShapedPresentationTests: XCTestCase {

    private var asserted: [String] = []
    private var originalHandler: ((String) -> Void)!
    private var hostedWindow: UIWindow?

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        asserted = []
        originalHandler = PresentationMisuse.assertHandler
        // `assertionFailure` ends the process, so DEBUG's half of a report goes to a recorder.
        PresentationMisuse.assertHandler = { [unowned self] message in self.asserted.append(message) }
    }

    override func tearDown() {
        hostedWindow?.isHidden = true
        hostedWindow = nil
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        originalHandler = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func tracked<T: NavigationCoordinatable>(_ coordinator: T) -> T {
        DeferredMisuseReportLifetime.register(coordinator.host)
        return coordinator
    }

    /// A plain screen that *holds* `navigation` — the shape a SwiftUI `NavigationView`
    /// takes from UIKit, and what a coordinator wrapped in one is when it is presented.
    ///
    /// Not the navigation controller presented as itself: a container turns appearance
    /// forwarding off, so the lifecycle probe on it is silent and the queue would wait for
    /// the watchdog instead of the screen's arrival.
    private func holder(of navigation: UINavigationController) -> UIViewController {
        let holder = UIViewController()
        holder.loadViewIfNeeded()
        holder.addChild(navigation)
        navigation.view.frame = holder.view.bounds
        navigation.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.view.addSubview(navigation.view)
        navigation.didMove(toParent: holder)
        return holder
    }

    /// Puts a screen inside a navigation controller of its own over the anchor, and waits
    /// until it is up and still.
    private func presentModalInsideNavigation(
        _ coordinator: PushCoordinator,
        _ fixture: HostFixture
    ) -> UINavigationController {
        let modalNavigation = UINavigationController(rootViewController: UIViewController())
        let modal = holder(of: modalNavigation)
        coordinator.route(.modal, to: modal)
        waitUntilStill(modal, fixture, coordinator.host)
        return modalNavigation
    }

    private func waitUntilStill(_ modal: UIViewController, _ fixture: HostFixture, _ host: NavigationHost) {
        fixture.awaitHostIdle(of: [host], "the modal is up and still", until: {
            fixture.base.presentedViewController === modal
                && !modal.isBeingPresented
                && modal.transitionCoordinator == nil
        }, timeout: 3)
        XCTAssertTrue(fixture.base.presentedViewController === modal, "precondition: the modal is up")
    }

    @discardableResult
    private func showInHostedWindow(_ viewController: UIViewController) -> UIWindow {
        let window = AppHostWindow.make()
        window.rootViewController = viewController
        window.makeKeyAndVisible()
        viewController.loadViewIfNeeded()
        window.layoutIfNeeded()
        hostedWindow = window
        return window
    }

    // MARK: - Moved tests

    /// A modal wrapped in a navigation controller of its own: the push goes there. This is
    /// the behaviour of the core before the target existed (the walk descends into the
    /// navigation controller a presented screen holds), pinned so the move to "the core
    /// decides" does not quietly change it.
    func testCustomPush_insideAModalWithItsOwnNavigation_goesToThatNavigation() {
        let coordinator = tracked(PushCoordinator())
        let fixture = HostFixture(coordinator: coordinator)
        let modalNavigation = presentModalInsideNavigation(coordinator, fixture)
        var received: UINavigationController?

        coordinator.route(
            AnyPresentationType(
                make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
                push: { navigation, viewController in
                    received = navigation
                    navigation.pushViewController(viewController, animated: false)
                },
                dismiss: { _ in }
            ),
            to: Text("inside the modal")
        )
        fixture.awaitHostIdle(of: [coordinator.host], "the push reaches the modal's own navigation", until: { modalNavigation.viewControllers.count == 2 }, timeout: 3)

        XCTAssertTrue(received === modalNavigation, "the modal's own navigation controller")
        XCTAssertEqual(modalNavigation.viewControllers.count, 2)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1,
                       "and not the one underneath it, which the modal covers")
    }

    func testBuiltInPush_insideAModalWithItsOwnNavigation_goesToThatNavigation() {
        let coordinator = tracked(PushCoordinator())
        let fixture = HostFixture(coordinator: coordinator)
        let modalNavigation = presentModalInsideNavigation(coordinator, fixture)

        coordinator.route(.push, to: Text("inside the modal"))
        fixture.awaitHostIdle(of: [coordinator.host], "the push reaches the modal's own navigation", until: { modalNavigation.viewControllers.count == 2 }, timeout: 3)

        XCTAssertEqual(modalNavigation.viewControllers.count, 2)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1)
    }

    /// Pins what happens today, not a promise. A child coordinator in a navigation
    /// controller of its own is shown modally, and then the *parent* pushes. The frontmost
    /// screen is the child's, so its navigation controller is the one the core picks: the
    /// parent's screen lands inside the child's flow, not on the parent's stack.
    ///
    /// Whether that is right is a policy question for later ("one anchor per coordinator"
    /// pulls the other way). What it is today is written down here so a change to the rule
    /// has to say so.
    func testParentPush_whileAChildCoordinatorIsShownModally_CurrentBehavior_goesIntoTheChildsNavigation() {
        let parent = PushCoordinator()
        let fixture = HostFixture(coordinator: parent)
        let child = TestChildCoordinator()
        let childNavigation = child.navigationController()
        let modal = holder(of: childNavigation)
        parent.route(.modal, to: modal)
        waitUntilStill(modal, fixture, parent.host)
        var received: UINavigationController?
        let pushed = UIViewController()

        parent.route(
            AnyPresentationType(
                make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
                push: { navigation, viewController in
                    received = navigation
                    navigation.pushViewController(viewController, animated: false)
                },
                dismiss: { _ in }
            ),
            to: pushed
        )
        fixture.awaitHostIdle(of: [parent.host], "the push reaches the child's navigation", until: { childNavigation.viewControllers.count == 2 }, timeout: 3)

        XCTAssertTrue(received === childNavigation, "the child's navigation controller")
        XCTAssertTrue(childNavigation.viewControllers.last === pushed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1,
                       "the parent's own navigation controller got nothing")
    }

    /// Same pin as the custom one, for the push people actually write.
    func testParentBuiltInPush_whileAChildCoordinatorIsShownModally_CurrentBehavior_goesIntoTheChildsNavigation() {
        let parent = PushCoordinator()
        let fixture = HostFixture(coordinator: parent)
        let child = TestChildCoordinator()
        let childNavigation = child.navigationController()
        let modal = holder(of: childNavigation)
        parent.route(.modal, to: modal)
        waitUntilStill(modal, fixture, parent.host)
        let pushed = UIViewController()

        parent.route(.push, to: pushed)
        fixture.awaitHostIdle(of: [parent.host], "the push reaches the child's navigation", until: { childNavigation.viewControllers.count == 2 }, timeout: 3)

        XCTAssertTrue(childNavigation.viewControllers.last === pushed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1,
                       "the parent's own navigation controller got nothing")
    }

    // MARK: - Customize navigation container

    func testCustomizeNavContainer_nonNavModalOnTop_pushFailsWithoutPushingUnderneath() {
        let coordinator = tracked(HostedCustomNavCoordinator())
        let hosting = UIHostingController(rootView: coordinator.view())
        showInHostedWindow(hosting)
        Await.awaitHostIdle(of: [coordinator.host], "the customize navigation controller is created and the host is bound", until: {
            coordinator.capturedNavigation != nil
                && coordinator.host.base != nil
                && coordinator.host.presentationContext() != nil
        }, timeout: 3)
        guard let customNav = coordinator.capturedNavigation else {
            return XCTFail("customize navigation controller was never created")
        }
        XCTAssertEqual(customNav.viewControllers.count, 1)

        coordinator.route(.modal, to: Text("plain modal"), id: "modal")
        Await.awaitHostIdle(of: [coordinator.host], "the plain modal is up and still", until: {
            guard let modal = coordinator.stack.value.last?.viewController else { return false }
            return modal.presentingViewController != nil
                && modal.viewIfLoaded?.window != nil
                && !modal.isBeingPresented
                && modal.transitionCoordinator == nil
                && coordinator.host.presentationContext() === modal
        }, timeout: 5)
        guard let modal = coordinator.stack.value.last?.viewController else {
            return XCTFail("precondition: the modal never came up")
        }
        XCTAssertNotNil(modal.presentingViewController)
        XCTAssertNil(modal.navigationController)
        XCTAssertNil(modal.containedNavigationController)

        var builtInDismissed = 0
        coordinator.route(.push, to: Text("built-in nowhere"), id: "built-in-nowhere", onDismiss: {
            builtInDismissed += 1
        })
        Await.awaitHostIdle(of: [coordinator.host], "the built-in push fails and is dismissed", until: { builtInDismissed == 1 && coordinator.failures.count == 1 }, timeout: 3)

        XCTAssertEqual(builtInDismissed, 1)
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer])
        XCTAssertEqual(asserted.count, 1)
        XCTAssertEqual(customNav.viewControllers.count, 1,
                       "the covered customize navigation controller must remain untouched")
        XCTAssertEqual(coordinator.stack.value.map(\.route.name), ["modal"])

        var pushCalls = 0
        var customDismissed = 0
        let customPush = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            push: { navigation, viewController in
                pushCalls += 1
                navigation.pushViewController(viewController, animated: false)
            },
            dismiss: { _ in }
        )
        coordinator.route(customPush, to: Text("custom nowhere"), id: "custom-nowhere", onDismiss: {
            customDismissed += 1
        })
        Await.awaitHostIdle(of: [coordinator.host], "the custom push fails and is dismissed", until: { customDismissed == 1 && coordinator.failures.count == 2 }, timeout: 3)

        // Inverted, no sentinel: the only route this host can take is another failing one, which would change the failure
        // counts and `asserted.count` the test asserts.
        Await.awaitNothingMoreObserved("the failed custom push calls its push closure, dismisses twice or fails a third time", for: 0.2) {
            pushCalls > 0 || customDismissed > 1 || coordinator.failures.count > 2
        }
        coordinator.host.reconcile()

        XCTAssertEqual(pushCalls, 0, "the push closure must not be called")
        XCTAssertEqual(customDismissed, 1, "onDismiss ran once")
        XCTAssertEqual(builtInDismissed, 1)
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer, .noNavigationContainer])
        XCTAssertEqual(asserted.count, 2)
        XCTAssertEqual(customNav.viewControllers.count, 1)
        XCTAssertEqual(coordinator.stack.value.map(\.route.name), ["modal"])
    }

    func testCustomizeNavContainer_navModalOnTop_pushGoesToModalNavigation() {
        let coordinator = tracked(HostedCustomNavCoordinator())
        let hosting = UIHostingController(rootView: coordinator.view())
        showInHostedWindow(hosting)
        Await.awaitHostIdle(of: [coordinator.host], "the customize navigation controller is created and the host is bound", until: {
            coordinator.capturedNavigation != nil
                && coordinator.host.base != nil
                && coordinator.host.presentationContext() != nil
        }, timeout: 3)
        guard let customNav = coordinator.capturedNavigation else {
            return XCTFail("customize navigation controller was never created")
        }
        XCTAssertEqual(customNav.viewControllers.count, 1)

        let modalNavigation = UINavigationController(rootViewController: UIViewController())
        let modal = holder(of: modalNavigation)
        coordinator.route(.modal, to: modal, id: "nav-modal")
        Await.awaitHostIdle(of: [coordinator.host], "the navigation modal is up and still", until: {
            modal.presentingViewController != nil
                && modalNavigation.viewControllers.first?.viewIfLoaded?.window != nil
                && !modal.isBeingPresented
                && modal.transitionCoordinator == nil
                && coordinator.host.presentationContext() === modalNavigation.viewControllers.first
        }, timeout: 5)
        XCTAssertNotNil(modal.presentingViewController, "precondition: the modal is up")

        coordinator.route(.push, to: Text("inside modal nav"), id: "modal-pushed")
        Await.awaitHostIdle(of: [coordinator.host], "the push reaches the modal's navigation", until: {
            modalNavigation.viewControllers.count == 2
                && modalNavigation.transitionCoordinator == nil
        }, timeout: 5)

        XCTAssertEqual(modalNavigation.viewControllers.count, 2)
        XCTAssertEqual(customNav.viewControllers.count, 1,
                       "the covered customize navigation controller must remain at count 1")
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "nothing was misused: \(asserted)")
    }

    func testCustomizeNavContainer_presentedAsModalRoot_dismissCoordinatorDismissesModal() {
        let presenter = UIViewController()
        presenter.view.backgroundColor = .systemBackground
        showInHostedWindow(presenter)
        Await.awaitObserved("the presenter is in the window", timeout: 3) { presenter.viewIfLoaded?.window != nil }

        let child = HostedCustomNavCoordinator()
        XCTAssertNil(child.stack.parent)
        let modalHosting = UIHostingController(rootView: child.view())

        presenter.present(modalHosting, animated: true)
        Await.awaitHostIdle(of: [child.host], "the child modal is up and has set up its customize navigation container", until: {
            presenter.presentedViewController === modalHosting
                && !modalHosting.isBeingPresented
                && modalHosting.transitionCoordinator == nil
                && modalHosting.viewIfLoaded?.window != nil
                && child.capturedNavigation != nil
                && child.host.base != nil
                && child.stack.parent != nil
        }, timeout: 5)

        guard let childNav = child.capturedNavigation,
              let childBase = child.host.base else {
            return XCTFail("child modal did not finish setting up its customize navigation container")
        }
        XCTAssertTrue(presenter.presentedViewController === modalHosting, "precondition: modal is presented")
        XCTAssertTrue(child.stack.parent is DismissProxy)
        XCTAssertTrue(childNav.viewControllers.first === childBase.navigationStackEntry)

        var completionCalled = false
        child.dismissCoordinator {
            completionCalled = true
        }
        Await.awaitHostIdle(of: [child.host], "the modal is dismissed and the completion has run", until: {
            presenter.presentedViewController == nil
                && modalHosting.presentingViewController == nil
                && !modalHosting.isBeingDismissed
                && completionCalled
        }, timeout: 5)

        XCTAssertNil(presenter.presentedViewController)
        XCTAssertNil(modalHosting.presentingViewController)
        XCTAssertTrue(completionCalled)
        XCTAssertTrue(asserted.isEmpty, "nothing was misused: \(asserted)")
    }

    func testCustomizeNavContainer_pushedInsideModalOuterNav_dismissCoordinatorDoesNotDismissOuterModal() {
        let presenter = UIViewController()
        presenter.view.backgroundColor = .systemBackground
        showInHostedWindow(presenter)
        Await.awaitObserved("the presenter is in the window", timeout: 3) { presenter.viewIfLoaded?.window != nil }

        let outerRoot = UIViewController()
        outerRoot.view.backgroundColor = .systemBackground
        let outerNav = UINavigationController(rootViewController: outerRoot)
        presenter.present(outerNav, animated: true)
        Await.awaitObserved("outerNav is presented and still", timeout: 5) {
            presenter.presentedViewController === outerNav
                && !outerNav.isBeingPresented
                && outerNav.transitionCoordinator == nil
                && outerRoot.viewIfLoaded?.window != nil
        }
        XCTAssertTrue(presenter.presentedViewController === outerNav, "precondition: outerNav is modally presented")

        let nested = HostedCustomNavCoordinator()
        XCTAssertNil(nested.stack.parent)
        let pushedHosting = UIHostingController(rootView: nested.view())

        outerNav.pushViewController(pushedHosting, animated: true)
        Await.awaitHostIdle(of: [nested.host], "the nested coordinator is pushed and has set up its customize navigation container", until: {
            outerNav.viewControllers.count == 2
                && outerNav.transitionCoordinator == nil
                && pushedHosting.viewIfLoaded?.window != nil
                && nested.capturedNavigation != nil
                && nested.host.base != nil
                && nested.stack.parent != nil
        }, timeout: 5)

        XCTAssertEqual(outerNav.viewControllers.count, 2)
        XCTAssertTrue(outerNav.topViewController === pushedHosting)
        XCTAssertTrue(nested.stack.parent is DismissProxy)

        var completionCalled = false
        nested.dismissCoordinator {
            completionCalled = true
        }
        Await.awaitHostIdle(of: [nested.host], "the nested coordinator's completion has run and the pop is over", until: {
            completionCalled
                && (presenter.presentedViewController == nil
                    || (outerNav.viewControllers.count == 1 && outerNav.transitionCoordinator == nil))
                && !outerNav.isBeingDismissed
        }, timeout: 5)
        // Inverted, no sentinel: `nested` has just closed itself and the outer modal has no coordinator of this test to route on.
        Await.awaitNothingMoreObserved("the outer modal is dismissed after the nested coordinator closed", for: 0.2) {
            presenter.presentedViewController !== outerNav
        }

        XCTAssertTrue(completionCalled)
        XCTAssertTrue(
            presenter.presentedViewController === outerNav,
            "dismissing a pushed customize-nav coordinator inside a modal outer navigation controller must not dismiss the outer modal"
        )
        XCTAssertEqual(outerNav.viewControllers.count, 1)
        XCTAssertTrue(outerNav.topViewController === outerRoot)
        XCTAssertTrue(asserted.isEmpty, "nothing was misused: \(asserted)")
    }

    @available(iOS 16.0, *)
    func testParentless_sheetInsideNavigationStack_dismisses() {
        let state = ParentlessSheetState()
        let coordinator = ParentlessExperimentCoordinator()
        showInHostedWindow(UIHostingController(rootView: ParentlessNavigationSheetHarness(
            state: state, coordinator: coordinator
        )))
        state.outer = true
        Await.awaitObserved("the coordinator has its DismissProxy", timeout: 3) { coordinator.stack.parent is DismissProxy }

        XCTAssertTrue(coordinator.stack.parent is DismissProxy)
        coordinator.dismissCoordinator()
        Await.awaitObserved("the sheet closes", timeout: 5) { !state.outer }
        XCTAssertFalse(state.outer, "the sheet inside NavigationStack must close")
    }

    func testParentless_sheetInsideSheet_dismissesInnerOnly() {
        let state = ParentlessSheetState()
        let coordinator = ParentlessExperimentCoordinator()
        showInHostedWindow(UIHostingController(rootView: ParentlessNestedSheetHarness(
            state: state, coordinator: coordinator
        )))
        state.outer = true
        Await.awaitObserved("the coordinator has its DismissProxy", timeout: 3) { coordinator.stack.parent is DismissProxy }

        XCTAssertTrue(coordinator.stack.parent is DismissProxy)
        coordinator.dismissCoordinator()
        Await.awaitObserved("the inner sheet closes", timeout: 5) { !state.inner }
        XCTAssertFalse(state.inner, "the inner sheet must close")
        XCTAssertTrue(state.outer, "outer sheet must remain")
    }

    func testParentless_embeddedInUIKitModal_doesNotCloseOuterModal() {
        let presenter = UIViewController()
        showInHostedWindow(presenter)
        let coordinator = ParentlessExperimentCoordinator()
        let outer = UIHostingController(rootView: VStack {
            Text("unrelated")
            coordinator.view()
        })
        presenter.present(outer, animated: false)
        Await.awaitObserved("the coordinator has its DismissProxy", timeout: 3) { coordinator.stack.parent is DismissProxy }

        XCTExpectFailure("U1 원본부터 · 2.1.1은 같은 호출이 parent! 크래시 · 소유 경계 표지가 생기면 걷어냄(U3 lib 정리 또는 공개 API 결정)")
        var completionCount = 0
        Await.awaitCallback("the embedded coordinator's dismissal completes", timeout: 5) { fulfill in
            coordinator.dismissCoordinator {
                completionCount += 1
                fulfill()
            }
        }
        XCTAssertEqual(completionCount, 1)
        XCTAssertTrue(presenter.presentedViewController === outer,
                      "an embedded coordinator must not close its containing modal")
    }

    func testParentless_soleRootInUIKitModal_closesOwnModal() {
        let presenter = UIViewController()
        showInHostedWindow(presenter)
        let coordinator = ParentlessExperimentCoordinator()
        let own = UIHostingController(rootView: coordinator.view())
        presenter.present(own, animated: false)
        Await.awaitObserved("the coordinator has its DismissProxy", timeout: 3) { coordinator.stack.parent is DismissProxy }

        var completionCount = 0
        coordinator.dismissCoordinator { completionCount += 1 }
        Await.awaitObserved("the sole-root coordinator's modal is gone", timeout: 5) { presenter.presentedViewController == nil }
        XCTAssertEqual(completionCount, 1)
        XCTAssertNil(presenter.presentedViewController,
                     "a sole-root coordinator must close its own UIKit modal")
    }

    func testParentless_externalUIKitDismiss_releasesCoordinator() {
        weak var weakCoordinator: ParentlessExperimentCoordinator?
        weak var weakScreen: UIViewController?
        let window = AppHostWindow.make()
        let presenter = UIViewController()
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        presenter.loadViewIfNeeded()
        autoreleasepool {
            let coordinator = ParentlessExperimentCoordinator()
            let screen = UIHostingController(rootView: coordinator.view())
            weakCoordinator = coordinator
            weakScreen = screen
            presenter.present(screen, animated: false)
            Await.awaitObserved("the coordinator has its DismissProxy", timeout: 3) { coordinator.stack.parent is DismissProxy }
            XCTAssertTrue(coordinator.stack.parent is DismissProxy)
            Await.awaitCallback("the screen is dismissed", timeout: 3) { fulfill in
                presenter.dismiss(animated: false) { fulfill() }
            }
            XCTAssertNil(presenter.presentedViewController)
        }
        Await.awaitObserved("the screen and the coordinator are released", timeout: 0.5) { weakScreen == nil && weakCoordinator == nil }

        print("UV1_WEAK UIKit screenReleased=\(weakScreen == nil) coordinatorReleased=\(weakCoordinator == nil)")
        XCTAssertNil(weakScreen, "UIKit dismissal must release the hosting controller")
        XCTAssertNil(weakCoordinator, "UIKit dismissal must release the parentless coordinator")
        window.isHidden = true
        window.rootViewController = nil
    }

    func testParentless_externalUIKitDismiss_plainHostingControlReleasesScreen() {
        weak var weakScreen: UIViewController?
        let window = AppHostWindow.make()
        let presenter = UIViewController()
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        presenter.loadViewIfNeeded()
        autoreleasepool {
            let screen = UIHostingController(rootView: Text("x"))
            weakScreen = screen
            Await.awaitCallback("the screen is presented", timeout: 3) { fulfill in
                presenter.present(screen, animated: false) { fulfill() }
            }
            Await.awaitCallback("the screen is dismissed", timeout: 3) { fulfill in
                presenter.dismiss(animated: false) { fulfill() }
            }
        }
        Await.awaitObserved("the screen is released", timeout: 0.5) { weakScreen == nil }
        print("UV1_WEAK plainHosting screenReleased=\(weakScreen == nil)")
        XCTAssertNil(weakScreen, "the plain hosting controller must release after UIKit dismissal")
        window.isHidden = true
        window.rootViewController = nil
    }

    func testParentless_beforeProxy_viewControllerModal_closesOnlyItsPresenter() {
        let presenter = UIViewController()
        showInHostedWindow(presenter)
        let coordinator = ParentlessNativeHostedCoordinator()
        let screen = coordinator.viewController()
        Await.awaitCallback("the screen is presented", timeout: 3) { fulfill in
            presenter.present(screen, animated: false) { fulfill() }
        }
        XCTAssertNil(coordinator.stack.parent)
        var completed = false
        coordinator.dismissCoordinator { completed = true }
        Await.awaitHostIdle(of: [coordinator.host], "the coordinator's modal is dismissed and the completion has run", until: { presenter.presentedViewController == nil && completed }, timeout: 5)
        XCTAssertNil(presenter.presentedViewController)
        XCTAssertTrue(completed)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    func testParentless_beforeOnAppear_swiftUIRootDismissesItsOwnModal() {
        let presenter = UIViewController()
        showInHostedWindow(presenter)
        let coordinator = ParentlessExperimentCoordinator()
        let screen = UIHostingController(rootView: coordinator.view())
        // Model the interval after the owning UIKit host is known but before SwiftUI
        // attaches its DismissProxy. UIKit presentation may otherwise run onAppear
        // synchronously before the test gets a chance to call dismissCoordinator.
        coordinator.host.bind(base: screen)
        presenter.present(screen, animated: true)
        let parentWasNilAtRequest = coordinator.stack.parent == nil
        coordinator.dismissCoordinator()
        Await.awaitHostIdle(of: [coordinator.host], "the root's own modal is dismissed", until: { presenter.presentedViewController == nil }, timeout: 5)
        XCTAssertTrue(parentWasNilAtRequest)
        XCTAssertNil(presenter.presentedViewController)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    func testParentless_beforeProxy_pushedViewController_popsOwnEntryButKeepsOuterModal() {
        let presenter = UIViewController()
        showInHostedWindow(presenter)
        let outerRoot = UIViewController()
        let outerNav = UINavigationController(rootViewController: outerRoot)
        Await.awaitCallback("outerNav is presented", timeout: 3) { fulfill in
            presenter.present(outerNav, animated: false) { fulfill() }
        }
        let coordinator = ParentlessNativeHostedCoordinator()
        let screen = coordinator.viewController()
        outerNav.pushViewController(screen, animated: false)
        XCTAssertNil(coordinator.stack.parent)
        XCTAssertTrue(outerNav.topViewController === screen)
        coordinator.dismissCoordinator()
        Await.awaitHostIdle(of: [coordinator.host], "the pushed entry is popped", until: { outerNav.viewControllers.count == 1 }, timeout: 3)
        XCTAssertTrue(presenter.presentedViewController === outerNav)
        XCTAssertTrue(outerNav.topViewController === outerRoot)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    func testParentless_proxyAttached_usesItsOwnModalBoundary() {
        let presenter = UIViewController()
        showInHostedWindow(presenter)
        let coordinator = ParentlessNativeHostedCoordinator()
        let screen = coordinator.viewController()
        Await.awaitCallback("the screen is presented", timeout: 3) { fulfill in
            presenter.present(screen, animated: false) { fulfill() }
        }
        let proxy = DismissProxy()
        proxy.host = coordinator.host
        coordinator.stack.parent = proxy
        var completed = false
        coordinator.dismissCoordinator { completed = true }
        Await.awaitHostIdle(of: [coordinator.host], "the coordinator's modal is dismissed and the completion has run", until: { presenter.presentedViewController == nil && completed }, timeout: 5)
        XCTAssertNil(presenter.presentedViewController)
        XCTAssertTrue(completed)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    func testParentless_noPresentedScreen_reportsFailureInReleaseObserverToo() {
        let previousObserver = PresentationMisuse.observer
        var observed: [String] = []
        PresentationMisuse.observer = { observed.append($0) }
        defer { PresentationMisuse.observer = previousObserver }
        let coordinator = ParentlessNativeHostedCoordinator()
        coordinator.dismissCoordinator()
        XCTAssertEqual(asserted.count, 1)
        XCTAssertEqual(observed.count, 1)
        XCTAssertTrue(observed[0].contains("no presenting view controller"))
    }

    // MARK: - The default dismiss of a 2.x `UIKitPresentation(make:present:)`

    // `UIKitPresentation(make:present:)` with no `dismiss:` takes the library's default dismiss.
    // 2.1.1 (`Sources/PresentationType/UIKitPresentation.swift:33-48`) popped only when the
    // navigation controller held MORE THAN TWO screens (`count > 2`); 3.0
    // (`ClosurePresentation.defaultDismiss`) pops when it holds more than one (`count > 1`).
    // `count` is read while the screen being closed is still in `viewControllers`, in both.
    //
    // So with the navigation controller holding [root, this screen] (depth 1) the two differ,
    // and only there. 2.1.1 fell through to `viewController.dismiss(animated:)`, which UIKit hands
    // up to whatever presented the navigation controller:
    //   - navigation controller is the app's root, nothing presented it: nothing happened;
    //   - navigation controller is itself a modal: the WHOLE modal closed.
    // 3.0 pops the screen in both. Depth 2 and deeper pop in both versions.
    //
    // The tests pin 3.0. Where 2.1.1 differs the name says so. `popLast` is the close path: it
    // reaches the closure through the host's teardown, which is where a non-built-in presentation's
    // `dismiss` is called.

    /// A 2.x-shaped presentation: `make` and `present` only. It pushes onto `navigation`, so where
    /// the push lands is not what these tests ask. No `dismiss:`, which is the point.
    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    private func legacyPush(onto navigation: UINavigationController) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in UIHostingController(rootView: content) },
            present: { _, viewController in
                navigation.pushViewController(viewController, animated: false)
            }
        ))
    }

    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    private func pushLegacyScreens(
        _ count: Int,
        onto navigation: UINavigationController,
        by coordinator: PushCoordinator,
        _ fixture: HostFixture
    ) {
        let first = navigation.viewControllers.count
        for index in 0..<count {
            coordinator.route(legacyPush(onto: navigation), to: Text("legacy \(index + 1)"))
            fixture.awaitHostIdle(of: [coordinator.host], "legacy screen \(index + 1) is pushed", until: {
                navigation.viewControllers.count == first + index + 1
            }, timeout: 3)
        }
        XCTAssertEqual(navigation.viewControllers.count, first + count, "precondition: the screens are pushed")
    }

    /// Depth 1 on the app's own navigation controller. 2.1.1: `count == 2`, not `> 2`, so it fell
    /// to `dismiss(animated:)` on a pushed screen nothing presented, which does nothing: the
    /// screen stayed. 3.0 pops it.
    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testLegacyPresentWithoutDismiss_depthOne_onTheRootNavigation_Differs21_popsTheScreen() {
        let coordinator = tracked(PushCoordinator())
        let fixture = HostFixture(coordinator: coordinator)
        pushLegacyScreens(1, onto: fixture.navigation, by: coordinator, fixture)
        let root = fixture.navigation.viewControllers[0]

        coordinator.popLast()
        fixture.awaitHostIdle(of: [coordinator.host], "the screen is popped", until: {
            fixture.navigation.viewControllers.count == 1 && fixture.navigation.transitionCoordinator == nil
        }, timeout: 3)

        XCTAssertEqual(fixture.navigation.viewControllers.count, 1, "2.1.1 left it there")
        XCTAssertTrue(fixture.navigation.viewControllers.first === root)
        XCTAssertNil(fixture.base.presentedViewController)
    }

    /// Depth 2 on the app's own navigation controller. `count == 3`: both versions pop one screen.
    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testLegacyPresentWithoutDismiss_depthTwo_onTheRootNavigation_Same21_popsOneScreen() {
        let coordinator = tracked(PushCoordinator())
        let fixture = HostFixture(coordinator: coordinator)
        pushLegacyScreens(2, onto: fixture.navigation, by: coordinator, fixture)
        let firstScreen = fixture.navigation.viewControllers[1]

        coordinator.popLast()
        fixture.awaitHostIdle(of: [coordinator.host], "the top screen is popped", until: {
            fixture.navigation.viewControllers.count == 2 && fixture.navigation.transitionCoordinator == nil
        }, timeout: 3)

        XCTAssertEqual(fixture.navigation.viewControllers.count, 2)
        XCTAssertTrue(fixture.navigation.viewControllers.last === firstScreen)
    }

    /// Depth 1 on a navigation controller that is itself a modal. 2.1.1: `dismiss(animated:)` on
    /// the pushed screen reached the presenting side and closed the whole modal, root and all.
    /// 3.0 pops the screen and leaves the modal up on its root.
    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testLegacyPresentWithoutDismiss_depthOne_onAModalNavigation_Differs21_popsAndKeepsTheModal() {
        let coordinator = tracked(PushCoordinator())
        let fixture = HostFixture(coordinator: coordinator)
        let modalNavigation = presentModalInsideNavigation(coordinator, fixture)
        let modal = fixture.base.presentedViewController
        let modalRoot = modalNavigation.viewControllers[0]
        pushLegacyScreens(1, onto: modalNavigation, by: coordinator, fixture)

        coordinator.popLast()
        fixture.awaitHostIdle(of: [coordinator.host], "the screen is popped", until: {
            modalNavigation.viewControllers.count == 1 && modalNavigation.transitionCoordinator == nil
        }, timeout: 3)

        XCTAssertEqual(modalNavigation.viewControllers.count, 1)
        XCTAssertTrue(modalNavigation.viewControllers.first === modalRoot)
        XCTAssertTrue(fixture.base.presentedViewController === modal, "2.1.1 closed the whole modal here")
        XCTAssertFalse(modal?.isBeingDismissed ?? true, "and it is not on its way out either")
    }

    /// Depth 2 on a modal navigation controller: both versions pop one screen and keep the modal.
    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testLegacyPresentWithoutDismiss_depthTwo_onAModalNavigation_Same21_popsOneScreenAndKeepsTheModal() {
        let coordinator = tracked(PushCoordinator())
        let fixture = HostFixture(coordinator: coordinator)
        let modalNavigation = presentModalInsideNavigation(coordinator, fixture)
        let modal = fixture.base.presentedViewController
        pushLegacyScreens(2, onto: modalNavigation, by: coordinator, fixture)
        let firstScreen = modalNavigation.viewControllers[1]

        coordinator.popLast()
        fixture.awaitHostIdle(of: [coordinator.host], "the top screen is popped", until: {
            modalNavigation.viewControllers.count == 2 && modalNavigation.transitionCoordinator == nil
        }, timeout: 3)

        XCTAssertEqual(modalNavigation.viewControllers.count, 2)
        XCTAssertTrue(modalNavigation.viewControllers.last === firstScreen)
        XCTAssertTrue(fixture.base.presentedViewController === modal)
        XCTAssertFalse(modal?.isBeingDismissed ?? true)
    }

}

// MARK: - Test Helpers

private struct HostedCustomNavContainerView<RootView: View>: UIViewControllerRepresentable {
    let rootView: RootView
    let onCreate: (UINavigationController) -> Void

    init(
        rootView: RootView,
        onCreate: @escaping (UINavigationController) -> Void = { _ in }
    ) {
        self.rootView = rootView
        self.onCreate = onCreate
    }

    func makeUIViewController(context: Context) -> UINavigationController {
        let rootController = UIHostingController(rootView: rootView)
        let navigation = UINavigationController(rootViewController: rootController)
        onCreate(navigation)
        return navigation
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {
        (uiViewController.viewControllers.first as? UIHostingController<RootView>)?.rootView = rootView
    }
}

@MainActor
private final class HostedCustomNavCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<HostedCustomNavCoordinator>(initial: \.main)

    @Root var main = makeMain

    weak var capturedNavigation: UINavigationController?
    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    @ViewBuilder func makeMain() -> some View {
        Text("Main")
    }

    @ViewBuilder func customize(_ view: AnyView) -> some View {
        HostedCustomNavContainerView(rootView: view) { [weak self] nav in
            self?.capturedNavigation = nav
        }
    }
}

@MainActor
private final class PushCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<PushCoordinator>(initial: \.main)

    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View {
        Text("Main")
    }
}

@MainActor
private final class ParentlessSheetState: ObservableObject {
    @Published var outer = false
    @Published var inner = false
    var outerBinding: Binding<Bool> { Binding(get: { self.outer }, set: { self.outer = $0 }) }
    var innerBinding: Binding<Bool> { Binding(get: { self.inner }, set: { self.inner = $0 }) }
}

@available(iOS 16.0, *)
private struct ParentlessNavigationSheetHarness: View {
    @ObservedObject var state: ParentlessSheetState
    let coordinator: ParentlessExperimentCoordinator
    var body: some View {
        NavigationStack {
            Text("root").sheet(isPresented: state.outerBinding) { coordinator.view() }
        }
    }
}

private struct ParentlessNestedSheetHarness: View {
    @ObservedObject var state: ParentlessSheetState
    let coordinator: ParentlessExperimentCoordinator
    var body: some View {
        Text("root").sheet(isPresented: state.outerBinding) {
            Text("outer").onAppear { state.inner = true }
                .sheet(isPresented: state.innerBinding) { coordinator.view() }
        }
    }
}

@MainActor
private final class ParentlessExperimentCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<ParentlessExperimentCoordinator>(initial: \.main)
    @Root var main = makeMain
    func makeMain() -> some View { Text("coordinator") }
}

@MainActor
private final class ParentlessNativeHostedCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<ParentlessNativeHostedCoordinator>(initial: \.main)
    let rootController = UIViewController()
    @Root var main = makeMain
    func makeMain() -> UIViewController { rootController }
}

// MARK: - The built-in modal lets go of its screen

/// `Tests/StinsenTests/PresentationReleaseTests` asks every presentation shape whether it keeps
/// anything alive once its screen is closed or its parent is let go. The built-in `.modal` is
/// the one it cannot ask: a bare XCTest host never finishes a present transition, so it is
/// asked here, in a real window, after UIKit has finished both the present and the dismiss.
@MainActor
final class BuiltInModalReleaseHostedTests: XCTestCase {

    private func assertReleased(closing: Bool, file: StaticString = #filePath, line: UInt = #line) {
        weak var weakParent: TestNavigationCoordinator?
        weak var weakChild: TestChildCoordinator?
        weak var weakScreen: UIViewController?

        autoreleasepool {
            let parent = TestNavigationCoordinator()
            weakParent = parent
            let fixture = AppHostFixture(coordinator: parent)

            let child = parent.route(.modal, to: TestChildCoordinator())
            weakChild = child

            var screen: UIViewController?
            fixture.awaitHostIdle(of: [parent.host], "the modal is up", until: {
                screen = fixture.base.presentedViewController
                guard let presented = screen else { return false }
                return !presented.isBeingPresented && presented.viewIfLoaded?.window != nil
            }, timeout: 5)
            XCTAssertNotNil(screen, "the modal never arrived, so there is nothing to release", file: file, line: line)
            weakScreen = screen
            screen = nil

            if closing {
                parent.popLast()
                fixture.awaitHostIdle(of: [parent.host], "the modal is taken back", until: { fixture.base.presentedViewController == nil }, timeout: 5)
                XCTAssertNil(fixture.base.presentedViewController,
                             "the modal was not taken back", file: file, line: line)
            }
        }

        Await.awaitObserved("the parent, the child and the screen are released", timeout: 5) {
            weakParent == nil && weakChild == nil && weakScreen == nil
        }

        XCTAssertNil(weakChild, "the child coordinator is still alive", file: file, line: line)
        XCTAssertNil(weakScreen, "the screen UIKit showed is still alive", file: file, line: line)
        XCTAssertNil(weakParent, "the parent coordinator is still alive", file: file, line: line)
    }

    func testBuiltInModal_closed_releasesEverything() {
        assertReleased(closing: true)
    }

    func testBuiltInModal_parentReleased_releasesEverything() {
        assertReleased(closing: false)
    }
}
