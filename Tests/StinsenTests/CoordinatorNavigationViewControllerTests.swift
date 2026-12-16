import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
final class CoordinatorNavigationViewControllerTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() {
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    /// Puts `viewController` in a key window and waits until it is in it. `ready` is what the test reads next
    /// (an anchor SwiftUI binds on its first render, say): nothing announces it, so it is asked at the end of
    /// every turn. Not failing on the ceiling there: the test's own assertion says what was missing.
    private func show(_ viewController: UIViewController, until ready: (() -> Bool)? = nil) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = viewController
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        self.window = window
        awaitObserved("the screen is in the window", timeout: 0.5, until: { viewController.viewIfLoaded?.window != nil })
        if let ready {
            awaitObserved("what the test reads next has been rendered", timeout: 0.5, failsOnTimeout: false, until: ready)
        }
    }

    func testUIKitEntryBindsItsAnchorBeforeRendering() {
        let coordinator = NativeRootCoordinator()

        let built = coordinator.viewController()

        XCTAssertTrue(coordinator.host.base === built)
        XCTAssertFalse(built.isViewLoaded, "binding the anchor must not force viewDidLoad")
        XCTAssertTrue(built.children.isEmpty, "the root is installed only when UIKit loads the container")
    }

    func testUIKitRootIsInstalledDirectlyAndLoadsInsideNavigation() {
        let coordinator = NativeRootCoordinator()
        let built = coordinator.viewController()
        let navigation = UINavigationController(rootViewController: built)

        show(navigation, until: { coordinator.rootController.parent === built })

        XCTAssertTrue(coordinator.rootController.parent === built)
        XCTAssertNotNil(coordinator.rootController.navigationControllerAtLoad,
            "the app root must load after its container has entered the navigation hierarchy")
        XCTAssertFalse(built.children.contains { $0 is ScreenProbe },
            "a Stinsen-owned container reports its own appearance")
        XCTAssertEqual(built.children.count, 1, "there is no hosting/representable round trip")
    }

    func testRouteRecordedBeforeUIKitAppearanceDrainsWhenContainerArrives() {
        let coordinator = SwiftUIRootCoordinator()
        let navigation = coordinator.navigationController()

        coordinator.route(.push, to: Text("pending"))
        XCTAssertEqual(navigation.viewControllers.count, 1)
        XCTAssertEqual(coordinator.stack.value.first?.state, .pending)

        show(navigation)
        // The container's own didAppear wakes the host, which puts the recorded screen up: asked of the host,
        // once it has nothing in flight and the push is over.
        awaitHostIdle(of: [coordinator.host], "the recorded screen has been pushed and made live", until: {
            navigation.viewControllers.count == 2 && navigation.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 0.5, failsOnTimeout: false)

        XCTAssertEqual(navigation.viewControllers.count, 2,
            "the container's own didAppear is the unavailable → ready wake-up")
        XCTAssertEqual(coordinator.stack.value.first?.state, .live)
    }

    func testUIKitRootSwitchReplacesTheContainedController() {
        let coordinator = SwitchingRootCoordinator()
        let built = coordinator.viewController()
        show(built)

        coordinator.root(\.native)
        // The old root stays a child until the container's cross-fade ends, so the wait is on the end state the
        // assertions below read, not on the new root arriving.
        awaitObserved("the native root has replaced the hosting controller", timeout: 0.5, failsOnTimeout: false, until: {
            coordinator.nativeController.parent === built && built.children.count == 1
                && !(built.children.first is UIHostingController<AnyView>)
        })

        XCTAssertTrue(coordinator.nativeController.parent === built)
        XCTAssertEqual(built.children.count, 1)
        XCTAssertFalse(built.children.first is UIHostingController<AnyView>)
    }

    func testSwiftUIToSwiftUIRootSwitchKeepsOneHostingBoundary() {
        let coordinator = SwitchingRootCoordinator()
        let built = coordinator.viewController()
        show(built)
        let renderer = built.children.first

        coordinator.root(\.alternate, animation: .easeInOut)
        // Inverted, with no sentinel: the claim is about this container's children, and no route on any host
        // arrives after a SwiftUI-to-SwiftUI root change. The window is the old 0.5 s pause.
        awaitNothingMoreObserved("the renderer is replaced or a second child appears", for: 0.5) {
            built.children.first !== renderer || built.children.count != 1
        }

        XCTAssertTrue(built.children.first === renderer,
            "SwiftUI root transitions stay in one renderer and one transaction tree")
        XCTAssertEqual(built.children.count, 1)
    }

    func testAppOwnedHostingControllerStillProvidesANestedSwiftUIAnchor() {
        let coordinator = SwiftUIRootCoordinator()
        let hosting = UIHostingController(rootView: coordinator.view())
        let navigation = UINavigationController(rootViewController: hosting)

        show(navigation, until: { coordinator.host.base != nil })

        XCTAssertNotNil(coordinator.host.base)
        XCTAssertFalse(coordinator.host.base === hosting,
            "SwiftUI entry keeps a coordinator-local background anchor")

        coordinator.route(.push, to: Text("nested push"))
        awaitHostIdle(of: [coordinator.host], "the nested push has arrived", until: {
            navigation.viewControllers.count == 2 && navigation.transitionCoordinator == nil
        }, timeout: 0.5, failsOnTimeout: false)
        XCTAssertEqual(navigation.viewControllers.count, 2)
    }

    func testSiblingSwiftUICoordinatorsReceiveDistinctAnchors() {
        let first = SwiftUIRootCoordinator()
        let second = SwiftUIRootCoordinator()
        let hosting = UIHostingController(rootView: HStack {
            first.view()
            second.view()
        })

        show(hosting, until: { first.host.base != nil && second.host.base != nil })

        XCTAssertNotNil(first.host.base)
        XCTAssertNotNil(second.host.base)
        XCTAssertFalse(first.host.base === second.host.base,
            "each inline coordinator owns its own background anchor")
    }

    func testRapidCrossRuntimeRootSwitchesSettleOnOneChild() {
        let coordinator = SwitchingRootCoordinator()
        let built = coordinator.viewController()
        show(built)

        coordinator.root(\.native, animation: .linear(duration: 1))
        coordinator.root(\.alternate, animation: .linear(duration: 1))
        // What the assertions read is the end state: the cross-fades are over once one child is left.
        awaitObserved("the interrupted root transition has settled on one hosting child", timeout: 0.5, failsOnTimeout: false, until: {
            built.children.count == 1 && built.children.first is UIHostingController<AnyView>
        })

        XCTAssertEqual(built.children.count, 1,
            "an interrupted container transition must not leave either root attached")
        XCTAssertTrue(built.children.first is UIHostingController<AnyView>)
    }
}

@MainActor
private final class NativeRootCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<NativeRootCoordinator>(initial: \.start)
    let rootController = NavigationAwareRootViewController()

    @Root var start = makeStart

    func makeStart() -> UIViewController { rootController }
}

@MainActor
private final class SwiftUIRootCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<SwiftUIRootCoordinator>(initial: \.start)

    @Root var start = makeStart

    @ViewBuilder func makeStart() -> some View { Text("root") }
}

@MainActor
private final class SwitchingRootCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<SwitchingRootCoordinator>(initial: \.start)
    let nativeController = UIViewController()

    @Root var start = makeStart
    @Root var alternate = makeAlternate
    @Root var native = makeNative

    @ViewBuilder func makeStart() -> some View { Text("start") }
    @ViewBuilder func makeAlternate() -> some View { Text("alternate") }
    func makeNative() -> UIViewController { nativeController }
}

@MainActor
private final class NavigationAwareRootViewController: UIViewController {
    private(set) weak var navigationControllerAtLoad: UINavigationController?

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationControllerAtLoad = navigationController
    }
}
