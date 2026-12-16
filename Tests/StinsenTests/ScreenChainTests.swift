//
//  ScreenChainTests.swift
//  StinsenTests
//
//  `ScreenChain` is what later decisions read the hierarchy through — is this screen
//  still alive, where do we present from, what does unwinding have to close — so it
//  inherits whatever this gets wrong.
//
//  These run without a window: pushing into a `UINavigationController` and adding
//  children are synchronous and do not need one. Presentation does, and is covered by
//  the UI tests instead.
//

import XCTest
import UIKit
@testable import Stinsen

@MainActor
final class ScreenChainTests: XCTestCase {

    private func vc(_ label: String) -> UIViewController {
        let controller = UIViewController()
        controller.title = label
        return controller
    }

    /// A navigation controller with its root, view loaded.
    ///
    /// Loading the view is load-bearing: without it `UINavigationController` does not
    /// wire up containment, so `navigationController` stays nil on pushed children and
    /// every assertion here silently tests nothing.
    private func navigationStack() -> (nav: UINavigationController, root: UIViewController) {
        let root = vc("root")
        let nav = UINavigationController(rootViewController: root)
        _ = nav.view
        return (nav, root)
    }

    /// A screen that *holds* a navigation controller rather than sitting in one — what
    /// hosting a SwiftUI `NavigationView` produces.
    private func hostContaining(_ contained: UIViewController, label: String) -> UIViewController {
        let host = vc(label)
        _ = host.view
        host.addChild(contained)
        host.view.addSubview(contained.view)
        contained.didMove(toParent: host)
        return host
    }

    // MARK: - Pushes

    func testWalk_withNothingAbove_isEmpty() {
        let (_, root) = navigationStack()

        XCTAssertTrue(ScreenChain.walk(from: root).isEmpty)
    }

    func testWalk_returnsPushedScreensInOrder() {
        let (nav, root) = navigationStack()
        let a = vc("a"), b = vc("b")
        nav.pushViewController(a, animated: false)
        nav.pushViewController(b, animated: false)

        XCTAssertEqual(ScreenChain.walk(from: root).map { $0.title }, ["a", "b"])
    }

    func testWalk_startingMidStack_onlyReturnsScreensAbove() {
        let (nav, _) = navigationStack()
        let a = vc("a"), b = vc("b")
        nav.pushViewController(a, animated: false)
        nav.pushViewController(b, animated: false)

        XCTAssertEqual(ScreenChain.walk(from: a).map { $0.title }, ["b"],
                       "walking from a must not report a itself or anything below it")
    }

    /// The view controller a coordinator holds is often nested inside the one the
    /// navigation controller actually knows about.
    func testWalk_fromNestedChild_resolvesItsStackEntry() {
        let (nav, _) = navigationStack()
        let a = vc("a")
        nav.pushViewController(a, animated: false)

        let nested = vc("nested")
        a.addChild(nested)
        a.view.addSubview(nested.view)
        nested.didMove(toParent: a)

        XCTAssertEqual(nested.navigationStackEntry, a,
                       "a nested child's stack entry is the ancestor the nav controller holds")
        XCTAssertTrue(ScreenChain.walk(from: nested).isEmpty,
                      "nothing is pushed above a, so nothing is above the child either")
    }

    func testWalk_neverIncludesTheContainerItself() {
        let (nav, root) = navigationStack()
        nav.pushViewController(vc("a"), animated: false)

        let walked = ScreenChain.walk(from: root)
        XCTAssertFalse(walked.contains { $0 is UINavigationController },
                       "containers hold screens, they are not screens")
    }

    func testWalk_hasNoDuplicates() {
        let (nav, root) = navigationStack()
        nav.pushViewController(vc("a"), animated: false)
        nav.pushViewController(vc("b"), animated: false)

        let walked = ScreenChain.walk(from: root)
        let unique = Set(walked.map(ObjectIdentifier.init))
        XCTAssertEqual(walked.count, unique.count,
                       "duplicates would make record matching consume the wrong entry")
    }

    // MARK: - Attachment

    func testIsAttached_freshViewControllerIsNotAttached() {
        XCTAssertFalse(vc("loose").isAttachedToHierarchy)
    }

    func testIsAttached_pushedViewControllerIsAttached() {
        let (nav, _) = navigationStack()
        let a = vc("a")
        nav.pushViewController(a, animated: false)

        XCTAssertTrue(a.isAttachedToHierarchy)
    }

    func testIsAttached_poppedViewControllerIsNotAttached() {
        let (nav, _) = navigationStack()
        let a = vc("a")
        nav.pushViewController(a, animated: false)
        nav.popViewController(animated: false)

        XCTAssertFalse(a.isAttachedToHierarchy,
                       "a popped screen is gone, and liveness must say so")
    }

    func testIsAttached_childViewControllerIsAttached() {
        let host = vc("host")
        let child = vc("child")
        host.addChild(child)
        host.view.addSubview(child.view)
        child.didMove(toParent: host)

        XCTAssertTrue(child.isAttachedToHierarchy,
                      "custom presentations may attach by containment rather than pushing")
    }

    /// Liveness must not have side effects — it is read from places that must not
    /// mutate anything, including SwiftUI view bodies.
    func testIsAttached_doesNotLoadTheView() {
        let controller = vc("lazy")
        XCTAssertNil(controller.viewIfLoaded, "precondition: view not loaded yet")

        _ = controller.isAttachedToHierarchy

        XCTAssertNil(controller.viewIfLoaded,
                     "checking liveness must not load the view and run viewDidLoad")
    }

    // MARK: - Navigation controllers held inside a screen

    /// Presenting a coordinator wrapped in a `NavigationView` and then pushing.
    ///
    /// From UIKit's side the presented thing is a hosting controller with the
    /// `UINavigationController` as its *child*, so `navigationController` is nil on it
    /// and everything inside is invisible from above. A chain that stopped there would
    /// hand the next push a context with no navigation controller, and UIKit would do
    /// nothing at all — silently.
    func testWalk_descendsIntoANavigationControllerHeldByAScreen() {
        let (outerNav, root) = navigationStack()
        let (innerNav, innerRoot) = navigationStack()
        innerRoot.title = "modal-root"
        let host = hostContaining(innerNav, label: "modal")
        outerNav.pushViewController(host, animated: false)

        XCTAssertEqual(ScreenChain.walk(from: root).map { $0.title },
                       ["modal", "modal-root"],
                       "the screens inside the held navigation controller must be reachable")
    }

    func testWalk_includesScreensPushedInsideAHeldNavigationController() {
        let (outerNav, root) = navigationStack()
        let (innerNav, innerRoot) = navigationStack()
        innerRoot.title = "modal-root"
        let host = hostContaining(innerNav, label: "modal")
        outerNav.pushViewController(host, animated: false)
        let deep = vc("deep")
        innerNav.pushViewController(deep, animated: false)

        XCTAssertEqual(ScreenChain.walk(from: root).map { $0.title },
                       ["modal", "modal-root", "deep"])
    }

    /// A screen that sits in a navigation controller is not also searched for one it
    /// holds — otherwise a coordinator inside a `NavigationView` would rediscover its
    /// own navigation controller and report its siblings twice.
    func testWalk_prefersTheNavigationControllerAScreenSitsIn() {
        let (nav, root) = navigationStack()
        let a = vc("a")
        nav.pushViewController(a, animated: false)

        XCTAssertEqual(ScreenChain.walk(from: root).map { $0.title }, ["a"])
    }

    // MARK: - Containers with more than one child

    /// A screen holding a tab bar controller, with a tab other than the first selected.
    ///
    /// The search for a held navigation controller was breadth-first over `children`, and
    /// a tab bar controller's `children` are all of its tabs — so it answered with the
    /// first tab's stack no matter which tab the user was looking at. Everything
    /// downstream inherits that: the chain reports screens that are not on screen, and
    /// the next push goes onto the hidden tab's stack, where it is neither visible nor
    /// reachable by going back.
    func testWalk_descendsIntoTheSelectedTabRatherThanTheFirst() {
        let (firstTabNav, firstTabRoot) = navigationStack()
        firstTabRoot.title = "tab-0-root"
        let (secondTabNav, secondTabRoot) = navigationStack()
        secondTabRoot.title = "tab-1-root"

        let tabs = UITabBarController()
        tabs.viewControllers = [firstTabNav, secondTabNav]
        tabs.selectedIndex = 1
        _ = tabs.view

        let (outerNav, root) = navigationStack()
        let host = hostContaining(tabs, label: "tabs")
        outerNav.pushViewController(host, animated: false)

        XCTAssertEqual(ScreenChain.walk(from: root).map { $0.title },
                       ["tabs", "tab-1-root"],
                       "the selected tab's stack, not the first tab's")
    }

    /// And a push into the selected tab is found, since that is where the next one goes.
    func testWalk_includesScreensPushedInsideTheSelectedTab() {
        let (firstTabNav, _) = navigationStack()
        let (secondTabNav, secondTabRoot) = navigationStack()
        secondTabRoot.title = "tab-1-root"
        let deep = vc("deep")
        secondTabNav.pushViewController(deep, animated: false)

        let tabs = UITabBarController()
        tabs.viewControllers = [firstTabNav, secondTabNav]
        tabs.selectedIndex = 1
        _ = tabs.view

        let (outerNav, root) = navigationStack()
        let host = hostContaining(tabs, label: "tabs")
        outerNav.pushViewController(host, animated: false)

        XCTAssertEqual(ScreenChain.walk(from: root).map { $0.title },
                       ["tabs", "tab-1-root", "deep"])
    }

    // MARK: - Where a push goes

    func testNavigationContainer_ofAScreenSittingInOne_isThatOne() {
        let (nav, root) = navigationStack()
        let a = vc("a")
        nav.pushViewController(a, animated: false)

        XCTAssertTrue(ScreenChain.navigationContainer(for: a) === nav)
        XCTAssertTrue(ScreenChain.navigationContainer(for: root) === nav)
    }

    /// The `NavigationView` shape. The walk reports the screens inside the hosting
    /// controller, so the frontmost one sits in the held navigation controller.
    func testNavigationContainer_ofTheFrontmostScreenInsideAHeldOne_isTheHeldOne() {
        let (outerNav, root) = navigationStack()
        let (innerNav, innerRoot) = navigationStack()
        let host = hostContaining(innerNav, label: "modal")
        outerNav.pushViewController(host, animated: false)

        let frontmost = ScreenChain.walk(from: root).last
        XCTAssertTrue(frontmost === innerRoot)
        XCTAssertTrue(ScreenChain.navigationContainer(for: innerRoot) === innerNav)
    }

    /// A hosting controller that sits in nothing and holds a navigation controller, asked
    /// directly: it finds the one it holds.
    func testNavigationContainer_ofAScreenHoldingOne_isTheHeldOne() {
        let (innerNav, _) = navigationStack()
        let host = hostContaining(innerNav, label: "modal")

        XCTAssertNil(host.navigationController, "precondition: it sits in nothing")
        XCTAssertTrue(ScreenChain.navigationContainer(for: host) === innerNav)
    }

    /// Sitting in one wins over holding one, as it does in `walk(from:)`.
    func testNavigationContainer_prefersTheOneTheScreenSitsIn() {
        let (outerNav, _) = navigationStack()
        let (innerNav, _) = navigationStack()
        let host = hostContaining(innerNav, label: "both")
        outerNav.pushViewController(host, animated: false)

        XCTAssertTrue(ScreenChain.navigationContainer(for: host) === outerNav)
    }

    /// No navigation controller anywhere around it: nothing to push onto, and no looking
    /// further for one.
    func testNavigationContainer_ofAScreenWithNone_isNil() {
        XCTAssertNil(ScreenChain.navigationContainer(for: vc("loose")))

        let modal = vc("modal")
        let holder = vc("holder")
        _ = holder.view
        holder.addChild(modal)
        holder.view.addSubview(modal.view)
        modal.didMove(toParent: holder)
        XCTAssertNil(ScreenChain.navigationContainer(for: holder))
    }

    /// A tab bar controller held by the screen: the selected tab's navigation controller,
    /// not the first one's.
    func testNavigationContainer_ofAScreenHoldingTabs_isTheSelectedTabs() {
        let (firstTabNav, _) = navigationStack()
        let (secondTabNav, _) = navigationStack()
        let tabs = UITabBarController()
        tabs.viewControllers = [firstTabNav, secondTabNav]
        tabs.selectedIndex = 1
        _ = tabs.view
        let host = hostContaining(tabs, label: "tabs")

        XCTAssertTrue(ScreenChain.navigationContainer(for: host) === secondTabNav)
    }

    // MARK: - Where a push goes: over another screen's navigation controller
    //
    // U1-B1 promise 2 says a push goes to the navigation container of the frontmost screen,
    // and not to one that screen covers. `PushShapedPresentationTests` asked that with a
    // modal presented over a window, which a bare XCTest host never finishes presenting, so
    // those tests cannot stand there. The rule they ask is this function's, and it is asked
    // of it here directly: given the frontmost screen, which container, with the covered one
    // in the same world and never the answer. What stays with the original tests is that the
    // host reaches the call from a presented screen.

    /// A modal that holds a navigation controller of its own (what a coordinator wrapped in a
    /// `NavigationView` is when it is presented) over one with a stack of its own. The
    /// frontmost screen is the modal's root, and the push goes to the modal's navigation
    /// controller, not to the one it covers.
    ///
    /// Stands for `testCustomPush_insideAModalWithItsOwnNavigation_goesToThatNavigation` and
    /// `testBuiltInPush_insideAModalWithItsOwnNavigation_goesToThatNavigation`, which route
    /// through the same function.
    func testNavigationContainer_ofAModalHoldingItsOwnNavigation_isThatOne_notTheOneItCovers() {
        let (coveredNav, covered) = navigationStack()
        let (modalNav, modalRoot) = navigationStack()
        let modal = hostContaining(modalNav, label: "modal")

        XCTAssertNil(modal.navigationController, "precondition: the modal sits in no navigation controller")
        XCTAssertTrue(ScreenChain.navigationContainer(for: modalRoot) === modalNav,
                      "the frontmost screen is the modal's root, which sits in the modal's own")
        XCTAssertTrue(ScreenChain.navigationContainer(for: modal) === modalNav,
                      "and the modal itself holds it")
        XCTAssertFalse(ScreenChain.navigationContainer(for: modalRoot) === coveredNav,
                       "never the one the modal covers")
        XCTAssertTrue(ScreenChain.navigationContainer(for: covered) === coveredNav,
                      "which is still the answer for a screen that sits in it")
    }

    /// After a screen has been pushed inside the modal, the frontmost one is that screen, and
    /// the answer is still the modal's navigation controller.
    func testNavigationContainer_ofAScreenPushedInsideAModalsNavigation_isTheModalsNotTheOneItCovers() {
        let (coveredNav, _) = navigationStack()
        let (modalNav, _) = navigationStack()
        let modal = hostContaining(modalNav, label: "modal")
        let deep = vc("deep")
        modalNav.pushViewController(deep, animated: false)

        XCTAssertTrue(modalNav.viewControllers.last === deep, "precondition")
        XCTAssertTrue(ScreenChain.navigationContainer(for: deep) === modalNav)
        XCTAssertTrue(ScreenChain.navigationContainer(for: modal) === modalNav)
        XCTAssertEqual(coveredNav.viewControllers.count, 1, "and the covered one was not touched")
    }

    /// A child coordinator in the navigation controller it made for itself, shown modally by
    /// its parent. Pins what is true today, not a promise: the frontmost screen is the child's,
    /// so it is the child's navigation controller the core picks, and the parent's own is not.
    ///
    /// Stands for `testParentPush_whileAChildCoordinatorIsShownModally_CurrentBehavior_...`
    /// (the custom push).
    func testNavigationContainer_ofAChildCoordinatorsNavigationShownModally_isTheChilds_notTheParents() {
        let (parentNav, parentRoot) = navigationStack()
        let child = TestChildCoordinator()
        let childNav = child.navigationController()
        _ = childNav.view
        let childRoot = childNav.viewControllers[0]
        let modal = hostContaining(childNav, label: "child's flow")

        XCTAssertTrue(ScreenChain.navigationContainer(for: childRoot) === childNav, "the child's own")
        XCTAssertTrue(ScreenChain.navigationContainer(for: modal) === childNav)
        XCTAssertFalse(ScreenChain.navigationContainer(for: childRoot) === parentNav,
                       "the parent's own navigation controller is not the answer")
        XCTAssertTrue(ScreenChain.navigationContainer(for: parentRoot) === parentNav)
        withExtendedLifetime(child) {}
    }

    /// The same, after the parent's screen has gone into the child's flow: it sits there, so
    /// the next push goes there too, and the parent's navigation controller holds only what it
    /// held.
    ///
    /// Stands for `testParentBuiltInPush_whileAChildCoordinatorIsShownModally_CurrentBehavior_...`
    /// (the built-in push).
    func testNavigationContainer_afterAPushIntoAChildCoordinatorsNavigation_isStillTheChilds_notTheParents() {
        let (parentNav, _) = navigationStack()
        let child = TestChildCoordinator()
        let childNav = child.navigationController()
        _ = childNav.view
        _ = hostContaining(childNav, label: "child's flow")
        let pushed = vc("pushed")
        childNav.pushViewController(pushed, animated: false)

        XCTAssertTrue(childNav.viewControllers.last === pushed, "precondition")
        XCTAssertTrue(ScreenChain.navigationContainer(for: pushed) === childNav)
        XCTAssertEqual(parentNav.viewControllers.count, 1, "the parent's own navigation controller got nothing")
        withExtendedLifetime(child) {}
    }

    // MARK: - Slots

    /// A foreign screen that holds a navigation controller of its own — a sheet around a
    /// `NavigationStack` — shows up in the walk as the screen *and* what is inside it. It
    /// has to be one place to go back through: two would make the inner one the thing to
    /// close, and closing it takes nothing away.
    func testSlots_aForeignScreenHoldingANavigationController_isOnePlace() {
        let (innerNav, _) = navigationStack()
        innerNav.pushViewController(vc("inner-2"), animated: false)
        let (outerNav, root) = navigationStack()
        let host = hostContaining(innerNav, label: "stranger")
        outerNav.pushViewController(host, animated: false)

        let chain = ScreenChain.walk(from: root)
        XCTAssertEqual(chain.count, 3, "the screen, then both screens inside it")

        XCTAssertEqual(ScreenChain.slots(for: chain, above: root, owners: []), [.foreign(host)])
    }

    /// What a coordinator's own anchor holds is the coordinator's content, not a screen it
    /// opened or one somebody else did — nothing pushed means nothing to pop.
    func testSlots_whatTheAnchorHolds_isNotAPlace() {
        let (innerNav, _) = navigationStack()
        let anchor = hostContaining(innerNav, label: "anchor")

        let chain = ScreenChain.walk(from: anchor)
        XCTAssertFalse(chain.isEmpty, "the walk does report the anchor's own content")

        XCTAssertTrue(ScreenChain.slots(for: chain, above: anchor, owners: []).isEmpty)
    }

    /// An owner's screen can wrap a navigation controller too; all of it is that owner's.
    func testSlots_anOwnersContainer_isOnePlaceForTheOwner() {
        let (innerNav, _) = navigationStack()
        innerNav.pushViewController(vc("inner-2"), animated: false)
        let (outerNav, root) = navigationStack()
        let owned = hostContaining(innerNav, label: "owned")
        outerNav.pushViewController(owned, animated: false)

        let slots = ScreenChain.slots(for: ScreenChain.walk(from: root), above: root, owners: [owned])

        XCTAssertEqual(slots, [.owner(index: 0)])
    }

    /// A screen carrying a probe for `host`, which is how a host watches a screen.
    /// A screen `host` keeps: on its books (as its base), which is what makes it that host's
    /// since R1.5, and with the probe it also gets in the app.
    private func watched(by host: NavigationHost, label: String) -> UIViewController {
        let screen = vc(label)
        host.bind(base: screen)
        return screen
    }

    /// A screen that a flow an earlier owner opened is showing belongs to that owner's
    /// place, whoever else is in the chain.
    func testSlots_aScreenWatchedByAnEarlierOwnersFlow_isNotAPlace() {
        let (nav, root) = navigationStack()
        let owned = vc("owned")
        let childHost = NavigationHost()
        let inner = watched(by: childHost, label: "inner")
        nav.pushViewController(owned, animated: false)
        nav.pushViewController(inner, animated: false)

        let slots = ScreenChain.slots(
            for: ScreenChain.walk(from: root),
            above: root,
            owners: [owned],
            flows: [[childHost]]
        )

        XCTAssertEqual(slots, [.owner(index: 0)])
    }

    /// A Stinsen screen of a coordinator that is nobody's child here — put up by the app, a
    /// sheet around another coordinator's `viewController()` — is a stranger like any other.
    /// Taking it for part of a flow made `popLast` close the route beneath it.
    func testSlots_aStinsenScreenOfAnUnrelatedCoordinator_isAForeignPlace() {
        let (nav, root) = navigationStack()
        let owned = vc("owned")
        let childHost = NavigationHost()
        let unrelated = watched(by: NavigationHost(), label: "unrelated")
        nav.pushViewController(owned, animated: false)
        nav.pushViewController(unrelated, animated: false)

        let slots = ScreenChain.slots(
            for: ScreenChain.walk(from: root),
            above: root,
            owners: [owned],
            flows: [[childHost]]
        )

        XCTAssertEqual(slots, [.owner(index: 0), .foreign(unrelated)])
    }

    /// What a coordinator that is this one's root shows is this one's own content, from the
    /// start and whatever has been placed: not a stranger on its stack.
    func testSlots_aScreenWatchedByTheCoordinatorsRootChild_isNotAPlace() {
        let (nav, root) = navigationStack()
        let rootChildHost = NavigationHost()
        let content = watched(by: rootChildHost, label: "content")
        nav.pushViewController(content, animated: false)

        XCTAssertTrue(ScreenChain.slots(
            for: ScreenChain.walk(from: root),
            above: root,
            owners: [],
            contentHosts: [rootChildHost]
        ).isEmpty)
    }

    /// The same screen with no flows at all: nothing says it belongs to one.
    func testSlots_aWatchedScreenWithNoFlows_isAForeignPlace() {
        let (nav, root) = navigationStack()
        let stranger = watched(by: NavigationHost(), label: "stranger")
        nav.pushViewController(stranger, animated: false)

        XCTAssertEqual(ScreenChain.slots(for: ScreenChain.walk(from: root), above: root, owners: []),
                       [.foreign(stranger)])
    }

    /// A flow's screens come after the route that opened it. One that is in the chain before
    /// its owner is not that owner's.
    func testSlots_aScreenWatchedByALaterOwnersFlow_isNotYetTheirs() {
        let (nav, root) = navigationStack()
        let childHost = NavigationHost()
        let early = watched(by: childHost, label: "early")
        let later = vc("later")
        nav.pushViewController(early, animated: false)
        nav.pushViewController(later, animated: false)

        let slots = ScreenChain.slots(
            for: ScreenChain.walk(from: root),
            above: root,
            owners: [later],
            flows: [[childHost]]
        )

        XCTAssertEqual(slots, [.foreign(early), .owner(index: 0)])
    }

    /// Order comes from the chain, whatever order the owners were handed over in.
    func testSlots_followTheChainNotTheOwnerList() {
        let (nav, root) = navigationStack()
        let a = vc("a"), b = vc("b")
        nav.pushViewController(a, animated: false)
        nav.pushViewController(b, animated: false)

        let slots = ScreenChain.slots(for: ScreenChain.walk(from: root), above: root, owners: [b, a])

        XCTAssertEqual(slots, [.owner(index: 1), .owner(index: 0)])
    }
}
