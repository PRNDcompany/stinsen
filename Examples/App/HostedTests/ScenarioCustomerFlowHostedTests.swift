import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

// An app/lib shaped custom presentation. UIKit owns the actual screen transitions.
@MainActor
private enum CustomerPresentation {
    static var marketSheetMode = false
    static var marketSheetController: UIViewController?
    static var marketSheetClose: (() -> Void)?
    static var contractBankController: UIViewController?
    static func push(_ title: String) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in
                let screen = UIHostingController(rootView: content)
                screen.title = title
                return screen
            },
            present: { parent, screen in
                let navigation = parent.navigationController
                    ?? (parent as? UINavigationController)
                    ?? parent.children.first(where: { $0 is UINavigationController || $0.navigationController != nil })
                        .flatMap { ($0 as? UINavigationController) ?? $0.navigationController }
                navigation?.pushViewController(screen, animated: false)
            },
            dismiss: { screen in
                guard let navigation = screen.navigationController else { return }
                guard navigation.viewControllers.count > 1 else {
                    screen.dismiss(animated: false)
                    return
                }
                guard let index = navigation.viewControllers.firstIndex(of: screen) else {
                    navigation.popViewController(animated: false)
                    return
                }
                navigation.popToViewController(navigation.viewControllers[max(0, index - 1)], animated: false)
            }
        ))
    }

    static func present(_ title: String, style: UIModalPresentationStyle) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, dismiss in
                let screen = UIHostingController(rootView: content)
                screen.title = title
                screen.modalPresentationStyle = style
                if marketSheetMode && (title == "sheet" || title == "pan") {
                    marketSheetController = screen
                    marketSheetClose = dismiss
                }
                if title == "bank" { contractBankController = screen }
                return screen
            },
            present: { parent, screen in parent.present(screen, animated: false) },
            dismiss: { screen in screen.dismiss(animated: false) }
        ))
    }
}

@MainActor
private final class CustomerCoordinator: NavigationCoordinatable {
    let stack = NavigationStack<CustomerCoordinator>(initial: \.root)
    let rootLabel: String
    var rootAppeared = false
    var rootDisappeared = false
    @Root var root = makeRoot
    @Route(CustomerPresentation.push("a")) var a = makeA
    @Route(CustomerPresentation.push("b")) var b = makeB
    @Route(CustomerPresentation.push("c")) var c = makeC
    @Route(CustomerPresentation.present("modal", style: .fullScreen)) var modal = makeModal
    @Route(CustomerPresentation.present("sheet", style: .pageSheet)) var sheet = makeSheet
    @Route(CustomerPresentation.present("popup", style: .overFullScreen)) var popup = makePopup
    @Route(CustomerPresentation.present("pan", style: .pageSheet)) var pan = makePan
    @Route(CustomerPresentation.present("variant", style: .fullScreen)) var variantFull = makeVariant
    @Route(CustomerPresentation.present("variant", style: .pageSheet)) var variantSheet = makeVariant
    @Route(CustomerPresentation.present("child", style: .fullScreen)) var childFlow = makeChildFlow
    @Route(CustomerPresentation.present("picker", style: .pageSheet)) var picker = makePicker
    @Route(CustomerPresentation.present("zoom", style: .fullScreen)) var zoom = makeZoom
    @Route(CustomerPresentation.present("bank", style: .pageSheet)) var bank = makeBank
    @Route(CustomerPresentation.present("contract", style: .fullScreen)) var contract = makeContract
    var pickerCompletion: (() -> Void)?
    var pickerCancel: (() -> Void)?
    var pickerDismisses = 0
    var bankCompletion: (() -> Void)?
    var bankCancel: (() -> Void)?
    var bankDismisses = 0
    init(rootLabel: String = "root") { self.rootLabel = rootLabel }
    func makeRoot() -> some View {
        Text(rootLabel)
            .onAppear { self.rootAppeared = true }
            .onDisappear { self.rootDisappeared = true }
    }
    func makeA() -> some View { Text("a") }
    func makeB() -> some View { Text("b") }
    func makeC() -> some View { Text("c") }
    func makeModal() -> some View { Text("modal") }
    func makeSheet() -> some View { Text("sheet") }
    func makePopup() -> some View { Text("popup") }
    func makePan() -> some View { Text("pan") }
    func makeVariant() -> some View { Text("variant") }
    func makeChildFlow() -> CustomerCoordinator { CustomerCoordinator() }
    func makePicker(_ completion: @escaping () -> Void) -> some View {
        pickerCompletion = completion
        return Text("picker")
    }
    func makeZoom() -> some View { Text("zoom") }
    func makeBank(_ completion: @escaping () -> Void) -> some View {
        bankCompletion = completion
        return Text("bank")
    }
    func makeContract() -> CustomerContractCoordinator { CustomerContractCoordinator() }

    func requestPicker() async -> Bool {
        guard !Task.isCancelled else { return false }
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            var resumed = false
            func resume(_ selected: Bool) {
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: selected)
            }
            pickerCancel = { resume(false) }
            route(to: \.picker, { resume(true) }, onDismiss: { [weak self] in
                self?.pickerDismisses += 1
                resume(false)
            })
        }
        pickerCancel = nil
        popLast()
        return result
    }

    func requestBank() async -> Bool {
        guard !Task.isCancelled else { return false }
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            var resumed = false
            func resume(_ selected: Bool) {
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: selected)
            }
            bankCancel = { resume(false) }
            route(to: \.bank, { resume(true) }, onDismiss: { [weak self] in
                self?.bankDismisses += 1
                resume(false)
            })
        }
        bankCancel = nil
        popLast()
        return result
    }
}

/// The customer contract flow wraps its Stinsen view in a hidden UIKit navigation controller.
@MainActor
private struct CustomerHiddenNavigationView: UIViewControllerRepresentable {
    let root: AnyView
    let onReady: (UINavigationController) -> Void

    func makeUIViewController(context: Context) -> UINavigationController {
        let rootController = UIHostingController(rootView: root)
        let navigation = UINavigationController(rootViewController: rootController)
        navigation.setNavigationBarHidden(true, animated: false)
        onReady(navigation)
        return navigation
    }

    func updateUIViewController(_ navigation: UINavigationController, context: Context) {
        (navigation.viewControllers.first as? UIHostingController<AnyView>)?.rootView = root
        onReady(navigation)
    }
}

@MainActor
private final class CustomerContractCoordinator: NavigationCoordinatable {
    let stack = NavigationStack<CustomerContractCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(CustomerPresentation.push("owner")) var owner = makeOwner
    @Route(CustomerPresentation.push("etc")) var etc = makeEtc
    @Route(CustomerPresentation.present("bank", style: .pageSheet)) var bank = makeBank
    weak var hiddenNavigation: UINavigationController?
    var bankCompletion: (() -> Void)?
    var bankCancel: (() -> Void)?
    var bankDismisses = 0

    func customize(_ view: AnyView) -> AnyView {
        AnyView(CustomerHiddenNavigationView(root: view, onReady: { [weak self] navigation in
            self?.hiddenNavigation = navigation
        }))
    }

    func makeRoot() -> some View { Text("contract-root") }
    func makeOwner() -> some View { Text("owner") }
    func makeEtc() -> some View { Text("etc") }
    func makeBank(_ completion: @escaping () -> Void) -> some View {
        bankCompletion = completion
        return Text("bank")
    }

    func requestBank() async -> Bool {
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            var resumed = false
            func resume(_ selected: Bool) {
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: selected)
            }
            bankCancel = { resume(false) }
            route(to: \.bank, { resume(true) }, onDismiss: { [weak self] in
                self?.bankDismisses += 1
                resume(false)
            })
        }
        bankCancel = nil
        popLast()
        return result
    }
}

@MainActor
private final class CustomerTabs: TabCoordinatable {
    let child = TabChild(startingItems: [
        \CustomerTabs.first, \CustomerTabs.second, \CustomerTabs.third,
        \CustomerTabs.fourth, \CustomerTabs.fifth, \CustomerTabs.sixth,
        \CustomerTabs.seventh
    ])
    @Route(tabItem: tabItem) var first = makeFirst
    @Route(tabItem: tabItem) var second = makeSecond
    @Route(tabItem: tabItem) var third = makeThird
    @Route(tabItem: tabItem) var fourth = makeFourth
    @Route(tabItem: tabItem) var fifth = makeFifth
    @Route(tabItem: tabItem) var sixth = makeSixth
    @Route(tabItem: tabItem) var seventh = makeSeventh
    func makeFirst() -> CustomerCoordinator { CustomerCoordinator() }
    func makeSecond() -> CustomerCoordinator { CustomerCoordinator() }
    func makeThird() -> CustomerCoordinator { CustomerCoordinator() }
    func makeFourth() -> CustomerCoordinator { CustomerCoordinator() }
    func makeFifth() -> CustomerCoordinator { CustomerCoordinator() }
    func makeSixth() -> CustomerCoordinator { CustomerCoordinator() }
    func makeSeventh() -> CustomerCoordinator { CustomerCoordinator() }
    func tabItem(isActive: Bool) -> some View { Text(isActive ? "selected" : "other") }
}

/// The customer app's ReplaceCoordinator boundary, reduced to its observable contract.
@MainActor
private final class CustomerReplacement: Coordinatable, ChildCoordinatorExposing {
    weak var parent: ChildDismissable?
    @Published private(set) var current = CustomerCoordinator(rootLabel: "form")
    @Published private(set) var identity = UUID()
    var childCoordinators: [AnyObject] { [current] }
    init() { current.parent = self }
    func replace(coordinator: CustomerCoordinator, animation: Animation? = nil) {
        coordinator.parent = self
        if let animation {
            withAnimation(animation) {
                current = coordinator
                identity = UUID()
            }
        } else {
            current = coordinator
            identity = UUID()
        }
    }
    func view() -> AnyView { AnyView(CustomerReplacementView(replacement: self)) }
    func dismissChild<T: Coordinatable>(coordinator: T, action: (() -> Void)?) {
        parent?.dismissChild(coordinator: self, action: action)
    }
}

private struct CustomerReplacementView: View {
    @ObservedObject var replacement: CustomerReplacement
    var body: some View {
        ZStack {
            replacement.current.view().id(replacement.identity)
        }
    }
}

@MainActor
private struct CustomerDetailSections: View {
    let owners: CustomerCoordinator
    let recommended: CustomerCoordinator
    let review: CustomerCoordinator
    let identity: UUID

    var body: some View {
        VStack {
            owners.view().id("owners-\(identity)")
            recommended.view().id("recommended-\(identity)")
            review.view().id("review-\(identity)")
        }
    }
}

private actor CustomerAutoPresenter {
    private var pending: [String] = []
    private var continuation: AsyncStream<String>.Continuation?

    func events() -> AsyncStream<String> {
        let pair = AsyncStream<String>.makeStream()
        continuation = pair.continuation
        return pair.stream
    }

    func update() {
        pending = ["legacy-pan", "sheet", "popup"]
        next()
    }

    func next() {
        guard !pending.isEmpty else { return }
        continuation?.yield(pending.removeFirst())
    }
}

@MainActor
private final class CustomerForegroundGate {
    var isForeground = true
    private var pending: (() -> Void)?

    func run(_ action: @escaping () -> Void) {
        if isForeground { action() } else { pending = action }
    }

    func resume() {
        isForeground = true
        let action = pending
        pending = nil
        action?()
    }
}

@MainActor
private enum CustomerTopPresenter {
    static func topMost(from controller: UIViewController) -> UIViewController {
        if let presented = controller.presentedViewController {
            return topMost(from: presented)
        }
        if let navigation = controller as? UINavigationController {
            return navigation.visibleViewController.map(topMost) ?? navigation
        }
        if let tab = controller as? UITabBarController {
            return tab.selectedViewController.map(topMost) ?? tab
        }
        return controller
    }

    static func run(from root: UIViewController, screen: UIViewController) {
        let top = topMost(from: root)
        if top.isBeingDismissed, let presenting = top.presentingViewController {
            // The application presents once the dismissal in flight is over: the transition's own
            // completion says so, then one turn so UIKit has cleared `isBeingDismissed`.
            let present = {
                DispatchQueue.main.async { presenting.present(screen, animated: false) }
            }
            if let transition = top.transitionCoordinator {
                transition.animate(alongsideTransition: nil) { _ in present() }
            } else {
                present()
            }
        } else {
            top.present(screen, animated: false)
        }
    }
}

@MainActor
private protocol CustomerAlertRoutable: AnyObject {
    func routeToAlert(onDismiss: @escaping () -> Void)
}

@MainActor
private final class CustomerAlertRoot: CustomerAlertRoutable {
    private let coordinator: CustomerCoordinator

    init(coordinator: CustomerCoordinator) { self.coordinator = coordinator }

    func routeToAlert(onDismiss: @escaping () -> Void) {
        coordinator.route(to: \.popup, onDismiss: onDismiss)
    }
}

@MainActor
private final class CustomerAlertChild {
    weak var alertRouter: (any CustomerAlertRoutable)?

    init(alertRouter: any CustomerAlertRoutable) { self.alertRouter = alertRouter }

    func reportFailure(onDismiss: @escaping () -> Void) {
        alertRouter?.routeToAlert(onDismiss: onDismiss)
    }
}

@MainActor
private final class CustomerSellStatus: ObservableObject {
    @Published var value = "sell"
}

@MainActor
private struct CustomerSellRoot: View {
    @ObservedObject var status: CustomerSellStatus
    var body: some View { Text(status.value) }
}

@MainActor
private final class CustomerSellCoordinator: NavigationCoordinatable {
    let stack = NavigationStack<CustomerSellCoordinator>(initial: \.root)
    let status = CustomerSellStatus()
    @Root var root = makeRoot
    @Route(CustomerPresentation.push("car")) var car = makeCar
    func makeRoot() -> some View { CustomerSellRoot(status: status) }
    func makeCar() -> some View { Text("car") }
}

@MainActor
private final class CustomerMarketSheetChain {
    let coordinator: CustomerCoordinator
    var isRoot = true
    var onDismiss = 0
    var presented = 0
    private var remaining = [0, 1, 2]

    init(coordinator: CustomerCoordinator) { self.coordinator = coordinator }

    func start() async { await presentNext() }

    private func sheetDismissed() {
        onDismiss += 1
        Task { @MainActor in await presentNext() }
    }

    private func presentNext() async {
        guard !remaining.isEmpty else { return }
        let next = remaining.removeFirst()
        await Task.yield() // source canPresent performs an asynchronous eligibility check
        guard isRoot else {
            remaining.removeAll()
            return
        }
        switch next {
        case 1: coordinator.route(to: \.pan, onDismiss: { self.sheetDismissed() })
        default: coordinator.route(to: \.sheet, onDismiss: { self.sheetDismissed() })
        }
        presented += 1
    }
}

@MainActor
private final class CustomerReplacementHost: NavigationCoordinatable {
    let stack = NavigationStack<CustomerReplacementHost>(initial: \.root)
    @Root var root = makeRoot
    @Route(CustomerPresentation.push("replacement")) var replacement = makeReplacement
    func makeRoot() -> some View { Text("host") }
    func makeReplacement() -> CustomerReplacement { CustomerReplacement() }
}

@MainActor
private final class CustomerRig {
    enum Screen { case a, b, c, modal, sheet, popup, pan, variantFull, variantSheet }
    enum Step {
        case route(Screen), pop, popToRoot, popThen(Screen)
        case externalPresent(String), externalDismiss, externalDismissAll
    }

    let coordinator = CustomerCoordinator()
    let window: UIWindow
    let navigation: UINavigationController
    var screens: [String] = []
    var onDismiss = 0
    var completion = 0
    var failures: [String] = []

    init() {
        let root = UIHostingController(rootView: coordinator.view())
        root.title = "root"
        navigation = UINavigationController(rootViewController: root)
        window = AppHostWindow.make()
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()
        Await.awaitObserved("the root is in the window", timeout: 3) { root.viewIfLoaded?.window != nil }
        snapshot()
    }

    deinit { window.isHidden = true }

    private func presentedChain() -> [UIViewController] {
        var chain: [UIViewController] = []
        var next = navigation.presentedViewController ?? navigation.topViewController?.presentedViewController
        while let screen = next {
            chain.append(screen)
            if let container = screen as? UINavigationController {
                next = container.presentedViewController ?? container.topViewController?.presentedViewController
            } else {
                next = screen.presentedViewController
            }
        }
        return chain
    }

    private var top: UIViewController {
        guard let last = presentedChain().last else { return navigation.topViewController ?? navigation }
        if let container = last as? UINavigationController { return container.topViewController ?? container }
        return last
    }

    var visibleTop: UIViewController { top }

    var topIsSettled: Bool {
        let screen = top
        return screen.viewIfLoaded?.window != nil
            && !screen.isBeingPresented
            && screen.transitionCoordinator == nil
    }

    func hasPresented(_ title: String) -> Bool {
        presentedChain().contains { screen in
            screen.title == title || (screen as? UINavigationController)?.topViewController?.title == title
        }
    }

    func snapshot() {
        let stack = navigation.viewControllers.map { $0.title ?? "?" }.joined(separator: ">")
        var chain: [String] = []
        for screen in presentedChain() {
            if let container = screen as? UINavigationController {
                chain.append(container.viewControllers.map { $0.title ?? "?" }.joined(separator: ">"))
            } else {
                chain.append(screen.title ?? "?")
            }
        }
        screens.append(([stack] + chain).joined(separator: "/"))
    }

    private func route(_ screen: Screen) {
        awaitRouted(screen, after: issueRoute(screen))
    }

    /// Asks the coordinator for `screen` and returns what was on top before. It does not wait, so it can run
    /// inside a completion closure, where the host cannot be idle yet.
    private func issueRoute(_ screen: Screen) -> ObjectIdentifier {
        let previous = ObjectIdentifier(top)
        switch screen {
        case .a: coordinator.route(to: \.a, onDismiss: { self.onDismiss += 1 })
        case .b: coordinator.route(to: \.b, onDismiss: { self.onDismiss += 1 })
        case .c: coordinator.route(to: \.c, onDismiss: { self.onDismiss += 1 })
        case .modal: coordinator.route(to: \.modal, onDismiss: { self.onDismiss += 1 })
        case .sheet: coordinator.route(to: \.sheet, onDismiss: { self.onDismiss += 1 })
        case .popup: coordinator.route(to: \.popup, onDismiss: { self.onDismiss += 1 })
        case .pan: coordinator.route(to: \.pan, onDismiss: { self.onDismiss += 1 })
        case .variantFull: coordinator.route(to: \.variantFull, onDismiss: { self.onDismiss += 1 })
        case .variantSheet: coordinator.route(to: \.variantSheet, onDismiss: { self.onDismiss += 1 })
        }
        return previous
    }

    private func awaitRouted(_ screen: Screen, after previous: ObjectIdentifier) {
        Await.awaitHostIdle(of: [coordinator.host], "the routed screen is on top and settled", until: { ObjectIdentifier(self.top) != previous && self.topIsSettled }, timeout: 3)
        if ObjectIdentifier(top) == previous { failures.append("route \(screen) did not arrive") }
        snapshot()
    }

    func perform(_ steps: [Step]) {
        for step in steps {
            switch step {
            case .route(let screen):
                route(screen)
            case .pop:
                let before = completion
                let previous = ObjectIdentifier(top)
                coordinator.popLast { self.completion += 1 }
                Await.awaitHostIdle(of: [coordinator.host], "the pop completed and the top changed", until: { self.completion > before && ObjectIdentifier(self.top) != previous }, timeout: 3)
                if completion == before { failures.append("pop completion missing") }
                if ObjectIdentifier(top) == previous { failures.append("pop did not remove top screen") }
                snapshot()
            case .popToRoot:
                let before = completion
                coordinator.popToRoot { self.completion += 1 }
                Await.awaitHostIdle(of: [coordinator.host], "popToRoot completed and root is on top", until: { self.completion > before && self.top.title == "root" }, timeout: 3)
                if completion == before { failures.append("popToRoot completion missing") }
                snapshot()
            case .popThen(let screen):
                let before = completion
                // The route is asked for inside the completion; its arrival is awaited after the pop's wait, as the
                // host is not idle while the completion runs.
                var routed: ObjectIdentifier?
                coordinator.popLast { self.completion += 1; routed = self.issueRoute(screen) }
                Await.awaitHostIdle(of: [coordinator.host], "the pop completed", until: { self.completion > before }, timeout: 3)
                if let routed { awaitRouted(screen, after: routed) }
                if completion == before { failures.append("popThenRoute completion missing") }
                snapshot()
            case .externalPresent(let title):
                let screen = UIViewController()
                screen.title = title
                screen.modalPresentationStyle = .pageSheet
                CustomerTopPresenter.run(from: navigation, screen: screen)
                Await.awaitObserved("the external modal is presented and settled", timeout: 3) {
                    screen.presentingViewController != nil && screen.viewIfLoaded?.window != nil
                        && !screen.isBeingPresented && screen.transitionCoordinator == nil
                }
                if screen.presentingViewController == nil { failures.append("external modal missing") }
                snapshot()
            case .externalDismiss:
                let screen = top
                let before = presentedChain().count
                screen.dismiss(animated: false)
                Await.awaitObserved("the external dismissal is over", timeout: 3) {
                    self.presentedChain().count < before
                        && screen.presentingViewController == nil && screen.viewIfLoaded?.window == nil
                }
                if presentedChain().count >= before || screen.presentingViewController != nil {
                    failures.append("external dismissal missing")
                }
                snapshot()
            case .externalDismissAll:
                navigation.dismiss(animated: false)
                Await.awaitObserved("nothing is presented on the navigation", timeout: 3) { self.navigation.presentedViewController == nil }
                snapshot()
            }
        }
    }

    func popToRootForDeepLink() {
        // HomeCoordinator closes external chat first; that service is outside this fixture.
        perform([.externalDismissAll])
        if navigation.presentedViewController != nil {
            failures.append("deep link left external modal open")
        }
        perform([.popToRoot])
    }

    func finish(_ id: String, top expected: String, minimumDismiss: Int) throws {
        Await.awaitHostIdle(of: [coordinator.host], "the dismissals were reported", until: { self.onDismiss >= minimumDismiss }, timeout: 1)
        if onDismiss < minimumDismiss { failures.append("onDismiss \(onDismiss) < \(minimumDismiss)") }
        if top.title != expected { failures.append("top \(top.title ?? "nil") != \(expected)") }
        let event: [String: Any] = [
            "case_id": id, "screens": screens, "on_dismiss": onDismiss,
            "completion": completion, "failures": failures
        ]
        let data = try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys])
        print("SCENARIO_EVENT " + String(decoding: data, as: UTF8.self))
        XCTAssertTrue(failures.isEmpty, "\(id): \(failures.joined(separator: "; "))")
        window.isHidden = true
    }
}

@MainActor
final class ScenarioCustomerFlowHostedTests: XCTestCase {
    private func record(_ id: String, screens: [String], onDismiss: Int = 0,
                        completion: Int = 0, failures: [String]) throws {
        let event: [String: Any] = [
            "case_id": id, "screens": screens, "on_dismiss": onDismiss,
            "completion": completion, "failures": failures
        ]
        let data = try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys])
        print("SCENARIO_EVENT " + String(decoding: data, as: UTF8.self))
        XCTAssertTrue(failures.isEmpty, "\(id): \(failures.joined(separator: "; "))")
    }

    private func scenario(_ id: String, _ steps: [CustomerRig.Step], top: String, dismiss: Int) throws {
        let rig = CustomerRig()
        rig.perform(steps)
        try rig.finish(id, top: top, minimumDismiss: dismiss)
    }

    private func replacementScenario(_ id: String, secondScreen: CustomerRig.Screen) throws {
        // The application pushes a ReplaceCoordinator, then calls replace(coordinator:animation:)
        // when a reservation form advances to its next coordinator.
        let host = CustomerReplacementHost()
        let navigation = UINavigationController(rootViewController: UIHostingController(rootView: host.view()))
        let window = AppHostWindow.make()
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func visibleStack() -> String {
            let stack = navigation.viewControllers.map { $0.title ?? "root" }.joined(separator: ">")
            return stack + (navigation.presentedViewController.map { "/" + ($0.title ?? "modal") } ?? "")
        }
        var screens = [visibleStack()]

        var dismissed = 0
        var completed = 0
        let box = host.route(to: \.replacement, onDismiss: { dismissed += 1 })
        guard let replacement = box.unwrap(CustomerReplacement.self) else {
            try record(id, screens: screens, failures: ["replacement coordinator was not returned"])
            return
        }
        Await.awaitHostIdle(of: [host.host, replacement.current.host], "the replacement child appeared", until: {
            navigation.viewControllers.count == 2 && replacement.current.rootAppeared
                && navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 3)
        let first = replacement.current
        screens.append(visibleStack() + ":" + first.rootLabel)
        let nextLabel: String
        switch secondScreen {
        case .b: nextLabel = "deposit"
        case .modal: nextLabel = "payment"
        default: nextLabel = "next"
        }
        let next = CustomerCoordinator(rootLabel: nextLabel)
        replacement.replace(coordinator: next, animation: .default)
        Await.awaitHostIdle(of: [host.host, first.host, next.host], "the replacement swapped the child", until: { replacement.current === next && first.rootDisappeared && next.rootAppeared }, timeout: 3)
        let oldScreenRemoved = first.rootDisappeared
        let nextArrived = next.rootAppeared && replacement.current === next
        screens.append(visibleStack() + ":" + next.rootLabel)
        next.dismissCoordinator { completed += 1 }
        Await.awaitHostIdle(of: [host.host, next.host], "the replacement closed", until: { navigation.viewControllers.count == 1 && completed == 1 }, timeout: 3)
        screens.append(visibleStack())
        let failures = [
            oldScreenRemoved ? nil : "replacement left old child visible",
            nextArrived ? nil : "replacement child route missing",
            navigation.viewControllers.count == 1 ? nil : "replacement host remained",
            completed == 1 ? nil : "pop completion missing",
            dismissed == 1 ? nil : "replacement onDismiss was not once"
        ].compactMap { $0 }
        try record(id, screens: screens,
                   onDismiss: dismissed, completion: completed, failures: failures)
    }

    func testCustomer_S5_fullScreenTabWindow_returnsToUnderlyingFlow() throws {
        // MarketTabWindowCoordinator owns four tabs in a full-screen window over the home tab.
        let rig = CustomerRig()
        rig.perform([.route(.a)])
        let underlying = rig.navigation.viewControllers.map { $0.title ?? "root" }
        let market = UITabBarController()
        let flows = (0..<4).map { _ in CustomerCoordinator() }
        let tabNavigations = flows.enumerated().map { pair -> UINavigationController in
            let (index, flow) = pair
            let root = UIHostingController(rootView: flow.view())
            root.title = "market\(index)"
            let navigation = UINavigationController(rootViewController: root)
            navigation.tabBarItem = UITabBarItem(title: "market\(index)", image: nil, tag: index)
            return navigation
        }
        market.viewControllers = tabNavigations
        market.modalPresentationStyle = .fullScreen
        Await.awaitCallback("the market tabs are presented", timeout: 3) { fulfill in
            rig.navigation.present(market, animated: false, completion: fulfill)
        }
        var screens = ["home:\(underlying.joined(separator: ">"))", "market:0:market0"]
        market.selectedIndex = 1
        let selected = flows[1]
        var dismissed = 0
        var completed = 0
        selected.route(to: \.b, onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [selected.host], "the tab push arrived", until: { tabNavigations[1].viewControllers.count == 2 }, timeout: 3)
        screens.append("market:1:" + tabNavigations[1].viewControllers.map { $0.title ?? "root" }.joined(separator: ">"))
        selected.popLast { completed += 1 }
        Await.awaitHostIdle(of: [selected.host], "the tab pop completed", until: { tabNavigations[1].viewControllers.count == 1 && completed == 1 }, timeout: 3)
        screens.append("market:1:market1")
        Await.awaitCallback("the market tabs are dismissed", timeout: 3) { fulfill in
            market.dismiss(animated: false) { completed += 1; fulfill() }
        }
        screens.append("home:" + rig.navigation.viewControllers.map { $0.title ?? "root" }.joined(separator: ">"))
        let failures = [
            tabNavigations[1].viewControllers.count == 1 ? nil : "market child remained",
            rig.navigation.viewControllers.map { $0.title ?? "root" } == underlying ? nil : "underlying home tab changed",
            dismissed == 1 ? nil : "market child onDismiss was not once",
            completed == 2 ? nil : "market window completion missing"
        ].compactMap { $0 }
        try record("S5", screens: screens, onDismiss: dismissed,
                   completion: completed, failures: failures)
    }
    func testCustomer_D1_deepLinkClearsOldFlowBeforeNewPush() throws {
        let rig = CustomerRig()
        rig.perform([.route(.a), .route(.b), .route(.sheet)])
        rig.popToRootForDeepLink()
        rig.perform([.route(.c)])
        try rig.finish("D1", top: "c", minimumDismiss: 2)
    }
    func testCustomer_D2_externalDismissOfLayeredModalsAllowsNextRoute() throws {
        let rig = CustomerRig()
        rig.perform([.route(.modal), .route(.sheet), .route(.popup)])
        rig.popToRootForDeepLink()
        rig.perform([.route(.a)])
        try rig.finish("D2", top: "a", minimumDismiss: 3)
    }
    func testCustomer_D3_externalPresenterAndCoordinatorRoutesUseTopContext() throws {
        try scenario("D3", [.externalPresent("external"), .route(.popup), .pop, .externalDismiss, .route(.a)], top: "a", dismiss: 1)
    }
    func testCustomer_SELL1_stateChangeAfterUIKitDismissRetainsPushOrder() throws {
        let sell = CustomerSellCoordinator()
        let root = UIHostingController(rootView: sell.view())
        root.title = "sell"
        let navigation = UINavigationController(rootViewController: root)
        let window = AppHostWindow.make()
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var screens = ["sell"]
        var dismissed = 0
        var completed = 0
        sell.route(to: \.car, onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [sell.host], "the push arrived", until: { navigation.viewControllers.count == 2 }, timeout: 3)
        screens.append(navigation.viewControllers.map { $0.title ?? "root" }.joined(separator: ">"))
        let registration = UIViewController()
        registration.title = "registration"
        Await.awaitCallback("the registration is presented", timeout: 3) { fulfill in
            navigation.topViewController?.present(registration, animated: false, completion: fulfill)
        }
        screens.append("sell>car/registration")
        root.dismiss(animated: false)
        Await.awaitObserved("the registration is dismissed", timeout: 3) { registration.presentingViewController == nil }
        sell.popToRoot { completed += 1 }
        Await.awaitHostIdle(of: [sell.host], "the pop to root completed", until: { navigation.viewControllers.count == 1 && completed == 1 }, timeout: 3)
        sell.status.value = "myCar"
        screens.append(sell.status.value)
        let failures = [
            registration.presentingViewController == nil ? nil : "registration modal remained",
            navigation.viewControllers.count == 1 ? nil : "sell push remained after status swap",
            dismissed == 1 ? nil : "car onDismiss was not once",
            completed == 1 ? nil : "root reset completion missing"
        ].compactMap { $0 }
        try record("SELL1", screens: screens, onDismiss: dismissed,
                   completion: completed, failures: failures)
    }
    func testCustomer_MC2_embeddedCustomPresentationsUnwindInReverse() throws {
        // MyCarViewController embeds ZeroInformationCoordinator's view in a UIKit section.
        let legacy = UIViewController()
        legacy.title = "MyCar"
        legacy.view.backgroundColor = .white
        let embedded = CustomerCoordinator()
        let section = embedded.viewController()
        legacy.addChild(section)
        section.view.frame = legacy.view.bounds
        section.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        legacy.view.addSubview(section.view)
        section.didMove(toParent: legacy)
        let window = AppHostWindow.make()
        window.rootViewController = legacy
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func visibleStack() -> String {
            var titles = ["MyCar"]
            var next = legacy.presentedViewController ?? section.presentedViewController
            while let screen = next {
                if let nav = screen as? UINavigationController {
                    titles.append(nav.topViewController?.title ?? nav.title ?? "modal")
                    next = nav.presentedViewController ?? nav.topViewController?.presentedViewController
                } else {
                    titles.append(screen.title ?? "modal")
                    next = screen.presentedViewController
                }
            }
            return titles.joined(separator: "/")
        }
        var screens = [visibleStack()]
        var dismisses = 0
        var completions = 0
        var refreshes = 0
        embedded.route(to: \.sheet, onDismiss: { dismisses += 1 })
        Await.awaitHostIdle(of: [embedded.host], "the sheet is visible", until: { visibleStack().split(separator: "/").count >= 2 }, timeout: 3)
        let sheetVisible = visibleStack().split(separator: "/").count >= 2
        screens.append(visibleStack())
        embedded.route(to: \.pan, onDismiss: { dismisses += 1 })
        Await.awaitHostIdle(of: [embedded.host], "the pan is visible", until: { visibleStack().split(separator: "/").count >= 3 }, timeout: 3)
        let panVisible = visibleStack().split(separator: "/").count >= 3
        screens.append(visibleStack())
        _ = embedded.route(to: \.childFlow, onDismiss: { dismisses += 1 })
        Await.awaitHostIdle(of: [embedded.host], "the child flow is visible", until: { embedded.stack.isInStack(\CustomerCoordinator.childFlow) && visibleStack().split(separator: "/").count >= 4 }, timeout: 3)
        let childVisible = visibleStack().split(separator: "/").count >= 4
        screens.append(visibleStack())
        refreshes += 1 // application callback to the owning UIKit section
        var unwindFailures: [String] = []
        for step in 1...3 {
            let before = visibleStack()
            let beforeCompletion = completions
            embedded.popLast { completions += 1 }
            Await.awaitHostIdle(of: [embedded.host], "the embedded pop completed and the stack changed", until: { completions > beforeCompletion && visibleStack() != before }, timeout: 3)
            if visibleStack() == before {
                unwindFailures.append("embedded layer \(step) remained visible")
            }
            screens.append(visibleStack())
        }
        let failures = unwindFailures + [
            sheetVisible ? nil : "embedded sheet not visible",
            panVisible ? nil : "embedded pan not visible",
            childVisible ? nil : "embedded child not visible",
            refreshes == 1 ? nil : "UIKit refresh callback missing",
            dismisses == 3 ? nil : "child dismiss count \(dismisses) != 3",
            completions == 3 ? nil : "pop completion count \(completions) != 3",
            section.view.window === window ? nil : "embedded parent anchor detached"
        ].compactMap { $0 }
        try record("MC2", screens: screens,
                   onDismiss: dismisses, completion: completions, failures: failures)
    }
    func testCustomer_MK3_embeddedSectionsPreserveOrderedRoutes() throws {
        // MarketCarDetailScene embeds three CoordinatorContainerView sections in one detail root.
        let owners = CustomerCoordinator()
        let recommended = CustomerCoordinator()
        let review = CustomerCoordinator()
        let host = UIHostingController(rootView: CustomerDetailSections(
            owners: owners, recommended: recommended, review: review, identity: UUID()
        ))
        host.title = "detail"
        let navigation = UINavigationController(rootViewController: host)
        let window = AppHostWindow.make()
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var screens = ["detail"]
        var dismissed = 0
        var completed = 0
        owners.route(to: \.popup, onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [owners.host], "the owners popup arrived", until: { navigation.presentedViewController != nil || host.presentedViewController != nil }, timeout: 3)
        let popupArrived = navigation.presentedViewController != nil || host.presentedViewController != nil
        screens.append(popupArrived ? "detail/owners-popup" : "detail/missing-popup")
        owners.popLast { completed += 1 }
        Await.awaitHostIdle(of: [owners.host], "the popup closed", until: { completed == 1 }, timeout: 3)
        recommended.route(to: \.b, onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [recommended.host], "the recommended push arrived", until: { navigation.viewControllers.count == 2 }, timeout: 3)
        let pushArrived = navigation.viewControllers.count == 2
        screens.append(pushArrived ? "detail>recommended-b" : "detail>missing-b")
        host.rootView = CustomerDetailSections(
            owners: owners, recommended: recommended, review: review, identity: UUID()
        )
        Await.awaitHostIdle(of: [recommended.host], "the refresh left the push in place", until: { navigation.viewControllers.count == 2 }, timeout: 3)
        let survivedRefresh = navigation.viewControllers.count == 2
        screens.append(survivedRefresh ? "detail>recommended-b:refresh" : "detail>lost-b:refresh")
        recommended.popLast { completed += 1 }
        Await.awaitHostIdle(of: [recommended.host], "the recommended pop completed", until: { navigation.viewControllers.count == 1 && completed == 2 }, timeout: 3)
        review.route(to: \.zoom, onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [review.host], "the zoom arrived", until: { navigation.presentedViewController != nil || host.presentedViewController != nil }, timeout: 3)
        let zoomArrived = navigation.presentedViewController != nil || host.presentedViewController != nil
        screens.append(zoomArrived ? "detail/review-zoom" : "detail/missing-zoom")
        review.popLast { completed += 1 }
        Await.awaitHostIdle(of: [review.host], "the zoom closed", until: { completed == 3 }, timeout: 3)
        screens.append("detail")
        let failures = [
            popupArrived ? nil : "owners section popup not visible",
            pushArrived ? nil : "recommended section push not visible",
            survivedRefresh ? nil : "embedded push lost on section refresh",
            zoomArrived ? nil : "review section zoom not visible",
            dismissed == 3 ? nil : "embedded route onDismiss count \(dismissed) != 3",
            completed == 3 ? nil : "embedded route completion count \(completed) != 3"
        ].compactMap { $0 }
        try record("MK3", screens: screens, onDismiss: dismissed,
                   completion: completed, failures: failures)
    }
    func testCustomer_PU1_replacementClosesOldChildrenBeforeNextFlow() throws {
        try replacementScenario("PU1", secondScreen: .b)
    }
    func testCustomer_PU2_secondReplacementStartsWithoutOldScreen() throws {
        try replacementScenario("PU2", secondScreen: .modal)
    }
    func testCustomer_PU5_twoPresentationVariantsNeverCoexist() throws {
        // PurchasedCarList declares full-screen and modal routes with the same make function.
        try scenario("PU5", [.route(.variantFull), .pop, .route(.variantSheet), .pop], top: "root", dismiss: 2)
    }
    func testCustomer_TI1_loadingDismissCompletesBeforeResultPush() throws {
        let rig = CustomerRig()
        let foreground = CustomerForegroundGate()
        rig.perform([.route(.pan)])
        let before = rig.screens.count
        foreground.isForeground = false
        foreground.run { rig.perform([.popThen(.a)]) }
        if rig.screens.count != before { rig.failures.append("background route ran before foreground") }
        foreground.resume()
        try rig.finish("TI1", top: "a", minimumDismiss: 1)
    }
    func testCustomer_TI3_popupLoadingDismissCompletesBeforeFailureSheet() throws {
        let rig = CustomerRig()
        let foreground = CustomerForegroundGate()
        rig.perform([.route(.popup)])
        let before = rig.screens.count
        foreground.isForeground = false
        foreground.run { rig.perform([.popThen(.pan)]) }
        if rig.screens.count != before { rig.failures.append("background failure route ran early") }
        foreground.resume()
        Await.awaitHostIdle(of: [rig.coordinator.host], "the failure pan is on top and settled", until: { rig.visibleTop.title == "pan" && rig.topIsSettled }, timeout: 3)
        if rig.visibleTop.title != "pan" || !rig.topIsSettled {
            rig.failures.append("failure pan did not settle after foreground pop")
        }
        try rig.finish("TI3", top: "pan", minimumDismiss: 1)
    }
    func testCustomer_X4_alertRoutesAfterClosingParentModal() throws {
        // AlertCoordinatable routes the popup through a weak alertRouter from its child.
        let rig = CustomerRig()
        let parent = CustomerAlertRoot(coordinator: rig.coordinator)
        let child = CustomerAlertChild(alertRouter: parent)
        rig.perform([.route(.modal)])
        var completions = 0
        var alertDismisses = 0
        rig.coordinator.popLast {
            completions += 1
            child.reportFailure { alertDismisses += 1 }
        }
        Await.awaitHostIdle(of: [rig.coordinator.host], "the alert popup arrived", until: { completions == 1 && rig.coordinator.stack.isInStack(\CustomerCoordinator.popup) }, timeout: 3)
        rig.snapshot()
        let alertVisible = rig.coordinator.stack.isInStack(\CustomerCoordinator.popup)
            && rig.screens.last?.contains("popup") == true
        rig.coordinator.popLast { completions += 1 }
        Await.awaitHostIdle(of: [rig.coordinator.host], "the alert closed", until: { completions == 2 && alertDismisses == 1 }, timeout: 3)
        rig.snapshot()
        let failures = [
            alertVisible ? nil : "weak alert router did not present popup",
            alertDismisses == 1 ? nil : "alert onDismiss was not once",
            completions == 2 ? nil : "modal and alert close completions missing"
        ].compactMap { $0 }
        try record("X4", screens: rig.screens,
                   onDismiss: rig.onDismiss + alertDismisses,
                   completion: completions, failures: failures)
    }
    func testCustomer_X7_directUIKitPresentationAndStinsenRouteCoexist() throws {
        let rig = CustomerRig()
        rig.perform([.externalPresent("legacy")])
        let directPresented = rig.screens.last?.contains("legacy") == true
        rig.perform([.route(.sheet)])
        let coordinatorAboveUIKit = rig.screens.last?.contains("legacy/") == true
        rig.perform([.pop, .externalDismiss, .route(.a)])
        if !directPresented { rig.failures.append("direct UIKit modal did not arrive") }
        if !coordinatorAboveUIKit { rig.failures.append("Stinsen route did not use UIKit top context") }
        try rig.finish("X7", top: "a", minimumDismiss: 1)
    }
}
