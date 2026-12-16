import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
private enum OutsideChainPresentation {
    static func modal(_ title: String, _ style: UIModalPresentationStyle) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in
                let screen = UIHostingController(rootView: content)
                screen.title = title
                screen.modalPresentationStyle = style
                return screen
            },
            present: { parent, screen in parent.present(screen, animated: true) },
            dismiss: { screen in screen.dismiss(animated: true) }
        ))
    }
}

@MainActor
private final class OutsideChainCoordinator: NavigationCoordinatable {
    let stack = NavigationStack<OutsideChainCoordinator>(initial: \.main)
    @Root var main = makeMain
    @Route(OutsideChainPresentation.modal("full", .fullScreen)) var full = makeFull
    @Route(OutsideChainPresentation.modal("share", .pageSheet)) var share = makeShare

    func makeMain() -> some View { Text("car detail") }
    func makeFull() -> some View { Text("full") }
    func makeShare() -> some View { Text("share") }
}

@MainActor
private final class OutsideChainRig {
    let root = UIViewController()
    let window: UIWindow
    let depth: Int
    let animated: Bool
    let navigationContainer: Bool
    private var coordinator: OutsideChainCoordinator?
    private weak var oldCoordinator: OutsideChainCoordinator?
    private weak var oldHost: UIViewController?
    var fullDismiss = 0
    var shareDismiss = 0
    var dismissOrder: [String] = []
    var dismissCompleted = false
    var attached = false
    var detached = false
    /// Called after each `onDismiss` of the old chain has been recorded.
    private var onDismissRecorded: (() -> Void)?

    init(depth: Int, animated: Bool, navigationContainer: Bool = false) throws {
        self.depth = depth
        self.animated = animated
        self.navigationContainer = navigationContainer
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        root.title = "home"
        window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.loadViewIfNeeded()
        let root = self.root
        Await.awaitObserved("the root reached a window", timeout: 3) { root.viewIfLoaded?.window != nil }
    }

    private func frontmost() -> UIViewController {
        var current = root
        while let next = current.presentedViewController { current = next }
        return current
    }

    private func stable(_ controller: UIViewController) -> Bool {
        controller.viewIfLoaded?.window != nil && !controller.isBeingPresented
            && controller.transitionCoordinator == nil
    }

    func present() {
        let coordinator = OutsideChainCoordinator()
        let host = UIHostingController(rootView: coordinator.view())
        host.title = "car detail"
        host.modalPresentationStyle = .fullScreen
        self.coordinator = coordinator
        oldCoordinator = coordinator
        oldHost = host
        let presented: UIViewController = navigationContainer
            ? UINavigationController(rootViewController: host) : host
        root.present(presented, animated: false)
        Await.awaitObserved("the presented host is stable", timeout: 3) { self.stable(host) }
        guard stable(host) else { return }

        coordinator.route(to: \.full, onDismiss: { [weak self] in
            self?.fullDismiss += 1
            self?.dismissOrder.append("full")
            self?.onDismissRecorded?()
        })
        Await.awaitHostIdle(of: [coordinator.host], "the full route is frontmost and stable",
                             until: { self.frontmost().title == "full" && self.stable(self.frontmost()) },
                             timeout: 3)
        guard frontmost().title == "full", stable(frontmost()) else { return }
        if depth == 2 {
            coordinator.route(to: \.share, onDismiss: { [weak self] in
                self?.shareDismiss += 1
                self?.dismissOrder.append("share")
                self?.onDismissRecorded?()
            })
            Await.awaitHostIdle(of: [coordinator.host], "the share route is frontmost and stable",
                                 until: { self.frontmost().title == "share" && self.stable(self.frontmost()) },
                                 timeout: 3)
        }
        attached = frontmost().title == (depth == 2 ? "share" : "full") && stable(frontmost())
    }

    func dismissFromOutside() {
        guard let host = oldHost else { return }
        let presenter = navigationContainer ? root : host.presentingViewController
        guard let presenter else { return }
        coordinator = nil
        Await.awaitCallback("UIKit completed the outside dismissal", timeout: 3) { fulfill in
            presenter.dismiss(animated: animated) { [weak self] in
                self?.dismissCompleted = true
                fulfill()
            }
        }
        detached = presenter.presentedViewController == nil
    }

    /// The old chain reports its `onDismiss`es (deepest first) once UIKit has dismissed it from outside,
    /// and then reports nothing more. No route or other navigation may reconcile the host meanwhile.
    func awaitDismissReports() {
        let expected = attached ? depth : 0
        Await.awaitCallback("the old chain reported \(expected) onDismiss", timeout: 3) { fulfill in
            if dismissOrder.count >= expected { fulfill(); return }
            onDismissRecorded = { [weak self] in
                guard let self, self.dismissOrder.count >= expected else { return }
                self.onDismissRecorded = nil
                fulfill()
            }
        }
        // Inverted, no sentinel: the old coordinator was released (`coordinator = nil`) and its host is gone, so there is
        // no host to route a sentinel on.
        Await.awaitNothingMoreObserved("the old chain reports each onDismiss exactly once", for: 0.3) { [weak self] in
            guard let self else { return false }
            return self.fullDismiss > 1 || self.shareDismiss > (self.depth == 2 ? 1 : 0)
                || self.dismissOrder.count > expected
        }
    }

    var hostReleased: Bool { oldHost == nil }
    var coordinatorReleased: Bool { oldCoordinator == nil }

    func waitForRelease() {
        Await.awaitObserved("the old host and coordinator were released", timeout: 3) {
            self.hostReleased && self.coordinatorReleased
        }
    }

    func record(_ mode: String) {
        print("OUTSIDE_CHAIN_EVENT depth=\(depth) animated=\(animated) mode=\(mode) attached=\(attached) dismissCompleted=\(dismissCompleted) detached=\(detached) full=\(fullDismiss) share=\(shareDismiss) order=\(dismissOrder.joined(separator: ",")) hostReleased=\(hostReleased) coordinatorReleased=\(coordinatorReleased)")
    }

    func finish() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

@MainActor
final class OutsidePresentationChainTests: XCTestCase {
    private func check(_ rig: OutsideChainRig, mode: String, checkRelease: Bool) {
        rig.record(mode)
        XCTAssertTrue(rig.attached, "the old chain must appear before dismissal")
        XCTAssertTrue(rig.dismissCompleted, "UIKit must complete the outside dismissal")
        XCTAssertTrue(rig.detached, "the old chain must leave its presenter")
        XCTAssertEqual(rig.fullDismiss, 1, "full onDismiss must arrive before any new navigation")
        XCTAssertEqual(rig.shareDismiss, rig.depth == 2 ? 1 : 0,
                       "share onDismiss must arrive exactly once before any new navigation")
        XCTAssertEqual(rig.dismissOrder, rig.depth == 2 ? ["share", "full"] : ["full"],
                       "onDismiss order must remain deepest first")
        if checkRelease {
            XCTAssertTrue(rig.hostReleased, "the old host must be released after the event pool drains")
            XCTAssertTrue(rig.coordinatorReleased, "the old coordinator must be released after the event pool drains")
        }
        rig.finish()
    }

    private func run(depth: Int, animated: Bool, eventPool: Bool,
                     navigationContainer: Bool = false) throws {
        let rig = try OutsideChainRig(depth: depth, animated: animated,
                                      navigationContainer: navigationContainer)
        if eventPool {
            // Hypothesis: XCTest may keep autoreleased objects until a test ends;
            // app UI events usually drain their own autorelease pool.
            autoreleasepool {
                rig.present()
                rig.dismissFromOutside()
            }
        } else {
            rig.present()
            rig.dismissFromOutside()
        }
        rig.awaitDismissReports()
        if eventPool && !animated { rig.waitForRelease() }
        check(rig, mode: eventPool ? "event-pool" : "run-loop-only",
              checkRelease: eventPool && !animated)
    }

    func testOneRouteOutsideDismissBeforeNavigation() throws {
        try run(depth: 1, animated: false, eventPool: false)
    }

    func testTwoRoutesOutsideDismissBeforeNavigation() throws {
        try run(depth: 2, animated: false, eventPool: false)
    }

    func testOneRouteOutsideDismissReleasesAfterEventPool() throws {
        try run(depth: 1, animated: false, eventPool: true)
    }

    func testTwoRoutesOutsideDismissReleasesAfterEventPool() throws {
        try run(depth: 2, animated: false, eventPool: true)
    }

    func testOneRouteAnimatedOutsideDismissAfterEventPool() throws {
        try run(depth: 1, animated: true, eventPool: true)
    }

    func testTwoRoutesAnimatedOutsideDismissAfterEventPool() throws {
        try run(depth: 2, animated: true, eventPool: true)
    }

    // Each sequence uses a fresh coordinator per case; the target position is
    // explicit rather than relying on XCTest's method ordering.
    func testTwoFalseAlone() throws {
        try run(depth: 2, animated: false, eventPool: true)
    }

    func testTwoFalseFirst() throws {
        try run(depth: 2, animated: false, eventPool: true)
        try run(depth: 1, animated: true, eventPool: true)
    }

    func testTwoFalseLast() throws {
        try run(depth: 1, animated: true, eventPool: true)
        try run(depth: 1, animated: false, eventPool: true)
        try run(depth: 2, animated: true, eventPool: true)
        try run(depth: 2, animated: false, eventPool: true)
    }

    func testTwoFalseAfterAnimated() throws {
        try run(depth: 2, animated: true, eventPool: true)
        try run(depth: 2, animated: false, eventPool: true)
    }

    func testPresentedNavigationControllerRootOutsideDismiss() throws {
        try run(depth: 2, animated: false, eventPool: true, navigationContainer: true)
    }
}
