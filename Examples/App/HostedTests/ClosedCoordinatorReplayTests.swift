import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
private enum ReplayPresentation {
    static func modal() -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in
                let screen = UIHostingController(rootView: content)
                screen.title = "replay-child"
                screen.modalPresentationStyle = .fullScreen
                return screen
            },
            present: { parent, screen in parent.present(screen, animated: false) },
            dismiss: { screen in screen.dismiss(animated: false) }
        ))
    }

    static func push() -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in
                let screen = UIHostingController(rootView: content)
                screen.title = "replay-child"
                return screen
            },
            present: { parent, screen in
                let navigation = parent.navigationController ?? (parent as? UINavigationController)
                navigation?.pushViewController(screen, animated: false)
            },
            dismiss: { screen in _ = screen.navigationController?.popViewController(animated: false) }
        ))
    }
}

@MainActor
private final class ReplayChild: NavigationCoordinatable {
    let stack = NavigationStack<ReplayChild>(initial: \.main)
    @Root var main = makeMain

    func makeMain() -> some View { Text("replay-child") }
}

@MainActor
private final class ReplayRoot: NavigationCoordinatable {
    let stack = NavigationStack<ReplayRoot>(initial: \.main)
    @Root var main = makeMain
    @Route(ReplayPresentation.modal()) var modalChild = makeModalChild
    @Route(ReplayPresentation.push()) var pushedChild = makePushedChild
    var child: ReplayChild?

    func makeMain() -> some View { Text("replay-root") }
    func makeModalChild() -> ReplayChild {
        let value = ReplayChild()
        child = value
        return value
    }
    func makePushedChild() -> ReplayChild {
        let value = ReplayChild()
        child = value
        return value
    }
}

@MainActor
final class ClosedCoordinatorReplayTests: XCTestCase {
    private var reports: [String] = []
    private var assertions: [String] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?

    override func setUp() {
        super.setUp()
        reports = []
        assertions = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        PresentationMisuse.assertHandler = { [unowned self] message in self.assertions.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.reports.append(message) }
    }

    override func tearDown() {
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }
    private enum Shape: String {
        case parentlessModal, parentlessPush, parentedModal, parentedPush
    }

    private func settle(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func event(_ fields: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        print("REPLAY_EVENT " + String(decoding: data, as: UTF8.self))
        fflush(stdout)
    }

    private func run(_ shape: Shape) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let root = ReplayRoot()
        let rootScreen = UIHostingController(rootView: root.view())
        rootScreen.title = "replay-root"
        let navigation = UINavigationController(rootViewController: rootScreen)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()
        settle { rootScreen.viewIfLoaded?.window != nil }

        var child: ReplayChild
        var childScreen: UIViewController?
        switch shape {
        case .parentlessModal, .parentlessPush:
            child = ReplayChild()
            let screen = UIHostingController(rootView: child.view())
            screen.title = "replay-child"
            childScreen = screen
            if shape == .parentlessModal {
                screen.modalPresentationStyle = .fullScreen
                navigation.present(screen, animated: false)
                settle { screen.presentingViewController != nil && screen.viewIfLoaded?.window != nil }
            } else {
                navigation.pushViewController(screen, animated: false)
                settle { navigation.topViewController === screen && screen.viewIfLoaded?.window != nil }
            }
        case .parentedModal:
            root.route(to: \.modalChild)
            settle { root.child != nil && root.stack.currentRoute != -1 && root.child?.parent != nil }
            child = try XCTUnwrap(root.child)
        case .parentedPush:
            root.route(to: \.pushedChild)
            settle { root.child != nil && root.stack.currentRoute != -1 && root.child?.parent != nil }
            child = try XCTUnwrap(root.child)
        }

        let attached = child.parent != nil
        let initialVisible: Bool
        switch shape {
        case .parentlessModal: initialVisible = childScreen?.presentingViewController != nil
        case .parentlessPush: initialVisible = navigation.topViewController === childScreen
        case .parentedModal, .parentedPush: initialVisible = root.stack.currentRoute != -1
        }
        event(["id": shape.rawValue, "stage": "attached", "parent_type": child.parent.map { String(describing: type(of: $0)) } ?? "nil", "attached": attached, "visible": initialVisible, "root_route": root.stack.currentRoute, "nav_count": navigation.viewControllers.count])
        XCTAssertTrue(initialVisible, "\(shape.rawValue) never became visible")

        var action1 = 0
        var action2 = 0
        child.dismissCoordinator { action1 += 1 }
        let closed: () -> Bool = {
            switch shape {
            case .parentlessModal: return childScreen?.presentingViewController == nil && navigation.presentedViewController == nil
            case .parentlessPush: return navigation.topViewController === rootScreen && navigation.viewControllers.count == 1
            case .parentedModal, .parentedPush: return root.stack.currentRoute == -1
            }
        }
        settle { closed() && action1 > 0 }
        let firstReady = closed() && action1 > 0
        event(["id": shape.rawValue, "stage": "first_close", "action1": action1, "closed": closed(), "ready_for_replay": firstReady, "parent_type": child.parent.map { String(describing: type(of: $0)) } ?? "nil", "root_route": root.stack.currentRoute, "nav_count": navigation.viewControllers.count])
        guard firstReady else {
            event(["id": shape.rawValue, "stage": "replay_not_reached", "reason": "first close or action incomplete after 5 seconds"])
            window.isHidden = true
            window.rootViewController = nil
            XCTFail("\(shape.rawValue) first close or action incomplete after 5 seconds")
            return
        }
        XCTAssertEqual(action1, 1, "first close runs its action once")
        XCTAssertTrue(reports.isEmpty, "first close is valid")
        XCTAssertTrue(assertions.isEmpty, "first close does not assert")

        child.dismissCoordinator { action2 += 1 }
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        event(["id": shape.rawValue, "stage": "replay", "action1": action1, "action2": action2, "observer": reports.count, "assertions": assertions.count, "closed": closed(), "parent_type": child.parent.map { String(describing: type(of: $0)) } ?? "nil", "root_route": root.stack.currentRoute, "nav_count": navigation.viewControllers.count])
        XCTAssertEqual(action1, 1, "replay must not rerun the first action")
        XCTAssertEqual(action2, 0, "replay must not run another action")
        XCTAssertEqual(reports.count, 1, "replay reports once to PresentationMisuse observer")
        XCTAssertTrue(assertions.isEmpty, "a double tap must not cause a DEBUG assertion")
        XCTAssertTrue(closed(), "replay must leave the screen closed")
        window.isHidden = true
        window.rootViewController = nil
    }

    func testParentlessModal() throws { try run(.parentlessModal) }
    func testParentlessPush() throws { try run(.parentlessPush) }
    func testParentedModal() throws { try run(.parentedModal) }
    func testParentedPush() throws { try run(.parentedPush) }
}
