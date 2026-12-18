import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

// Customer promotion paths use lib-shaped custom UIKit presentations, never built-in routes.
@MainActor
private enum PromoPresentation {
    static var p04DismissAnimated = true
    static var p04Mode = false
    static weak var p04CurrentViewController: UIViewController?
    static var p04CloseAction: (() -> Void)?
    static func push(_ title: String) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in let vc = UIHostingController(rootView: content); vc.title = title; return vc },
            present: { parent, vc in
                let child = parent.children.first { $0 is UINavigationController || $0.navigationController != nil }
                guard let navigation = parent.navigationController ?? (parent as? UINavigationController)
                    ?? (child as? UINavigationController) ?? child?.navigationController else { return }
                navigation.pushViewController(vc, animated: true)
            },
            dismiss: { vc in
                guard let navigation = vc.navigationController else { return }
                guard navigation.viewControllers.count > 1 else { vc.dismiss(animated: true); return }
                guard let index = navigation.viewControllers.firstIndex(of: vc) else {
                    _ = navigation.popViewController(animated: true)
                    return
                }
                _ = navigation.popToViewController(navigation.viewControllers[max(0, index - 1)], animated: true)
            }
        ))
    }
    static func modal(_ title: String, _ style: UIModalPresentationStyle) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, dismiss in
                let vc = UIHostingController(rootView: content)
                vc.title = title
                vc.modalPresentationStyle = style
                if p04Mode && ["sheet", "share", "popup"].contains(title) {
                    p04CurrentViewController = vc
                    p04CloseAction = dismiss
                }
                return vc
            },
            present: { parent, vc in parent.present(vc, animated: true) },
            dismiss: { vc in vc.dismiss(animated: title == "sheet" ? p04DismissAnimated : true) }
        ))
    }
}

private struct PromoInitRouteView: View {
    init(onInit: @escaping @MainActor () -> Void) {
        Task { @MainActor in onInit() }
    }
    var body: some View { Text("auto-init-full") }
}

@MainActor
private final class PromoCoordinator: NavigationCoordinatable {
    let stack = NavigationStack<PromoCoordinator>(initial: \.main)
    @Root var main = makeMain
    @Route(PromoPresentation.push("detail")) var detail = makeDetail
    @Route(PromoPresentation.push("quiz")) var quiz = makeQuiz
    @Route(PromoPresentation.modal("sheet", .pageSheet)) var sheet = makeSheet
    @Route(PromoPresentation.modal("share", .pageSheet)) var share = makeShare
    @Route(PromoPresentation.modal("modal", .fullScreen)) var modal = makeModal
    @Route(PromoPresentation.modal("full", .fullScreen)) var full = makeFull
    @Route(PromoPresentation.modal("popup", .overFullScreen)) var popup = makePopup
    @Route(PromoPresentation.modal("auto-appear-full", .fullScreen)) var autoAppearFull = makeAutoAppearFull
    @Route(PromoPresentation.modal("auto-init-full", .fullScreen)) var autoInitFull = makeAutoInitFull
    @Route(PromoPresentation.modal("share-child", .pageSheet)) var shareChild = makeShareChild
    @Route(PromoPresentation.modal("apply-child", .fullScreen)) var applyChild = makeApplyChild
    var autoDismiss: (() -> Void)?
    weak var lastShareChild: PromoCoordinator?
    weak var lastApplyChild: PromoCoordinator?
    private var autoQueued = false
    func makeMain() -> some View { Text("root") }
    func makeDetail() -> some View { Text("detail") }
    func makeQuiz() -> some View { Text("quiz") }
    func makeSheet() -> some View { Text("sheet") }
    func makeShare() -> some View { Text("share") }
    func makeModal() -> some View { Text("modal") }
    func makeFull() -> some View { Text("full") }
    func makePopup() -> some View { Text("popup") }
    func makeAutoAppearFull() -> some View {
        Text("auto-appear-full").onAppear { [weak self] in self?.queueAutoSheet() }
    }
    func makeAutoInitFull() -> some View {
        PromoInitRouteView { [weak self] in self?.queueAutoSheet() }
    }
    func makeShareChild() -> PromoCoordinator {
        let child = PromoCoordinator()
        lastShareChild = child
        return child
    }
    func makeApplyChild() -> PromoCoordinator {
        let child = PromoCoordinator()
        lastApplyChild = child
        return child
    }
    private func queueAutoSheet() {
        guard !autoQueued else { return }
        autoQueued = true
        route(to: \.sheet, onDismiss: { [weak self] in self?.autoDismiss?() })
    }
}

@MainActor
private final class PromoRig {
    enum Route { case detail, quiz, sheet, share, modal, full, popup, autoAppearFull, autoInitFull }
    let coordinator = PromoCoordinator()
    private lazy var activeCoordinator = coordinator
    let navigation: UINavigationController
    let window: UIWindow
    var screens: [String] = []
    var onDismiss = 0
    var completion = 0
    var failures: [String] = []
    private var outside: UIViewController?
    private var parentless: PromoCoordinator?

    init() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let root = UIHostingController(rootView: coordinator.view())
        root.title = "root"
        navigation = UINavigationController(rootViewController: root)
        window = UIWindow(windowScene: scene)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()
        Await.awaitObserved("the root is in the window", timeout: 3) { root.viewIfLoaded?.window != nil }
        screens.append(snapshot())
        coordinator.autoDismiss = { [weak self] in self?.onDismiss += 1 }
    }
    deinit { window.isHidden = true }

    func open(_ route: Route, onClosed: (() -> Void)? = nil) {
        awaitOpened(route, after: issue(route, onClosed: onClosed))
    }

    /// Asks the coordinator for `route` and returns the snapshot before it. It does not wait, so it can run
    /// inside a completion closure, where the host cannot be idle yet.
    private func issue(_ route: Route, onClosed: (() -> Void)? = nil) -> String {
        let before = snapshot()
        let dismissed: () -> Void = { [weak self] in
            guard let self else { return }
            self.onDismiss += 1
            onClosed?()
        }
        switch route {
        case .detail: activeCoordinator.route(to: \.detail, onDismiss: dismissed)
        case .quiz: activeCoordinator.route(to: \.quiz, onDismiss: dismissed)
        case .sheet: activeCoordinator.route(to: \.sheet, onDismiss: dismissed)
        case .share: activeCoordinator.route(to: \.share, onDismiss: dismissed)
        case .modal: activeCoordinator.route(to: \.modal, onDismiss: dismissed)
        case .full: activeCoordinator.route(to: \.full, onDismiss: dismissed)
        case .popup: activeCoordinator.route(to: \.popup, onDismiss: dismissed)
        case .autoAppearFull: activeCoordinator.route(to: \.autoAppearFull, onDismiss: dismissed)
        case .autoInitFull: activeCoordinator.route(to: \.autoInitFull, onDismiss: dismissed)
        }
        return before
    }

    private func awaitOpened(_ route: Route, after before: String) {
        awaitIdle("the route arrived") { self.snapshot() != before }
        if snapshot() == before { failures.append("route \(route) did not arrive") }
        screens.append(snapshot())
    }

    func popThenOpen(_ route: Route) {
        let before = snapshot()
        // The route is asked for inside the completion; its arrival is awaited after the pop's wait, as the
        // host is not idle while the completion runs.
        var opened: String?
        activeCoordinator.popLast { [weak self] in
            guard let self else { return }
            self.completion += 1
            opened = self.issue(route)
        }
        awaitIdle("the pop completed and the chain advanced") { self.completion > 0 && self.snapshot() != before }
        if let opened { awaitOpened(route, after: opened) }
        if completion == 0 { failures.append("popLast completion never advanced the chain") }
    }

    func popThenWorkflowLanding() {
        waitForVisibleFrontmost()
        let before = snapshot()
        activeCoordinator.popLast { [weak self] in
            guard let self else { return }
            self.completion += 1
            Task { @MainActor [weak self] in
                guard let self else { return }
                await Task.yield()
                self.activeCoordinator.route(to: \.full, onDismiss: { [weak self] in self?.onDismiss += 1 })
            }
        }
        awaitIdle("the workflow landed on full") { self.completion > 0 && self.snapshot().contains("full") && self.snapshot() != before }
        if completion == 0 { failures.append("popLast completion never started workflow") }
        if !snapshot().contains("full") { failures.append("UIKit workflow did not reach landing after popLast") }
        waitForVisibleFrontmost()
        screens.append(snapshot())
    }

    func runSheetChain() {
        PromoPresentation.p04Mode = true
        defer {
            PromoPresentation.p04Mode = false
            PromoPresentation.p04CurrentViewController = nil
            PromoPresentation.p04CloseAction = nil
        }
        open(.sheet, onClosed: { [weak self] in
            guard let self else { return }
            if coordinator.stack.currentRoute != -1 { failures.append("first onDismiss observed non-root stack") }
            Task { @MainActor [weak self] in
                guard let self else { return }
                await Task.yield()
                let available = await Task { true }.value
                guard available, coordinator.stack.currentRoute == -1 else { return }
                self.routeP04Next(.share, onClosed: { [weak self] in
                    guard let self else { return }
                    if coordinator.stack.currentRoute != -1 { failures.append("second onDismiss observed non-root stack") }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        await Task.yield()
                        let available = await Task { true }.value
                        guard available, coordinator.stack.currentRoute == -1 else { return }
                        self.routeP04Next(.popup)
                    }
                })
            }
        })
        waitForP04Arrival("sheet")
        closeP04Sheet()
        waitFor("share")
        waitForP04Arrival("share")
        closeP04Sheet()
        waitFor("popup")
        waitForP04Arrival("popup")
        closeP04Sheet()
    }

    private func routeP04Next(_ route: Route, onClosed: (() -> Void)? = nil) {
        let dismissed: () -> Void = { [weak self] in
            self?.onDismiss += 1
            onClosed?()
        }
        switch route {
        case .share: activeCoordinator.route(to: \.share, onDismiss: dismissed)
        case .popup: activeCoordinator.route(to: \.popup, onDismiss: dismissed)
        default: failures.append("invalid automatic sheet route")
        }
    }

    private func waitForP04Arrival(_ title: String) {
        awaitIdle("the automatic \(title) sheet is attached") {
            guard let vc = PromoPresentation.p04CurrentViewController, vc.title == title else { return false }
            return vc.viewIfLoaded?.window != nil && !vc.isBeingPresented && vc.transitionCoordinator == nil
        }
        guard let vc = PromoPresentation.p04CurrentViewController, vc.title == title,
              vc.viewIfLoaded?.window != nil, !vc.isBeingPresented, vc.transitionCoordinator == nil else {
            failures.append("automatic \(title) sheet was not attached after presentation")
            return
        }
    }

    private func closeP04Sheet() {
        let before = snapshot()
        let beforeDismiss = onDismiss
        guard let close = PromoPresentation.p04CloseAction else {
            failures.append("automatic sheet close action missing")
            return
        }
        close()
        awaitIdle("the automatic sheet closed and was reported") { self.onDismiss > beforeDismiss && self.snapshot() != before }
        if onDismiss == beforeDismiss { failures.append("automatic sheet onDismiss missing") }
        if snapshot() == before { failures.append("automatic sheet stayed visible after close") }
        screens.append(snapshot())
    }

    func waitFor(_ title: String) {
        awaitIdle("the \(title) route arrived") { self.snapshot().contains(title) }
        if !snapshot().contains(title) { failures.append("automatic \(title) route did not arrive") }
        screens.append(snapshot())
    }

    func pop() {
        let before = snapshot()
        activeCoordinator.popLast { [weak self] in self?.completion += 1 }
        awaitIdle("the pop completed") { self.snapshot() != before && self.completion > 0 }
        if snapshot() == before { failures.append("popLast left \(before) visible") }
        screens.append(snapshot())
    }

    func externalOpen(_ title: String = "outside", style: UIModalPresentationStyle = .pageSheet) {
        let vc = UIViewController()
        vc.title = title
        vc.modalPresentationStyle = style
        outside = vc
        Await.awaitCallback("the UIKit sheet is presented", timeout: 3) { fulfill in
            frontmost().present(vc, animated: false, completion: fulfill)
        }
        if vc.presentingViewController == nil { failures.append("UIKit sheet did not appear") }
        waitForVisibleFrontmost()
        screens.append(snapshot())
    }

    func externalClose() {
        guard let vc = outside else { failures.append("no UIKit sheet to dismiss"); return }
        Await.awaitCallback("the UIKit sheet is dismissed", timeout: 3) { fulfill in
            vc.dismiss(animated: false, completion: fulfill)
        }
        if vc.presentingViewController != nil { failures.append("UIKit sheet remained open") }
        outside = nil
        screens.append(snapshot())
    }

    func presentFromCapturedTopMostAfterDelay() {
        externalOpen("captured-topmost")
        let captured = frontmost()
        let destination = UIViewController()
        destination.title = "late-promotion"
        destination.modalPresentationStyle = .fullScreen
        Await.awaitCallback("the late promotion is presented", timeout: 3) { fulfill in
            // Delay producer: the late metadata answer that makes the captured topMost stale arrives after a
            // delay; the 0.1 s is the scenario's input, not a wait for any state.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                captured.present(destination, animated: true, completion: fulfill)
            }
        }
        if destination.presentingViewController == nil {
            failures.append("captured topMost was stale after async metadata")
        }
        screens.append(snapshot())
        Await.awaitCallback("the late promotion is dismissed", timeout: 3) { fulfill in
            destination.dismiss(animated: false, completion: fulfill)
        }
        externalClose()
    }

    func repeatDeepLinkFromCapturedTopMost() {
        let first = UIViewController()
        first.title = "deep-link-one"
        first.modalPresentationStyle = .fullScreen
        let second = UIViewController()
        second.title = "deep-link-two"
        second.modalPresentationStyle = .fullScreen
        Await.awaitCallback("the first deep link is presented", timeout: 3) { fulfill in
            frontmost().present(first, animated: true, completion: fulfill)
        }
        screens.append(snapshot())
        Await.awaitCallback("the second deep link is presented", timeout: 3) { fulfill in
            frontmost().present(second, animated: true, completion: fulfill)
        }
        if second.presentingViewController == nil { failures.append("second deep link silently lost") }
        screens.append(snapshot())
        Await.awaitCallback("the second deep link is dismissed", timeout: 3) { fulfill in
            second.dismiss(animated: false, completion: fulfill)
        }
        Await.awaitCallback("the first deep link is dismissed", timeout: 3) { fulfill in
            first.dismiss(animated: false, completion: fulfill)
        }
        screens.append(snapshot())
    }

    func raceAutomaticSheets() {
        coordinator.route(to: \.sheet, onDismiss: { [weak self] in self?.onDismiss += 1 })
        awaitIdle("the automatic sheet arrived") { self.snapshot().contains("sheet") }
        waitForVisibleFrontmost()
        let external = UIViewController()
        external.title = "outside-induce"
        external.modalPresentationStyle = .pageSheet
        Await.awaitCallback("the induce sheet is presented", timeout: 3) { fulfill in
            frontmost().present(external, animated: true, completion: fulfill)
        }
        screens.append(snapshot())
        if external.presentingViewController == nil { failures.append("UIKit induce sheet was dropped") }
        var ctaCompletion = false
        Await.awaitCallback("the induce sheet is dismissed", timeout: 3) { fulfill in
            external.dismiss(animated: true) { ctaCompletion = true; fulfill() }
        }
        if !ctaCompletion { failures.append("induce CTA dismissal completion missing") }
        let detail = UIViewController()
        detail.title = "promotion-detail"
        detail.modalPresentationStyle = .fullScreen
        Await.awaitCallback("the promotion detail is presented", timeout: 3) { fulfill in
            frontmost().present(detail, animated: true, completion: fulfill)
        }
        if detail.presentingViewController == nil { failures.append("promotion detail after induce CTA missing") }
        screens.append(snapshot())
        Await.awaitCallback("the promotion detail is dismissed", timeout: 3) { fulfill in
            detail.dismiss(animated: false, completion: fulfill)
        }
        awaitIdle("the automatic sheet is back") { self.snapshot().contains("sheet") }
        if !snapshot().contains("sheet") { failures.append("Stinsen automatic sheet was dropped") }
        screens.append(snapshot())
        coordinator.popLast { [weak self] in self?.completion += 1 }
        awaitIdle("the pop completed") { self.completion > 0 }
        screens.append(snapshot())
    }

    func coldStartDeferred(_ route: Route) {
        let splash = UIViewController()
        splash.title = "launch"
        window.rootViewController = splash
        screens.append("launch")
        window.rootViewController = navigation
        window.layoutIfNeeded()
        screens.append(snapshot())
        // The app buffers a deep link until its new root is installed, then opens it.
        Await.awaitCallback("the buffered route is due", timeout: 3) { fulfill in
            DispatchQueue.main.async { fulfill() }
        }
        open(route)
        if screens.last == "root" { failures.append("deferred route never ran after root swap") }
    }

    func dismissFrontmostExternally() {
        let before = snapshot()
        Await.awaitCallback("the frontmost screen is dismissed", timeout: 3) { fulfill in
            frontmost().dismiss(animated: false, completion: fulfill)
        }
        if snapshot() == before { failures.append("outside UIKit dismiss left \(before) visible") }
        screens.append(snapshot())
    }

    func parentlessShare() {
        let child = PromoCoordinator()
        let controller = UIHostingController(rootView: child.view())
        controller.title = "parentless-share"
        controller.modalPresentationStyle = .pageSheet
        parentless = child
        Await.awaitCallback("the parentless sheet is presented", timeout: 3) { fulfill in
            frontmost().present(controller, animated: false, completion: fulfill)
        }
        if controller.presentingViewController == nil { failures.append("parentless coordinator did not appear") }
        screens.append(snapshot())
        child.dismissCoordinator { [weak self] in self?.completion += 1 }
        Await.awaitHostIdle(of: [child.host], "the parentless sheet closed", until: {
            controller.presentingViewController == nil && self.completion > 0
        }, timeout: 3)
        if controller.presentingViewController != nil { failures.append("parentless coordinator did not close") }
        screens.append(snapshot())
        parentless = nil
    }

    func delayedShareReturnAfterUserDismiss() {
        activeCoordinator.route(to: \.shareChild)
        awaitIdle("the share child arrived") { self.snapshot().contains("share-child") }
        if !snapshot().contains("share-child") { failures.append("share child did not appear") }
        screens.append(snapshot())
        guard let child = activeCoordinator.lastShareChild else {
            failures.append("share child factory did not retain coordinator")
            return
        }
        dismissFrontmostExternally() // user pulled the share sheet down during webhook delay
        open(.detail)
        let marker = snapshot()
        // The late return only has to come after the route above is done and nothing is in flight.
        awaitIdle("the detail route is at rest") { true }
        child.dismissCoordinator { [weak self] in self?.completion += 1 }
        // The share child was already closed from outside, so the late dismissal is a reported no-op and its
        // completion never runs (the old wait for `completion > 0` timed out silently). What the test asserts is
        // that nothing else closed, so wait for the host to be at rest instead.
        awaitIdle("the late dismissal has been handled") { true }
        if snapshot() != marker { failures.append("late share completion closed another screen") }
        screens.append(snapshot())
    }

    func runChildApplyChain() {
        activeCoordinator.route(to: \.applyChild)
        awaitIdle("the apply child arrived") { self.snapshot().contains("apply-child") }
        if !snapshot().contains("apply-child") { failures.append("apply child did not appear") }
        screens.append(snapshot())
        guard let child = activeCoordinator.lastApplyChild else {
            failures.append("apply child factory did not retain coordinator")
            return
        }
        child.route(to: \.popup, onDismiss: { [weak self] in self?.onDismiss += 1 })
        waitFor("popup")
        child.popLast { [weak self] in self?.completion += 1 }
        awaitIdle("the popup closed") { !self.snapshot().contains("popup") }
        screens.append(snapshot())
        let beforeClose = completion
        var reopened: String?
        child.dismissCoordinator { [weak self] in
            guard let self else { return }
            self.completion += 1
            reopened = self.issue(.popup)
        }
        awaitIdle("the apply child closed and its completion ran") { self.completion > beforeClose }
        if let reopened { awaitOpened(.popup, after: reopened) }
        waitFor("popup")
        popThenOpen(.full)
        pop()
    }

    func finish(_ id: String) throws {
        let event: [String: Any] = ["case_id": id, "screens": screens, "on_dismiss": onDismiss,
                                   "completion": completion, "failures": failures]
        let data = try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys])
        print("SCENARIO_EVENT " + String(decoding: data, as: UTF8.self))
        XCTAssertTrue(failures.isEmpty, "\(id): \(failures)")
        window.isHidden = true
    }

    private func snapshot() -> String {
        var names = navigation.viewControllers.map { $0.title ?? "?" }
        var vc: UIViewController = navigation.presentedViewController != nil
            ? navigation : (navigation.topViewController ?? navigation)
        while let next = vc.presentedViewController { names.append(next.title ?? "?"); vc = next }
        return names.joined(separator: ">")
    }
    private func frontmost() -> UIViewController {
        var vc: UIViewController = navigation.presentedViewController != nil
            ? navigation : (navigation.topViewController ?? navigation)
        while let next = vc.presentedViewController { vc = next }
        return vc
    }
    private func waitForVisibleFrontmost() {
        awaitIdle("the frontmost screen is attached") {
            let vc = self.frontmost()
            return vc.viewIfLoaded?.window != nil && !vc.isBeingPresented && vc.transitionCoordinator == nil
        }
        let vc = frontmost()
        if vc.viewIfLoaded?.window == nil || vc.isBeingPresented || vc.transitionCoordinator != nil {
            failures.append("frontmost screen was not fully attached")
        }
    }
    /// Every coordinator the scenario routes through, so the wait ends when none of them has a transition in flight.
    private var hosts: [NavigationHost] {
        [coordinator.host] + [coordinator.lastShareChild?.host, coordinator.lastApplyChild?.host].compactMap { $0 }
    }
    private func awaitIdle(_ what: String, until condition: @escaping () -> Bool) {
        Await.awaitHostIdle(of: hosts, what, until: condition, timeout: 3)
    }
}

@MainActor
final class ScenarioPromotionHostedTests: XCTestCase {
    private func run(_ id: String, _ actions: (PromoRig) -> Void) throws {
        let rig = try PromoRig()
        actions(rig)
        try rig.finish(id)
    }
    func testP01_autoInduceSheetMeetsExternalSheet() throws {
        try run("P-01") { $0.raceAutomaticSheets() }
    }
    func testP02_topMostEntryWhileSheetIsVisible() throws {
        try run("P-02") { $0.presentFromCapturedTopMostAfterDelay(); $0.open(.full); $0.pop() }
    }
    func testP04_autoSheetChainRunsOneAtATime() throws {
        try run("P-04") { $0.runSheetChain() }
    }
    func testP05_workflowAfterSheetDismissPresentsFullScreen() throws {
        try run("P-05") { $0.open(.sheet); $0.popThenWorkflowLanding(); $0.pop() }
    }
    func testP07_twoDeepLinkEntrancesKeepUIKitContext() throws {
        try run("P-07") { $0.repeatDeepLinkFromCapturedTopMost(); $0.open(.detail); $0.pop() }
    }
    func testP08_coldStartDeferredRouteReachesScreen() throws {
        try run("P-08") { $0.coldStartDeferred(.modal); $0.pop() }
    }
    func testP14_applyPopupConfirmationContinuesToFullScreen() throws {
        try run("P-14") { $0.open(.modal); $0.open(.popup); $0.pop(); $0.popThenOpen(.popup); $0.popThenOpen(.full); $0.pop() }
    }
    func testP15_changeApplicationClosesBeforeNextRoute() throws {
        try run("P-15") { $0.open(.modal); $0.popThenOpen(.popup); $0.popThenOpen(.full); $0.pop() }
    }
    func testP16_fullScreenAutoOpensBottomSheet() throws {
        try run("P-16") { $0.open(.popup); $0.popThenOpen(.autoAppearFull); $0.waitFor("sheet"); $0.pop(); $0.pop() }
    }
    func testP17_parentlessShareSheetCanDismiss() throws {
        try run("P-17") { $0.parentlessShare() }
    }
    func testP20_outsideFullScreenThenCoordinatorRoute() throws {
        try run("P-20") { $0.externalOpen(); $0.open(.full); $0.pop(); $0.externalClose() }
    }
    func testP21_deepLinkAfterPriorModalCloses() throws {
        try run("P-21") { $0.open(.full); $0.externalOpen("web-deeplink", style: .fullScreen); $0.externalClose(); $0.pop() }
    }
    func testP25_applyPopupFlowAfterModal() throws {
        try run("P-25") { $0.runChildApplyChain() }
    }
    func testP27_shareInduceAutoSheetAfterFullScreen() throws {
        try run("P-27") { $0.open(.autoInitFull); $0.waitFor("sheet"); $0.pop(); $0.pop() }
    }
    func testP28_shareReturnDelayDoesNotDismissAnotherRoute() throws {
        try run("P-28") { $0.delayedShareReturnAfterUserDismiss() }
    }
    func testP30_parentlessBottomSheetEntry() throws {
        try run("P-30") { $0.externalOpen("current-screen"); $0.parentlessShare(); $0.externalClose() }
    }
}
