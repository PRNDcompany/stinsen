import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

// Source-shaped copies from heydealer-ios-library@328ba45d27. This test target cannot
// import the customer lib; the exact copied branches are named at each declaration.
@MainActor
private enum Lib6Presentation {
    static func modal(_ title: String) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in
                let controller = UIHostingController(rootView: content)
                controller.title = title
                controller.modalPresentationStyle = .fullScreen
                return controller
            },
            present: { parent, controller in parent.present(controller, animated: false) },
            dismiss: { controller in controller.dismiss(animated: false) }
        ))
    }

    static func push(_ title: String) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in
                let controller = UIHostingController(rootView: content)
                controller.title = title
                return controller
            },
            present: { parent, controller in
                (parent.navigationController ?? parent as? UINavigationController)?
                    .pushViewController(controller, animated: false)
            },
            dismiss: { controller in controller.navigationController?.popViewController(animated: false) }
        ))
    }
}

// DismissCoordinatable.swift:8-25, 91-125. The app-specific dismissMode modifier
// is represented by an explicit handler; the parent branches are copied verbatim.
@MainActor
private protocol Lib6DismissCoordinatable: AnyObject {
    var dismissHandler: ((_ completion: (() -> Void)?) -> Void)? { get set }
    func dismissCoordinator(_ action: (() -> Void)?)
}

private extension Lib6DismissCoordinatable where Self: Coordinatable {
    func lib6Dismiss(_ action: (() -> Void)?) {
        guard let parent else {
            dismissHandler?(action)
            return
        }
        if let container = parent as? Lib6ContainerCoordinatable {
            container.dismissCoordinator(action)
        } else {
            parent.dismissChild(coordinator: self, action: action)
        }
    }
}

// ContainerCoordinatable.swift:8-14.
@MainActor
private protocol Lib6ContainerCoordinatable: Lib6DismissCoordinatable {}

private extension Lib6ContainerCoordinatable where Self: Coordinatable {
    func dismissChild<T: Coordinatable>(coordinator: T, action: (() -> Void)?) {
        parent?.dismissChild(coordinator: self, action: action)
    }
}

@MainActor
private final class Lib6Leaf: NavigationCoordinatable, Lib6DismissCoordinatable {
    let stack = CoordinatorStack<Lib6Leaf>(initial: \.root)
    @Root var root = makeRoot
    @Route(Lib6Presentation.push("detail")) var detail = makeDetail
    var dismissHandler: ((_ completion: (() -> Void)?) -> Void)?
    var appeared = 0
    let name: String
    init(_ name: String) { self.name = name }
    func dismissCoordinator(_ action: (() -> Void)?) { lib6Dismiss(action) }
    func makeRoot() -> some View {
        Text(name).onAppear { [weak self] in self?.appeared += 1 }
    }
    func makeDetail() -> some View { Text("detail") }
}

// ReplaceCoordinator.swift:8-53 and ReplaceCoordinatorView.swift:9-27.
// TransitionGroup visual effects are omitted; the root parent and .id swap are kept.
@MainActor
private final class Lib6ReplaceCoordinator: Coordinatable, Lib6ContainerCoordinatable, ChildCoordinatorExposing {
    weak var parent: ChildDismissable?
    var root: AnyCoordinator
    @Published var replacementID = UUID()
    var dismissHandler: ((_ completion: (() -> Void)?) -> Void)?
    var childCoordinators: [AnyObject] { [root.baseObject] }

    init(_ child: Lib6Leaf) {
        root = AnyCoordinator(child)
        root.parent = self
    }
    func dismissCoordinator(_ action: (() -> Void)?) { lib6Dismiss(action) }
    func view() -> AnyView { AnyView(Lib6ReplaceView(coordinator: self)) }
    func replace(_ child: Lib6Leaf) {
        root = AnyCoordinator(child)
        root.parent = self
        replacementID = UUID()
    }
}

private struct Lib6ReplaceView: View {
    @ObservedObject var coordinator: Lib6ReplaceCoordinator
    var body: some View {
        coordinator.root.view().id(coordinator.replacementID)
    }
}

// HiddenNavigationCoordinator.swift:8-29. The pinned HiddenNavigationView's
// UIKit representable is copied below to expose its inner UINavigationController.
private struct Lib6HiddenNavigation<Content: View>: UIViewControllerRepresentable {
    let content: Content
    let capture: (UINavigationController) -> Void
    func makeUIViewController(context: Context) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: UIHostingController(rootView: content))
        capture(navigation)
        return navigation
    }
    func updateUIViewController(_ navigation: UINavigationController, context: Context) {
        (navigation.viewControllers.first as? UIHostingController<Content>)?.rootView = content
    }
}

@MainActor
private final class Lib6HiddenNavigationCoordinator: Coordinatable, ChildCoordinatorExposing {
    weak var parent: ChildDismissable?
    let root: AnyCoordinator
    weak var navigation: UINavigationController?
    var childCoordinators: [AnyObject] { [root.baseObject] }
    init(_ child: Lib6Leaf) {
        root = AnyCoordinator(child)
        root.parent = self
    }
    func view() -> AnyView {
        AnyView(Lib6HiddenNavigation(content: root.view()) { [weak self] in self?.navigation = $0 }
            .ignoresSafeArea())
    }
    func dismissChild<T: Coordinatable>(coordinator: T, action: (() -> Void)?) {
        parent?.dismissChild(coordinator: self, action: action)
    }
}

// EmptyCoordinator.swift:8-21; old NavigationStack becomes CoordinatorStack.
@MainActor
private final class Lib6EmptyCoordinator<Content: View>: NavigationCoordinatable {
    let stack = CoordinatorStack<Lib6EmptyCoordinator>(initial: \.root)
    @Root var root = makeRoot
    let content: () -> Content
    init(content: @escaping () -> Content) { self.content = content }
    func makeRoot() -> some View { content() }
}

// ConcurrencyCoordinatable.swift:24-58. SafeThrowingContinuation is a CoreUtil
// wrapper, so CheckedContinuation preserves its route/onDismiss/popLast calls.
@MainActor
private final class Lib6ConcurrencyCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<Lib6ConcurrencyCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(Lib6Presentation.modal("result")) var result = makeResult
    var dismissCallbacks = 0
    func makeRoot() -> some View { Text("root") }
    func makeResult() -> some View { Text("result") }
    func routeAwaitResult() async throws -> String {
        let result: String = try await withCheckedThrowingContinuation { continuation in
            route(to: \.result, onDismiss: {
                self.dismissCallbacks += 1
                continuation.resume(throwing: CancellationError())
            })
        }
        popLast(nil)
        return result
    }
}

@MainActor
private final class Lib6RouteOwner: NavigationCoordinatable {
    let stack = CoordinatorStack<Lib6RouteOwner>(initial: \.root)
    @Root var root = makeRoot
    @Route(Lib6Presentation.modal("leaf")) var leaf = makeLeaf
    @Route(Lib6Presentation.modal("container")) var container = makeContainer
    let leafInstance = Lib6Leaf("leaf")
    lazy var containerInstance = Lib6ReplaceCoordinator(Lib6Leaf("container leaf"))
    func makeRoot() -> some View { Text("root") }
    func makeLeaf() -> Lib6Leaf { leafInstance }
    func makeContainer() -> Lib6ReplaceCoordinator { containerInstance }
}

@MainActor
final class ScenarioLibExtensionHostedTests: XCTestCase {
    private var heldWindow: UIWindow?

    override func tearDown() {
        heldWindow?.isHidden = true
        heldWindow = nil
        super.tearDown()
    }
    private func show(_ controller: UIViewController) {
        let window = AppHostWindow.make()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.loadViewIfNeeded()
        window.layoutIfNeeded()
        heldWindow = window
    }
    private func finish(_ id: String, _ screens: [String], _ dismissed: Int,
                        _ completed: Int, _ failures: [String]) {
        let fields: [String: Any] = ["case_id": id, "screens": screens,
            "on_dismiss": dismissed, "completion": completed, "failures": failures]
        let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        print("SCENARIO_EVENT " + String(decoding: data, as: UTF8.self))
        XCTAssertTrue(failures.isEmpty, "\(id): \(failures.joined(separator: "; "))")
    }

    func testLibDismiss_parentRouteClosesOnce() {
        let owner = Lib6RouteOwner()
        show(UIHostingController(rootView: owner.view()))
        owner.route(to: \.leaf)
        Await.awaitHostIdle(of: [owner.host], "the route is live", until: { owner.host.records.last?.state == .live })
        let arrived = owner.host.records.last?.viewController?.title == "leaf"
        var completed = 0
        if arrived { owner.leafInstance.dismissCoordinator { completed += 1 } }
        Await.awaitHostIdle(of: [owner.host], "the route closed and completed once", until: { owner.host.records.isEmpty && completed == 1 })
        var failures: [String] = []
        if !arrived { failures.append("leaf did not arrive") }
        if !owner.host.records.isEmpty { failures.append("leaf did not close") }
        if completed != 1 { failures.append("completion=\(completed)") }
        finish("LIB-DISMISS", ["root", arrived ? "leaf" : "missing", "root"], 0, completed, failures)
    }

    func testLibContainer_childCloseDelegatesToOwner() {
        let owner = Lib6RouteOwner()
        show(UIHostingController(rootView: owner.view()))
        owner.route(to: \.container)
        Await.awaitHostIdle(of: [owner.host], "the route is live", until: { owner.host.records.last?.state == .live })
        let arrived = owner.host.records.last?.viewController?.title == "container"
        var completed = 0
        let child = owner.containerInstance.root.unwrap(Lib6Leaf.self)
        if arrived { child?.dismissCoordinator { completed += 1 } }
        Await.awaitHostIdle(of: [owner.host], "the route closed and completed once", until: { owner.host.records.isEmpty && completed == 1 })
        var failures: [String] = []
        if !arrived { failures.append("container did not arrive") }
        if child?.parent !== owner.containerInstance { failures.append("child parent changed") }
        if !owner.host.records.isEmpty { failures.append("container did not close") }
        if completed != 1 { failures.append("completion=\(completed)") }
        finish("LIB-CONTAINER", ["root", arrived ? "container" : "missing", "root"], 0, completed, failures)
    }

    func testLibReplace_newRootRendersAndOwnsChild() {
        let first = Lib6Leaf("first")
        let shell = Lib6ReplaceCoordinator(first)
        show(UIHostingController(rootView: shell.view()))
        Await.awaitObserved("the first root appeared") { first.appeared > 0 }
        let second = Lib6Leaf("second")
        shell.replace(second)
        Await.awaitObserved("the replacement appeared") { second.appeared > 0 }
        var failures: [String] = []
        if first.appeared == 0 { failures.append("first root did not appear") }
        if second.appeared == 0 { failures.append("replacement did not appear") }
        if second.parent !== shell { failures.append("replacement parent missing") }
        if shell.childCoordinators.first !== second { failures.append("child exposure not updated") }
        finish("LIB-REPLACE", ["first", second.appeared > 0 ? "second" : "missing"], 0, 0, failures)
    }

    func testLibHiddenNavigation_childPushUsesInnerNavigation() {
        let child = Lib6Leaf("hidden root")
        let shell = Lib6HiddenNavigationCoordinator(child)
        show(UIHostingController(rootView: shell.view()))
        Await.awaitObserved("the inner navigation shows the hidden root") { shell.navigation?.viewControllers.count == 1 && child.appeared > 0 }
        child.route(to: \.detail)
        Await.awaitHostIdle(of: [child.host], "the inner push arrived", until: { shell.navigation?.viewControllers.count == 2 })
        var failures: [String] = []
        if shell.navigation?.viewControllers.count != 2 { failures.append("inner push missing") }
        if child.parent !== shell { failures.append("hidden child parent missing") }
        if shell.childCoordinators.first !== child { failures.append("hidden child not exposed") }
        finish("LIB-HIDDEN", ["hidden root", shell.navigation?.viewControllers.count == 2 ? "detail" : "missing"], 0, 0, failures)
    }

    func testLibEmpty_rootContentAppears() {
        var appeared = 0
        let empty = Lib6EmptyCoordinator {
            Text("external content").onAppear { appeared += 1 }
        }
        show(UIHostingController(rootView: empty.view()))
        Await.awaitObserved("the root content appeared once") { appeared == 1 }
        finish("LIB-EMPTY", [appeared == 1 ? "external content" : "missing"], 0, 0,
               appeared == 1 ? [] : ["root content did not appear once"])
    }

    func testLibConcurrency_dismissResumesCancellationOnce() {
        let coordinator = Lib6ConcurrencyCoordinator()
        show(UIHostingController(rootView: coordinator.view()))
        var cancelled = 0
        let task = Task { @MainActor in
            do { _ = try await coordinator.routeAwaitResult() }
            catch is CancellationError { cancelled += 1 }
            catch {}
        }
        Await.awaitHostIdle(of: [coordinator.host], "the result route is live", until: { coordinator.host.records.last?.state == .live })
        let arrived = coordinator.host.records.last?.viewController?.title == "result"
        if arrived { coordinator.popLast(nil) }
        Await.awaitHostIdle(of: [coordinator.host], "the dismissal resumed the continuation", until: { cancelled == 1 })
        var failures: [String] = []
        if !arrived { failures.append("result did not arrive") }
        if cancelled != 1 { failures.append("cancellation resumes=\(cancelled)") }
        if coordinator.dismissCallbacks != 1 { failures.append("onDismiss=\(coordinator.dismissCallbacks)") }
        if !coordinator.host.records.isEmpty { failures.append("result still recorded") }
        finish("LIB-CONCURRENCY", ["root", arrived ? "result" : "missing", "root"],
               coordinator.dismissCallbacks, cancelled, failures)
        task.cancel()
    }
}
