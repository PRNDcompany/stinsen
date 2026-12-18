//
//  CustomizeNavigationContainerTests.swift
//  StinsenTests
//
//  U1-D-regress (`r62-u1-push-nav-container`). Regression and edge-case boundary tests for
//  coordinators whose `customize(_:)` wraps `view` in a `UIViewControllerRepresentable`
//  `UINavigationController` container (mirroring `HiddenNavigationRepresentable`).
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

// MARK: - Test Helpers

/// Mirrors `PrndUILibrary`'s `HiddenNavigationRepresentable`: creates a
/// `UINavigationController` around a `UIHostingController(rootView: rootView)` and updates
/// that root hosting controller's `rootView` in `updateUIViewController`.
private struct TestCustomNavContainerView<RootView: View>: UIViewControllerRepresentable {
    let rootView: RootView
    let onCreate: (UINavigationController) -> Void

    init(
        rootView: RootView,
        onCreate: @escaping (UINavigationController) -> Void = { _ in }
    ) {
        self.rootView = rootView
        self.onCreate = onCreate
    }

    init(
        onCreate: @escaping (UINavigationController) -> Void = { _ in },
        @ViewBuilder rootView: () -> RootView
    ) {
        self.onCreate = onCreate
        self.rootView = rootView()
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
private final class CustomNavCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<CustomNavCoordinator>(initial: \.main)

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
        TestCustomNavContainerView(rootView: view) { [weak self] nav in
            self?.capturedNavigation = nav
        }
    }
}

@MainActor
private final class PlainNavlessCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<PlainNavlessCoordinator>(initial: \.main)

    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    @ViewBuilder func makeMain() -> some View {
        Text("Plain")
    }
}

private struct FirstRootView: View {
    let title: String
    let onAppearAction: () -> Void

    var body: some View {
        Text(title).onAppear(perform: onAppearAction)
    }
}

private struct SecondRootView: View {
    let title: String
    let onAppearAction: () -> Void

    var body: some View {
        Text(title).onAppear(perform: onAppearAction)
    }
}

@MainActor
private final class RootSwitchingCustomNavCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<RootSwitchingCustomNavCoordinator>(initial: \.first)

    @Root var first = makeFirst
    @Root var second = makeSecond

    weak var capturedNavigation: UINavigationController?
    var firstRootAppeared = false
    var secondRootAppeared = false
    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    @ViewBuilder func makeFirst() -> some View {
        FirstRootView(title: "First Root") { [weak self] in self?.firstRootAppeared = true }
    }

    @ViewBuilder func makeSecond() -> some View {
        SecondRootView(title: "Second Root") { [weak self] in self?.secondRootAppeared = true }
    }

    @ViewBuilder func customize(_ view: AnyView) -> some View {
        TestCustomNavContainerView(rootView: view) { [weak self] nav in
            self?.capturedNavigation = nav
        }
    }
}

@MainActor
private final class ConditionalNavState: ObservableObject {
    @Published var hasNavigation: Bool

    init(hasNavigation: Bool) {
        self.hasNavigation = hasNavigation
    }
}

private struct ConditionalCustomizeContainer<Content: View>: View {
    @ObservedObject var state: ConditionalNavState
    let content: Content
    let onCreateNavigation: (UINavigationController) -> Void

    var body: some View {
        if state.hasNavigation {
            content
        } else {
            TestCustomNavContainerView(rootView: content, onCreate: onCreateNavigation)
        }
    }
}

@MainActor
private final class ConditionalCustomNavCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<ConditionalCustomNavCoordinator>(initial: \.main)
    let navState: ConditionalNavState

    private(set) var capturedNavigations: [UINavigationController] = []
    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    init(hasNavigation: Bool) {
        self.navState = ConditionalNavState(hasNavigation: hasNavigation)
    }

    @Root var main = makeMain

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    @ViewBuilder func makeMain() -> some View {
        Text("Detail")
    }

    @ViewBuilder func customize(_ view: AnyView) -> some View {
        ConditionalCustomizeContainer(
            state: navState,
            content: view,
            onCreateNavigation: { [weak self] nav in
                self?.capturedNavigations.append(nav)
            }
        )
    }
}

@MainActor
private final class EmbeddedChildCustomNavCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<EmbeddedChildCustomNavCoordinator>(initial: \.main)
    let embeddedChild: PlainNavlessCoordinator

    @Root var main = makeMain

    weak var capturedNavigation: UINavigationController?
    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    init(embeddedChild: PlainNavlessCoordinator) {
        self.embeddedChild = embeddedChild
    }

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    @ViewBuilder func makeMain() -> some View {
        VStack {
            Text("main")
            embeddedChild.view()
        }
    }

    @ViewBuilder func customize(_ view: AnyView) -> some View {
        TestCustomNavContainerView(rootView: view) { [weak self] nav in
            self?.capturedNavigation = nav
        }
    }
}

/// Mirrors dealer `FloatingPanelRoot.swift`: a `UIViewController` subclass that attaches
/// `UIHostingController(rootView:)` in `viewDidLoad()` via child containment and leaves
/// `updateUIViewController` empty.
private final class TestFloatingPanelController<Content: View>: UIViewController {
    private let content: Content

    init(content: Content) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let hostingController = UIHostingController(rootView: content)
        addChild(hostingController)
        hostingController.view.frame = view.bounds
        hostingController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostingController.view)
        hostingController.didMove(toParent: self)
    }
}

private struct TestFloatingPanelContainerView<Content: View>: UIViewControllerRepresentable {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeUIViewController(context: Context) -> TestFloatingPanelController<Content> {
        TestFloatingPanelController(content: content)
    }

    func updateUIViewController(_ uiViewController: TestFloatingPanelController<Content>, context: Context) {}
}

@MainActor
private final class RootSwitchingFloatingPanelCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<RootSwitchingFloatingPanelCoordinator>(initial: \.first)

    @Root var first = makeFirst
    @Root var second = makeSecond

    var firstRootAppeared = false
    var secondRootAppeared = false
    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    @ViewBuilder func makeFirst() -> some View {
        FirstRootView(title: "First Panel Root") { [weak self] in self?.firstRootAppeared = true }
    }

    @ViewBuilder func makeSecond() -> some View {
        SecondRootView(title: "Second Panel Root") { [weak self] in self?.secondRootAppeared = true }
    }

    @ViewBuilder func customize(_ view: AnyView) -> some View {
        TestFloatingPanelContainerView { view }
    }
}

// MARK: - Tests

@MainActor
final class CustomizeNavigationContainerTests: XCTestCase {

    private var window: UIWindow?
    private var asserted: [String] = []
    private var observed: [String] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        asserted = []
        observed = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        PresentationMisuse.assertHandler = { [unowned self] message in self.asserted.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.observed.append(message) }
        NearestNavigationSearchCount.calls = 0
    }

    override func tearDown() {
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func showInWindow(_ viewController: UIViewController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = viewController
        window.makeKeyAndVisible()
        viewController.loadViewIfNeeded()
        window.layoutIfNeeded()
        self.window = window
    }

    private func makeCustomPush(
        onPush: @escaping (UINavigationController) -> Void
    ) -> AnyPresentationType {
        AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            push: { navigationController, viewController in
                onPush(navigationController)
                navigationController.pushViewController(viewController, animated: true)
            },
            dismiss: { viewController in
                guard let navigationController = viewController.navigationController,
                      let index = navigationController.viewControllers.firstIndex(of: viewController),
                      index > 0 else {
                    return
                }
                navigationController.popToViewController(
                    navigationController.viewControllers[index - 1],
                    animated: true
                )
            }
        )
    }

    // MARK: - (1) Built-in push after popToRoot

    func testCustomizeNavContainer_popToRootThenBuiltInPush_pushesOntoCustomizeNav() {
        let coordinator = CustomNavCoordinator()
        let hosting = UIHostingController(rootView: coordinator.view())
        showInWindow(hosting)

        awaitObserved("coordinator.capturedNavigation != nil && coordinator.host.base ! ...", timeout: 3, until: {
            coordinator.capturedNavigation != nil
                && coordinator.host.base != nil
                && coordinator.host.presentationContext() != nil
        })
        guard let nav = coordinator.capturedNavigation else {
            return XCTFail("customize navigation controller was never created")
        }
        XCTAssertEqual(nav.viewControllers.count, 1)

        coordinator.route(.push, to: Text("initial"), id: "initial")
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 2 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 2
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 2)

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 1 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 1
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
                && coordinator.host.presentationContext() != nil
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertTrue(coordinator.host.records.isEmpty)

        coordinator.route(.push, to: Text("first"), id: "first")
        coordinator.route(.push, to: Text("second"), id: "second")
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 3 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 3
                && nav.transitionCoordinator == nil
                && coordinator.host.records.count == 2
                && coordinator.host.records.allSatisfy { $0.state == .live }
        }, timeout: 5)

        XCTAssertEqual(nav.viewControllers.count, 3)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["first", "second"])
        XCTAssertTrue(
            coordinator.host.records.compactMap(\.viewController)
                .elementsEqual(nav.viewControllers.dropFirst(), by: ===)
        )
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")

        coordinator.popLast()
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 2 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 2
                && nav.transitionCoordinator == nil
                && coordinator.host.records.count == 1
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 2)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["first"])
        XCTAssertTrue(nav.topViewController === coordinator.host.records.first?.viewController)

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 1 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 1
                && nav.transitionCoordinator == nil
                && coordinator.host.records.isEmpty
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertTrue(coordinator.host.records.isEmpty)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    // MARK: - (2) Legacy RevoltUISystem .push() after popToRoot

    func testCustomizeNavContainer_popToRootThenLegacyPush_revoltCopy() {
        let coordinator = CustomNavCoordinator()
        let hosting = UIHostingController(rootView: coordinator.view())
        showInWindow(hosting)

        awaitObserved("coordinator.capturedNavigation != nil && coordinator.host.base ! ...", timeout: 3, until: {
            coordinator.capturedNavigation != nil
                && coordinator.host.base != nil
                && coordinator.host.presentationContext() != nil
        })
        guard let nav = coordinator.capturedNavigation else {
            return XCTFail("customize navigation controller was never created")
        }

        var firstDismissed = 0
        coordinator.route(.push(), to: Text("first"), id: "first", onDismiss: { firstDismissed += 1 })
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 2 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 2
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 2)

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 1 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 1
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
                && coordinator.host.presentationContext() != nil
                && firstDismissed == 1
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertEqual(firstDismissed, 1)

        var secondDismissed = 0
        coordinator.route(.push(), to: Text("second"), id: "second", onDismiss: { secondDismissed += 1 })
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 2 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 2
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)

        XCTAssertEqual(nav.viewControllers.count, 2)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["second"])
        XCTAssertTrue(nav.topViewController === coordinator.host.records.first?.viewController)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 1 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 1
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
                && secondDismissed == 1
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertEqual(firstDismissed, 1)
        XCTAssertEqual(secondDismissed, 1)
        XCTAssertTrue(coordinator.host.records.isEmpty)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    // MARK: - (3) New-contract .pushNewContract(onPush:) after popToRoot

    func testCustomizeNavContainer_popToRootThenNewContractPush_revoltCopy() {
        let coordinator = CustomNavCoordinator()
        let hosting = UIHostingController(rootView: coordinator.view())
        showInWindow(hosting)

        awaitObserved("coordinator.capturedNavigation != nil && coordinator.host.base ! ...", timeout: 3, until: {
            coordinator.capturedNavigation != nil
                && coordinator.host.base != nil
                && coordinator.host.presentationContext() != nil
        })
        guard let nav = coordinator.capturedNavigation else {
            return XCTFail("customize navigation controller was never created")
        }
        NearestNavigationSearchCount.calls = 0

        var firstReceived: [UINavigationController] = []
        var firstDismissed = 0
        coordinator.route(
            .pushNewContract(onPush: { firstReceived.append($0) }),
            to: Text("first"),
            id: "first",
            onDismiss: { firstDismissed += 1 }
        )
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 2 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 2
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(firstReceived.count, 1)
        XCTAssertTrue(firstReceived.first === nav)
        XCTAssertEqual(NearestNavigationSearchCount.calls, 0)

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 1 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 1
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
                && coordinator.host.presentationContext() != nil
                && firstDismissed == 1
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertEqual(firstDismissed, 1)

        var secondReceived: [UINavigationController] = []
        var secondDismissed = 0
        coordinator.route(
            .pushNewContract(onPush: { secondReceived.append($0) }),
            to: Text("second"),
            id: "second",
            onDismiss: { secondDismissed += 1 }
        )
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 2 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 2
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)

        XCTAssertEqual(secondReceived.count, 1)
        XCTAssertTrue(secondReceived.first === nav)
        XCTAssertEqual(NearestNavigationSearchCount.calls, 0)
        XCTAssertEqual(nav.viewControllers.count, 2)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["second"])
        XCTAssertTrue(nav.topViewController === coordinator.host.records.first?.viewController)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 1 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 1
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
                && secondDismissed == 1
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertEqual(firstDismissed, 1)
        XCTAssertEqual(secondDismissed, 1)
        XCTAssertEqual(NearestNavigationSearchCount.calls, 0)
        XCTAssertTrue(coordinator.host.records.isEmpty)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    // MARK: - (4) Sibling isolation inside HStack

    func testCustomizeNavContainer_siblingInHStack_isolatesNavigationContainers() {
        let first = CustomNavCoordinator()
        let second = PlainNavlessCoordinator()
        DeferredMisuseReportLifetime.register(first.host)
        DeferredMisuseReportLifetime.register(second.host)
        let hosting = UIHostingController(rootView: HStack {
            first.view()
            second.view()
        })
        showInWindow(hosting)

        awaitObserved("first.capturedNavigation != nil && first.host.base != nil && sec ...", timeout: 3, until: {
            first.capturedNavigation != nil
                && first.host.base != nil
                && second.host.base != nil
                && first.host.presentationContext() != nil
                && second.host.presentationContext() != nil
        })
        guard let firstNav = first.capturedNavigation else {
            return XCTFail("first coordinator's customize navigation controller was never created")
        }
        XCTAssertFalse(first.host.base === second.host.base)
        XCTAssertEqual(firstNav.viewControllers.count, 1)
        XCTAssertNil(second.host.base?.navigationController)

        first.route(.push, to: Text("first-pushed"), id: "first-pushed")
        awaitHostIdle(of: [first.host], "firstNav.viewControllers.count == 2 && firstNav.transitionCoordi ...", until: {
            firstNav.viewControllers.count == 2
                && firstNav.transitionCoordinator == nil
                && first.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(firstNav.viewControllers.count, 2)
        XCTAssertTrue(first.failures.isEmpty)

        var secondDismissed = 0
        let secondDismissedRan = expectation(description: "secondDismissed: the route's onDismiss ran")
        second.route(.push, to: Text("second-nowhere"), id: "second-nowhere", onDismiss: {
            secondDismissed += 1
            if secondDismissed == 1 { secondDismissedRan.fulfill() }
        })
        wait(for: [secondDismissedRan], timeout: 3)

        XCTAssertEqual(second.failures.map { $0.reason }, [.noNavigationContainer])
        XCTAssertEqual(secondDismissed, 1)
        XCTAssertEqual(asserted.count, 1)
        XCTAssertEqual(firstNav.viewControllers.count, 2)
        XCTAssertTrue(second.stack.value.isEmpty)

        awaitNothingMoreObserved("onDismiss or the failure report ran a second time", for: 0.2) {
            secondDismissed != 1 || second.failures.count != 1
        }
        second.host.reconcile()
        XCTAssertEqual(secondDismissed, 1)
        XCTAssertEqual(second.failures.count, 1)
        XCTAssertEqual(firstNav.viewControllers.count, 2)
    }

    // MARK: - (5) @Root switch preserves the anchor as the host's event source

    func testCustomizeNavContainer_rootSwitch_preservesAnchorAndAllowsPush() {
        let coordinator = RootSwitchingCustomNavCoordinator()
        let hosting = UIHostingController(rootView: coordinator.view())
        showInWindow(hosting)

        awaitObserved("coordinator.capturedNavigation != nil && coordinator.host.base ! ...", timeout: 3, until: {
            coordinator.capturedNavigation != nil
                && coordinator.host.base != nil
                && coordinator.firstRootAppeared
                && coordinator.host.presentationContext() != nil
        })
        guard let initialNav = coordinator.capturedNavigation,
              let initialBase = coordinator.host.base else {
            return XCTFail("initial anchor or navigation controller was never created")
        }
        // The anchor is this host's source of screen events: a library screen, it reports them
        // itself (R1.6, decided as Q), where it used to be watched by an injected ScreenProbe.
        guard let initialObservation = ScreenLifecycleAttachment.attached(to: initialBase, receiver: coordinator.host),
              !(initialObservation is ScreenProbe) else {
            return XCTFail("host.base never reported its own screen events to this host")
        }

        coordinator.root(\.second)
        awaitObserved("coordinator.secondRootAppeared && coordinator.hasRoot(\\.second) ...", timeout: 3, until: {
            coordinator.secondRootAppeared
                && coordinator.hasRoot(\.second)
                && coordinator.host.presentationContext() != nil
        })

        XCTAssertTrue(coordinator.secondRootAppeared)
        XCTAssertTrue(coordinator.host.base === initialBase)
        XCTAssertTrue(ScreenLifecycleAttachment.attached(to: initialBase, receiver: coordinator.host) === initialObservation)
        XCTAssertTrue(coordinator.capturedNavigation === initialNav)

        coordinator.route(.push, to: Text("after-root-switch"), id: "after-root-switch")
        awaitHostIdle(of: [coordinator.host], "initialNav.viewControllers.count == 2 && initialNav.transitionCo ...", until: {
            initialNav.viewControllers.count == 2
                && initialNav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(initialNav.viewControllers.count, 2)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["after-root-switch"])
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "initialNav.viewControllers.count == 1 && initialNav.transitionCo ...", until: {
            initialNav.viewControllers.count == 1
                && initialNav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
        }, timeout: 5)
        XCTAssertEqual(initialNav.viewControllers.count, 1)
        XCTAssertTrue(coordinator.host.records.isEmpty)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    // MARK: - (6) Conditional customize rebinds anchor and pushes to active nav

    func testCustomizeNavContainer_conditionalCustomize_rebindsAnchorAndPushes() {
        let coordinator = ConditionalCustomNavCoordinator(hasNavigation: false)
        let hosting = UIHostingController(rootView: coordinator.view())
        let outerNav = UINavigationController(rootViewController: hosting)
        showInWindow(outerNav)

        awaitObserved("coordinator.capturedNavigations.count == 1 && coordinator.host.b ...", timeout: 3, until: {
            coordinator.capturedNavigations.count == 1
                && coordinator.host.base != nil
                && coordinator.host.presentationContext() != nil
        })
        guard let customNav1 = coordinator.capturedNavigations.last,
              let base1 = coordinator.host.base else {
            return XCTFail("initial custom navigation controller or anchor was never created")
        }
        XCTAssertTrue(base1.navigationController === customNav1)
        XCTAssertEqual(customNav1.viewControllers.count, 1)
        XCTAssertEqual(outerNav.viewControllers.count, 1)

        coordinator.route(.push, to: Text("in-custom-1"), id: "in-custom-1")
        awaitHostIdle(of: [coordinator.host], "customNav1.viewControllers.count == 2 && customNav1.transitionCo ...", until: {
            customNav1.viewControllers.count == 2
                && customNav1.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(customNav1.viewControllers.count, 2)
        XCTAssertEqual(outerNav.viewControllers.count, 1)

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "customNav1.viewControllers.count == 1 && customNav1.transitionCo ...", until: {
            customNav1.viewControllers.count == 1
                && customNav1.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
        }, timeout: 5)

        coordinator.navState.hasNavigation = true
        awaitObserved("coordinator.host.base != nil && coordinator.host.base !== base1 ...", timeout: 3, until: {
            coordinator.host.base != nil
                && coordinator.host.base !== base1
                && coordinator.host.base?.navigationController === outerNav
                && coordinator.host.presentationContext() != nil
        })
        guard let base2 = coordinator.host.base else {
            return XCTFail("host.base became nil after switching to hasNavigation = true")
        }
        XCTAssertFalse(base2 === base1)
        XCTAssertTrue(base2.navigationController === outerNav)

        coordinator.route(.push, to: Text("in-outer"), id: "in-outer")
        awaitHostIdle(of: [coordinator.host], "outerNav.viewControllers.count == 2 && outerNav.transitionCoordi ...", until: {
            outerNav.viewControllers.count == 2
                && outerNav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(outerNav.viewControllers.count, 2)
        XCTAssertEqual(customNav1.viewControllers.count, 1)

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "outerNav.viewControllers.count == 1 && outerNav.transitionCoordi ...", until: {
            outerNav.viewControllers.count == 1
                && outerNav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
        }, timeout: 5)

        coordinator.navState.hasNavigation = false
        awaitObserved("coordinator.capturedNavigations.count == 2 && coordinator.host.b ...", timeout: 3, until: {
            coordinator.capturedNavigations.count == 2
                && coordinator.host.base != nil
                && coordinator.host.base !== base2
                && coordinator.host.base?.navigationController === coordinator.capturedNavigations.last
                && coordinator.host.presentationContext() != nil
        })
        guard let customNav2 = coordinator.capturedNavigations.last,
              customNav2 !== customNav1,
              let base3 = coordinator.host.base else {
            return XCTFail("host.base did not rebind when switching back to hasNavigation = false")
        }
        XCTAssertFalse(base3 === base2)
        XCTAssertTrue(base3.navigationController === customNav2)

        coordinator.route(.push, to: Text("in-custom-2"), id: "in-custom-2")
        awaitHostIdle(of: [coordinator.host], "customNav2.viewControllers.count == 2 && customNav2.transitionCo ...", until: {
            customNav2.viewControllers.count == 2
                && customNav2.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(customNav2.viewControllers.count, 2)
        XCTAssertEqual(outerNav.viewControllers.count, 1)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    // MARK: - (7) UIKit entry with customize nav container

    func testUIKitEntry_customizeNavContainer_builtInPushThenPopToRoot_popsStack() {
        let coordinator = CustomNavCoordinator()
        let container = coordinator.viewController()
        showInWindow(container)

        awaitObserved("coordinator.capturedNavigation != nil && coordinator.host.presen ...", timeout: 3, until: {
            coordinator.capturedNavigation != nil
                && coordinator.host.presentationContext() != nil
        })
        guard let nav = coordinator.capturedNavigation else {
            return XCTFail("customize navigation controller was never created on UIKit entry")
        }
        XCTAssertTrue(coordinator.host.base === container)
        XCTAssertNil(container.navigationController)
        XCTAssertTrue(container.containedNavigationController === nav)
        XCTAssertEqual(nav.viewControllers.count, 1)

        coordinator.route(.push, to: Text("pushed-1"), id: "pushed-1")
        coordinator.route(.push, to: Text("pushed-2"), id: "pushed-2")
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 3 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 3
                && nav.transitionCoordinator == nil
                && coordinator.host.records.count == 2
                && coordinator.host.records.allSatisfy { $0.state == .live }
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 3)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["pushed-1", "pushed-2"])

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 1 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 1
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertEqual(container.containedNavigationController?.viewControllers.count, 1)
        XCTAssertTrue(coordinator.host.records.isEmpty)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    // MARK: - (8) DH2: Anchor inside customize does not inflate navigationController.children.count

    func testCustomizeNavContainer_anchorInsideCustomize_doesNotInflateNavigationChildrenCount() {
        let coordinator = CustomNavCoordinator()
        let hosting = UIHostingController(rootView: coordinator.view())
        showInWindow(hosting)

        awaitObserved("coordinator.capturedNavigation != nil && coordinator.host.base ! ...", timeout: 3, until: {
            coordinator.capturedNavigation != nil
                && coordinator.host.base != nil
                && coordinator.host.presentationContext() != nil
        })
        guard let nav = coordinator.capturedNavigation,
              let base = coordinator.host.base else {
            return XCTFail("customize navigation controller or anchor was never created")
        }

        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertEqual(nav.children.count, 1)
        XCTAssertTrue(base.navigationController === nav)
        XCTAssertTrue(base.navigationStackEntry === nav.viewControllers.first)
        XCTAssertTrue(base.parent === nav.viewControllers.first)
        XCTAssertFalse(nav.children.contains { $0 === base })

        coordinator.route(.push, to: Text("pushed"), id: "pushed")
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 2 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 2
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 2)
        XCTAssertEqual(nav.children.count, 2)

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "nav.viewControllers.count == 1 && nav.transitionCoordinator == n ...", until: {
            nav.viewControllers.count == 1
                && nav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
        }, timeout: 5)
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertEqual(nav.children.count, 1)
        XCTAssertTrue(coordinator.failures.isEmpty)

        // Nav-in-nav pushed onto an outer navigation controller:
        // DeliveryMainScene.CheckNavigationViewModifier checks `parentNavigationController.children.count > 1`,
        // and neither outerNav.children nor innerNav.children may be inflated by the anchor.
        let outerRoot = UIViewController()
        let outerNav = UINavigationController(rootViewController: outerRoot)
        window?.isHidden = true
        showInWindow(outerNav)

        let nestedCoordinator = CustomNavCoordinator()
        let nestedHosting = UIHostingController(rootView: nestedCoordinator.view())
        outerNav.pushViewController(nestedHosting, animated: false)

        awaitHostIdle(of: [nestedCoordinator.host], "nestedCoordinator.capturedNavigation != nil && nestedCoordinator ...", until: {
            nestedCoordinator.capturedNavigation != nil
                && nestedCoordinator.host.base != nil
                && nestedCoordinator.host.presentationContext() != nil
                && outerNav.transitionCoordinator == nil
        }, timeout: 3)
        guard let innerNav = nestedCoordinator.capturedNavigation,
              let innerBase = nestedCoordinator.host.base else {
            return XCTFail("nested customize navigation controller or anchor was never created")
        }

        XCTAssertEqual(outerNav.viewControllers.count, 2)
        XCTAssertEqual(outerNav.children.count, 2)
        XCTAssertGreaterThan(outerNav.children.count, 1)
        XCTAssertEqual(innerNav.viewControllers.count, 1)
        XCTAssertEqual(innerNav.children.count, 1)
        XCTAssertTrue(innerBase.navigationController === innerNav)
        XCTAssertFalse(outerNav.children.contains { $0 === innerBase })
        XCTAssertFalse(innerNav.children.contains { $0 === innerBase })

        nestedCoordinator.route(.push, to: Text("inner-pushed"), id: "inner-pushed")
        awaitHostIdle(of: [nestedCoordinator.host], "innerNav.viewControllers.count == 2 && innerNav.transitionCoordi ...", until: {
            innerNav.viewControllers.count == 2
                && innerNav.transitionCoordinator == nil
                && nestedCoordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(innerNav.viewControllers.count, 2)
        XCTAssertEqual(innerNav.children.count, 2)
        XCTAssertEqual(outerNav.viewControllers.count, 2)
        XCTAssertEqual(outerNav.children.count, 2)

        nestedCoordinator.popToRoot()
        awaitHostIdle(of: [nestedCoordinator.host], "innerNav.viewControllers.count == 1 && innerNav.transitionCoordi ...", until: {
            innerNav.viewControllers.count == 1
                && innerNav.transitionCoordinator == nil
                && nestedCoordinator.stack.value.isEmpty
        }, timeout: 5)
        XCTAssertEqual(innerNav.viewControllers.count, 1)
        XCTAssertEqual(innerNav.children.count, 1)
        XCTAssertEqual(outerNav.viewControllers.count, 2)
        XCTAssertEqual(outerNav.children.count, 2)
        XCTAssertTrue(nestedCoordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    // MARK: - (9) DM1: Embedded child coordinator in root pushes onto parent customize nav

    func testCustomizeNavContainer_embeddedChildInRoot_pushesOntoParentCustomizeNav() {
        let embeddedChild = PlainNavlessCoordinator()
        let parent = EmbeddedChildCustomNavCoordinator(embeddedChild: embeddedChild)
        let hosting = UIHostingController(rootView: parent.view())
        showInWindow(hosting)

        awaitObserved("parent.capturedNavigation != nil && parent.host.base != nil && e ...", timeout: 3, until: {
            parent.capturedNavigation != nil
                && parent.host.base != nil
                && embeddedChild.host.base != nil
                && embeddedChild.host.presentationContext() != nil
        })
        guard let parentNav = parent.capturedNavigation,
              let childBase = embeddedChild.host.base else {
            return XCTFail("parent customize nav or embedded child anchor was never created")
        }

        XCTAssertFalse(parent.host.base === childBase)
        XCTAssertTrue(childBase.navigationController === parentNav)
        XCTAssertTrue(childBase.navigationStackEntry === parentNav.viewControllers.first)
        XCTAssertEqual(parentNav.viewControllers.count, 1)
        NearestNavigationSearchCount.calls = 0

        var builtInDismissed = 0
        embeddedChild.route(.push, to: Text("child-built-in"), id: "child-built-in", onDismiss: {
            builtInDismissed += 1
        })
        awaitHostIdle(of: [embeddedChild.host], "parentNav.viewControllers.count == 2 && parentNav.transitionCoor ...", until: {
            parentNav.viewControllers.count == 2
                && parentNav.transitionCoordinator == nil
                && embeddedChild.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(parentNav.viewControllers.count, 2)
        XCTAssertEqual(embeddedChild.host.records.map(\.route.name), ["child-built-in"])
        XCTAssertTrue(parentNav.topViewController === embeddedChild.host.records.first?.viewController)
        XCTAssertEqual(NearestNavigationSearchCount.calls, 0)

        embeddedChild.popToRoot()
        awaitHostIdle(of: [embeddedChild.host], "parentNav.viewControllers.count == 1 && parentNav.transitionCoor ...", until: {
            parentNav.viewControllers.count == 1
                && parentNav.transitionCoordinator == nil
                && embeddedChild.stack.value.isEmpty
                && embeddedChild.host.presentationContext() != nil
                && builtInDismissed == 1
        }, timeout: 5)
        XCTAssertEqual(parentNav.viewControllers.count, 1)
        XCTAssertEqual(builtInDismissed, 1)
        XCTAssertTrue(embeddedChild.host.records.isEmpty)

        var receivedNavs: [UINavigationController] = []
        var customDismissed = 0
        let customPush = makeCustomPush { receivedNavs.append($0) }

        embeddedChild.route(
            customPush,
            to: Text("child-new-contract"),
            id: "child-new-contract",
            onDismiss: { customDismissed += 1 }
        )
        awaitHostIdle(of: [embeddedChild.host], "parentNav.viewControllers.count == 2 && parentNav.transitionCoor ...", until: {
            parentNav.viewControllers.count == 2
                && parentNav.transitionCoordinator == nil
                && embeddedChild.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(receivedNavs.count, 1)
        XCTAssertTrue(receivedNavs.first === parentNav)
        XCTAssertEqual(parentNav.viewControllers.count, 2)
        XCTAssertEqual(embeddedChild.host.records.map(\.route.name), ["child-new-contract"])
        XCTAssertTrue(parentNav.topViewController === embeddedChild.host.records.first?.viewController)
        XCTAssertEqual(NearestNavigationSearchCount.calls, 0)

        embeddedChild.popToRoot()
        awaitHostIdle(of: [embeddedChild.host], "parentNav.viewControllers.count == 1 && parentNav.transitionCoor ...", until: {
            parentNav.viewControllers.count == 1
                && parentNav.transitionCoordinator == nil
                && embeddedChild.stack.value.isEmpty
                && customDismissed == 1
        }, timeout: 5)
        XCTAssertEqual(parentNav.viewControllers.count, 1)
        XCTAssertEqual(customDismissed, 1)
        XCTAssertTrue(embeddedChild.host.records.isEmpty)
        XCTAssertTrue(parent.failures.isEmpty)
        XCTAssertTrue(embeddedChild.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    // MARK: - (10) DH7: FloatingPanelRoot-style customize container inside outer navigation

    func testFloatingPanelStyleCustomize_insideOuterNavigation_pushesPopsAndSwitchesRoot() {
        let outerRoot = UIViewController()
        let outerNav = UINavigationController(rootViewController: outerRoot)
        showInWindow(outerNav)

        let coordinator = RootSwitchingFloatingPanelCoordinator()
        let coordinatorHosting = UIHostingController(rootView: coordinator.view())
        outerNav.pushViewController(coordinatorHosting, animated: false)

        awaitHostIdle(of: [coordinator.host], "coordinator.host.base != nil && coordinator.host.base?.navigatio ...", until: {
            coordinator.host.base != nil
                && coordinator.host.base?.navigationController === outerNav
                && coordinator.firstRootAppeared
                && coordinator.host.presentationContext() != nil
                && outerNav.transitionCoordinator == nil
        }, timeout: 3)
        guard let initialBase = coordinator.host.base else {
            return XCTFail("floating panel coordinator anchor was never created")
        }
        // The anchor is this host's source of screen events: a library screen, it reports them
        // itself (R1.6, decided as Q), where it used to be watched by an injected ScreenProbe.
        guard let initialObservation = ScreenLifecycleAttachment.attached(to: initialBase, receiver: coordinator.host),
              !(initialObservation is ScreenProbe) else {
            return XCTFail("host.base never reported its own screen events to this host")
        }

        XCTAssertTrue(initialBase.navigationController === outerNav)
        XCTAssertTrue(initialBase.navigationStackEntry === coordinatorHosting)
        XCTAssertEqual(outerNav.viewControllers.count, 2)
        XCTAssertEqual(outerNav.children.count, 2)
        NearestNavigationSearchCount.calls = 0

        coordinator.route(.push, to: Text("panel-built-in"), id: "panel-built-in")
        awaitHostIdle(of: [coordinator.host], "outerNav.viewControllers.count == 3 && outerNav.transitionCoordi ...", until: {
            outerNav.viewControllers.count == 3
                && outerNav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(outerNav.viewControllers.count, 3)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["panel-built-in"])
        XCTAssertTrue(outerNav.topViewController === coordinator.host.records.first?.viewController)

        var receivedNavs: [UINavigationController] = []
        var customDismissed = 0
        let customPush = makeCustomPush { receivedNavs.append($0) }

        coordinator.route(
            customPush,
            to: Text("panel-new-contract"),
            id: "panel-new-contract",
            onDismiss: { customDismissed += 1 }
        )
        awaitHostIdle(of: [coordinator.host], "outerNav.viewControllers.count == 4 && outerNav.transitionCoordi ...", until: {
            outerNav.viewControllers.count == 4
                && outerNav.transitionCoordinator == nil
                && coordinator.host.records.count == 2
                && coordinator.host.records.allSatisfy { $0.state == .live }
        }, timeout: 5)
        XCTAssertEqual(receivedNavs.count, 1)
        XCTAssertTrue(receivedNavs.first === outerNav)
        XCTAssertEqual(outerNav.viewControllers.count, 4)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["panel-built-in", "panel-new-contract"])
        XCTAssertEqual(NearestNavigationSearchCount.calls, 0)

        coordinator.popLast()
        awaitHostIdle(of: [coordinator.host], "outerNav.viewControllers.count == 3 && outerNav.transitionCoordi ...", until: {
            outerNav.viewControllers.count == 3
                && outerNav.transitionCoordinator == nil
                && coordinator.host.records.count == 1
                && coordinator.host.presentationContext() != nil
                && customDismissed == 1
        }, timeout: 5)
        XCTAssertEqual(outerNav.viewControllers.count, 3)
        XCTAssertEqual(customDismissed, 1)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["panel-built-in"])
        XCTAssertTrue(outerNav.topViewController === coordinator.host.records.first?.viewController)

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "outerNav.viewControllers.count == 2 && outerNav.transitionCoordi ...", until: {
            outerNav.viewControllers.count == 2
                && outerNav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
                && coordinator.host.presentationContext() != nil
        }, timeout: 5)
        XCTAssertEqual(outerNav.viewControllers.count, 2)
        XCTAssertTrue(outerNav.topViewController === coordinatorHosting)
        XCTAssertTrue(coordinator.host.records.isEmpty)
        XCTAssertTrue(coordinator.host.base === initialBase)
        XCTAssertTrue(coordinator.host.base?.navigationController === outerNav)

        coordinator.root(\.second)
        awaitObserved("coordinator.secondRootAppeared && coordinator.hasRoot(\\.second) ...", timeout: 3, until: {
            coordinator.secondRootAppeared
                && coordinator.hasRoot(\.second)
                && coordinator.host.presentationContext() != nil
        })
        XCTAssertTrue(coordinator.secondRootAppeared)
        XCTAssertTrue(coordinator.host.base === initialBase)
        XCTAssertTrue(ScreenLifecycleAttachment.attached(to: initialBase, receiver: coordinator.host) === initialObservation)
        XCTAssertTrue(coordinator.host.base?.navigationController === outerNav)

        coordinator.route(.push, to: Text("after-panel-root-switch"), id: "after-panel-root-switch")
        awaitHostIdle(of: [coordinator.host], "outerNav.viewControllers.count == 3 && outerNav.transitionCoordi ...", until: {
            outerNav.viewControllers.count == 3
                && outerNav.transitionCoordinator == nil
                && coordinator.stack.value.first?.state == .live
        }, timeout: 5)
        XCTAssertEqual(outerNav.viewControllers.count, 3)
        XCTAssertEqual(coordinator.host.records.map(\.route.name), ["after-panel-root-switch"])

        coordinator.popToRoot()
        awaitHostIdle(of: [coordinator.host], "outerNav.viewControllers.count == 2 && outerNav.transitionCoordi ...", until: {
            outerNav.viewControllers.count == 2
                && outerNav.transitionCoordinator == nil
                && coordinator.stack.value.isEmpty
        }, timeout: 5)
        XCTAssertEqual(outerNav.viewControllers.count, 2)
        XCTAssertTrue(outerNav.topViewController === coordinatorHosting)
        XCTAssertTrue(coordinator.host.records.isEmpty)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }
}
