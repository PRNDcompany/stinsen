import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

// Dealer source shapes: HeydealerCoordinator's UIKitPresentation constructors, HiddenNavigationRepresentable,
// FloatingPanelRoot, and UITabCoordinatable. The app/lib modules are pinned read-only, so the fixtures copy
// only the container and presentation behavior needed for these six boundaries.
@MainActor
private enum DealerPresentation {
    static func push(_ title: String) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in titled(content, title) },
            present: { parent, controller in
                let navigation = parent.navigationController
                    ?? (parent as? UINavigationController)
                    ?? parent.children.compactMap { $0 as? UINavigationController ?? $0.navigationController }.first
                navigation?.pushViewController(controller, animated: false)
            },
            dismiss: { controller in controller.navigationController?.popViewController(animated: false) }
        ))
    }

    static func modal(_ title: String, style: UIModalPresentationStyle = .fullScreen) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in
                let controller = titled(content, title)
                controller.modalPresentationStyle = style
                return controller
            },
            present: { parent, controller in parent.present(controller, animated: false) },
            dismiss: { controller in controller.dismiss(animated: false) }
        ))
    }

    static func titled(_ content: AnyView, _ title: String) -> UIViewController {
        let controller = UIHostingController(rootView: content)
        controller.title = title
        return controller
    }
}

private struct DealerHiddenNavigation<Content: View>: UIViewControllerRepresentable {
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

private final class DealerFloatingPanelController<Content: View>: UIViewController {
    let content: Content
    init(content: Content) { self.content = content; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: content)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

private struct DealerFloatingPanel<Content: View>: UIViewControllerRepresentable {
    let content: Content
    func makeUIViewController(context: Context) -> DealerFloatingPanelController<Content> {
        DealerFloatingPanelController(content: content)
    }
    func updateUIViewController(_ controller: DealerFloatingPanelController<Content>, context: Context) {}
}

@MainActor
private final class DealerScenarioCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    enum Container { case plain, hiddenNavigation, floatingPanel }
    let stack = CoordinatorStack<DealerScenarioCoordinator>(initial: \.main)
    let container: Container
    @Root var main = makeMain
    @Route(DealerPresentation.modal("cardManagement")) var cardManagement = makeCardManagement
    weak var innerNavigation: UINavigationController?
    private(set) var lifecycleFailures: [String] = []
    init(container: Container) { self.container = container }
    func makeMain() -> some View { Text("dealer root") }
    func makeCardManagement() -> some View { Text("card management") }
    func customize(_ view: AnyView) -> AnyView {
        switch container {
        case .plain: return view
        case .hiddenNavigation:
            return AnyView(DealerHiddenNavigation(content: view) { [weak self] in self?.innerNavigation = $0 })
        case .floatingPanel: return AnyView(DealerFloatingPanel(content: view))
        }
    }
    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        lifecycleFailures.append("\(route.name):\(reason)")
    }
}

@MainActor
final class ScenarioDealerFlowHostedTests: XCTestCase {
    private var heldWindow: UIWindow?
    private var assertionMessages: [String] = []
    private var oldAssertionHandler: ((String) -> Void)!

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        oldAssertionHandler = PresentationMisuse.assertHandler
        PresentationMisuse.assertHandler = { [unowned self] in self.assertionMessages.append($0) }
    }
    override func tearDown() {
        heldWindow?.isHidden = true
        heldWindow = nil
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = oldAssertionHandler
        oldAssertionHandler = nil
        super.tearDown()
    }

    private func show(_ controller: UIViewController) -> UIWindow {
        let window = AppHostWindow.make()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.loadViewIfNeeded()
        window.layoutIfNeeded()
        heldWindow = window
        return window
    }

    private func makeCoordinator(container: DealerScenarioCoordinator.Container) -> DealerScenarioCoordinator {
        let coordinator = DealerScenarioCoordinator(container: container)
        DeferredMisuseReportLifetime.register(coordinator.host)
        return coordinator
    }
    private func still(_ controller: UIViewController?) -> Bool {
        guard let controller else { return false }
        return controller.viewIfLoaded?.window != nil
            && !controller.isBeingPresented && controller.transitionCoordinator == nil
    }
    private func event(_ id: String, _ screens: [String], _ dismissed: Int, _ completed: Int, _ failures: [String]) {
        let fields: [String: Any] = ["case_id": id, "screens": screens,
            "on_dismiss": dismissed, "completion": completed, "failures": failures]
        let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        print("SCENARIO_EVENT " + String(decoding: data, as: UTF8.self))
    }
    private func finish(_ id: String, _ screens: [String], _ dismissed: Int,
                        _ completed: Int, _ failures: [String]) {
        event(id, screens, dismissed, completed, failures)
        XCTAssertTrue(failures.isEmpty, "\(id): \(failures.joined(separator: "; "))")
    }
    private func path(_ navigation: UINavigationController) -> String {
        navigation.viewControllers.map { $0.title ?? "root" }.joined(separator: ">")
    }

    func testDH1_hiddenNavigation_settingsPushAndHistoryFullScreen() {
        let coordinator = makeCoordinator(container: .hiddenNavigation)
        let host = UIHostingController(rootView: coordinator.view())
        host.title = "home>deliveryMain"
        show(host)
        Await.awaitObserved("hidden navigation attached", until: { [self] in coordinator.innerNavigation != nil && still(coordinator.innerNavigation?.topViewController) })
        guard let inner = coordinator.innerNavigation else {
            return finish("DH1", ["home>deliveryMain"], 0, 0,
                          ["hidden navigation never attached"] + coordinator.lifecycleFailures + assertionMessages)
        }
        var screens = [path(inner)]
        var dismissed = 0, completed = 0
        coordinator.route(DealerPresentation.push("settings"), to: Text("settings"), id: "settings", onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [coordinator.host], "settings push arrived", until: { [self] in (inner.viewControllers.count == 2 && still(inner.topViewController)
            && coordinator.host.records.last?.state == .live) || !coordinator.lifecycleFailures.isEmpty })
        screens.append(path(inner))
        if inner.viewControllers.count == 2 && still(inner.topViewController)
            && coordinator.host.records.last?.state == .live {
            coordinator.popLast { completed += 1 }
            Await.awaitHostIdle(of: [coordinator.host], "settings popped, completion ran", until: { [self] in inner.viewControllers.count == 1 && completed == 1 })
            Await.awaitHostIdle(of: [coordinator.host], "settings onDismiss ran", until: { [self] in dismissed == 1 })
        }
        screens.append(path(inner))
        let history = makeCoordinator(container: .hiddenNavigation)
        Await.awaitHostIdle(of: [coordinator.host], "hidden-nav root stable, no record", until: { [self] in inner.viewControllers.count == 1 && still(inner.topViewController)
            && coordinator.host.records.isEmpty })
        let rootStableForHistory = inner.viewControllers.count == 1
            && still(inner.topViewController) && coordinator.host.records.isEmpty
        var historyRouteRequested = false
        if rootStableForHistory {
            historyRouteRequested = true
            coordinator.route(DealerPresentation.modal("history"), to: history,
                              id: "history", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [coordinator.host, history.host], "history modal arrived", until: { [self] in coordinator.host.records.last?.viewController?.title == "history"
            && coordinator.host.records.last?.state == .live
            && still(coordinator.host.records.last?.viewController)
            && still(history.innerNavigation?.topViewController) })
        let historyArrived = coordinator.host.records.last?.viewController?.title == "history"
            && still(history.innerNavigation?.topViewController)
        if historyArrived { screens.append("deliveryMain>history") }
        var locationArrived = false
        if historyArrived, let historyNav = history.innerNavigation {
            history.route(DealerPresentation.push("location"), to: Text("location"),
                          id: "location", onDismiss: { dismissed += 1 })
            Await.awaitHostIdle(of: [history.host, coordinator.host], "location push arrived", until: { [self] in historyNav.viewControllers.count == 2 && still(historyNav.topViewController)
                && history.host.records.last?.state == .live })
            locationArrived = historyNav.viewControllers.count == 2 && still(historyNav.topViewController)
            if locationArrived {
                screens.append("history:root>location")
                history.popLast { completed += 1 }
                Await.awaitHostIdle(of: [history.host, coordinator.host], "location popped, completion ran", until: { [self] in historyNav.viewControllers.count == 1 && completed == 2 })
                Await.awaitHostIdle(of: [history.host, coordinator.host], "location onDismiss ran", until: { [self] in dismissed == 2 })
                screens.append("history:root")
            }
            if historyNav.viewControllers.count == 1 && still(historyNav.topViewController) {
                coordinator.popLast { completed += 1 }
                Await.awaitHostIdle(of: [coordinator.host, history.host], "history popped, completion ran", until: { [self] in completed == 3 && coordinator.host.records.isEmpty })
                Await.awaitHostIdle(of: [coordinator.host, history.host], "history onDismiss ran", until: { [self] in dismissed == 3 })
            }
        }
        screens.append(path(inner))
        var failures = coordinator.lifecycleFailures + assertionMessages
        if !screens.contains("root>settings") { failures.append("settings push never arrived in hidden nav") }
        if inner.viewControllers.count != 1 { failures.append("settings push did not leave hidden nav") }
        if !rootStableForHistory { failures.append("history route skipped: hidden-nav root was not stable after settings pop") }
        if rootStableForHistory && !historyRouteRequested { failures.append("history route not requested despite stable root") }
        if !historyArrived { failures.append("fullScreen history never arrived over deliveryMain") }
        if !locationArrived { failures.append("location push never arrived in history hidden nav") }
        if dismissed != 3 { failures.append("DH1 onDismiss=\(dismissed), expected 3") }
        if completed != 3 { failures.append("DH1 completion=\(completed), expected 3") }
        if !coordinator.host.records.isEmpty { failures.append("history route still recorded") }
        failures += history.lifecycleFailures
        finish("DH1", screens, dismissed, completed, failures)
    }

    func testDH2_parentPushOfHiddenNavigationChildTargetsInnerNavigation() {
        let root = UIViewController(); root.title = "home"
        let outer = UINavigationController(rootViewController: root)
        show(outer)
        let progress = makeCoordinator(container: .floatingPanel)
        let progressHost = UIHostingController(rootView: progress.view())
        progressHost.title = "progressRecord"
        Await.awaitObserved("root on screen", until: { [self] in still(root) })
        outer.pushViewController(progressHost, animated: false)
        Await.awaitObserved("progress host pushed and bound", until: { [self] in still(progressHost) && progress.host.base != nil })
        var screens = [path(outer)]
        var dismissed = 0, completed = 0
        let delivery = makeCoordinator(container: .hiddenNavigation)
        if still(progressHost) {
            progress.route(DealerPresentation.push("deliveryMain"), to: delivery,
                           id: "deliveryMain", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [progress.host, delivery.host], "deliveryMain push arrived", until: { [self] in outer.viewControllers.count == 3 && still(outer.topViewController)
            && still(delivery.innerNavigation?.topViewController)
            && progress.host.records.last?.state == .live })
        let parentPushArrived = outer.viewControllers.count == 3
            && still(delivery.innerNavigation?.topViewController)
        if parentPushArrived { screens.append(path(outer)) }
        guard let inner = delivery.innerNavigation else {
            return finish("DH2", screens, dismissed, completed,
                          ["delivery hidden navigation never attached"]
                          + progress.lifecycleFailures + delivery.lifecycleFailures + assertionMessages)
        }
        let parentNavigationHasPush = outer.viewControllers.count > 1
        let childNavigationInitiallyRoot = inner.viewControllers.count == 1
        if parentPushArrived {
            delivery.route(DealerPresentation.push("settings"), to: Text("settings"),
                           id: "settings", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [delivery.host, progress.host], "settings push arrived in inner nav", until: { [self] in inner.viewControllers.count == 2 && still(inner.topViewController)
            && delivery.host.records.last?.state == .live })
        let settingsInInnerNav = inner.viewControllers.count == 2
            && outer.viewControllers.count == 3 && still(inner.topViewController)
        if settingsInInnerNav { screens.append("deliveryMain:root>settings") }
        if settingsInInnerNav {
            delivery.popLast { completed += 1 }
            Await.awaitHostIdle(of: [delivery.host, progress.host], "settings popped, completion and onDismiss ran", until: { [self] in completed == 1 && dismissed == 1
                && inner.viewControllers.count == 1 && still(inner.topViewController)
                && delivery.host.records.isEmpty })
        }
        if inner.viewControllers.count == 1 && still(inner.topViewController)
            && delivery.host.records.isEmpty {
            screens.append("deliveryMain:root")
            progress.popLast { completed += 1 }
            Await.awaitHostIdle(of: [progress.host, delivery.host], "deliveryMain popped, completion and onDismiss ran", until: { [self] in completed == 2 && dismissed == 2
                && outer.viewControllers.count == 2 && progress.host.records.isEmpty })
        }
        screens.append(path(outer))
        var failures = progress.lifecycleFailures + delivery.lifecycleFailures + assertionMessages
        if !parentPushArrived { failures.append("parent progress nav did not receive deliveryMain push") }
        if !parentNavigationHasPush { failures.append("parent nav did not report more than one child") }
        if !childNavigationInitiallyRoot { failures.append("delivery hidden nav did not start at root") }
        if !settingsInInnerNav { failures.append("settings push missed the child hidden nav") }
        if screens != ["home>progressRecord", "home>progressRecord>deliveryMain",
                       "deliveryMain:root>settings", "deliveryMain:root", "home>progressRecord"] {
            failures.append("nested navigation route order changed")
        }
        if dismissed != 2 { failures.append("DH2 onDismiss=\(dismissed), expected 2") }
        if completed != 2 { failures.append("DH2 completion=\(completed), expected 2") }
        if !progress.host.records.isEmpty || !delivery.host.records.isEmpty {
            failures.append("nested navigation routes remained")
        }
        finish("DH2", screens, dismissed, completed, failures)
    }

    func testDH4_myPageModalPhoneAuthHiddenNavigationVerificationPush() {
        let parent = makeCoordinator(container: .plain)
        let host = UIHostingController(rootView: parent.view()); host.title = "home"
        show(host)
        Await.awaitObserved("home host bound", until: { [self] in still(host) && parent.host.base != nil })
        var screens = ["home"]
        var dismissed = 0, completed = 0, successCalls = 0
        let myPage = makeCoordinator(container: .hiddenNavigation)
        if still(host) {
            parent.route(DealerPresentation.modal("myPage"), to: myPage,
                         id: "myPage", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [parent.host, myPage.host], "myPage modal arrived", until: { [self] in parent.host.records.last?.viewController?.title == "myPage"
            && still(myPage.innerNavigation?.topViewController)
            && parent.host.records.last?.state == .live })
        let myPageArrived = still(myPage.innerNavigation?.topViewController)
        if myPageArrived { screens.append("home>myPage") }
        let phone = makeCoordinator(container: .hiddenNavigation)
        if myPageArrived {
            myPage.route(DealerPresentation.modal("phoneAuth"), to: phone,
                         id: "phoneAuth", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [myPage.host, phone.host, parent.host], "phoneAuth modal arrived", until: { [self] in myPage.host.records.last?.viewController?.title == "phoneAuth"
            && still(phone.innerNavigation?.topViewController)
            && myPage.host.records.last?.state == .live })
        let phoneArrived = still(phone.innerNavigation?.topViewController)
        if phoneArrived { screens.append("myPage>phoneAuth") }
        let inner = phone.innerNavigation
        if phoneArrived {
            phone.route(DealerPresentation.push("verification"), to: Text("verification"),
                        id: "verification", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [phone.host, myPage.host], "verification push arrived", until: { [self] in inner?.viewControllers.count == 2 && still(inner?.topViewController)
            && phone.host.records.last?.state == .live })
        let verificationArrived = inner?.viewControllers.count == 2
            && still(inner?.topViewController)
        if verificationArrived {
            screens.append("phoneAuth:root>verification")
            // Pinned PhoneAuthCoordinator invokes this after a successful verification result.
            successCalls += 1
            phone.popLast { completed += 1 }
            Await.awaitHostIdle(of: [parent.host, myPage.host, phone.host], "verification popped, completion and onDismiss ran", until: { [self] in completed == 1 && dismissed == 1
                && inner?.viewControllers.count == 1 && still(inner?.topViewController) })
        }
        if inner?.viewControllers.count == 1 && still(inner?.topViewController) {
            screens.append("phoneAuth:root")
            myPage.popLast { completed += 1 }
            Await.awaitHostIdle(of: [parent.host, myPage.host, phone.host], "phoneAuth closed", until: { [self] in completed == 2 && dismissed == 2 && myPage.host.records.isEmpty })
        }
        if myPage.host.records.isEmpty && still(myPage.innerNavigation?.topViewController) {
            screens.append("myPage")
            parent.popLast { completed += 1 }
            Await.awaitHostIdle(of: [parent.host, myPage.host, phone.host], "myPage closed", until: { [self] in completed == 3 && dismissed == 3 && parent.host.records.isEmpty })
        }
        if still(host) { screens.append("home") }
        var failures = parent.lifecycleFailures + myPage.lifecycleFailures
            + phone.lifecycleFailures + assertionMessages
        if !myPageArrived { failures.append("MyPage modal hidden nav did not arrive") }
        if !phoneArrived { failures.append("PhoneAuth modal hidden nav did not arrive") }
        if !verificationArrived { failures.append("verification missed PhoneAuth hidden nav") }
        if successCalls != 1 { failures.append("PhoneAuth success callback=\(successCalls), expected 1") }
        if screens != ["home", "home>myPage", "myPage>phoneAuth",
                       "phoneAuth:root>verification", "phoneAuth:root", "myPage", "home"] {
            failures.append("MyPage PhoneAuth route order changed")
        }
        if dismissed != 3 { failures.append("DH4 onDismiss=\(dismissed), expected 3") }
        if completed != 3 { failures.append("DH4 completion=\(completed), expected 3") }
        if !parent.host.records.isEmpty || !myPage.host.records.isEmpty || !phone.host.records.isEmpty {
            failures.append("PhoneAuth route stack remained")
        }
        finish("DH4", screens, dismissed, completed, failures)
    }

    func testDH7_floatingPanelRoot_pushIntoOuterNavigation() {
        let coordinator = makeCoordinator(container: .floatingPanel)
        let root = UIViewController(); root.title = "home"
        let outer = UINavigationController(rootViewController: root)
        show(outer)
        let host = UIHostingController(rootView: coordinator.view()); host.title = "progressRecord"
        outer.pushViewController(host, animated: false)
        Await.awaitObserved("panel host pushed and bound", until: { [self] in still(host) && coordinator.host.base != nil })
        var screens = [path(outer)]
        var dismissed = 0, completed = 0
        coordinator.route(DealerPresentation.push("progressDetail"), to: Text("progressDetail"), id: "progressDetail", onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [coordinator.host], "progressDetail push arrived", until: { [self] in (outer.viewControllers.count == 3 && still(outer.topViewController)
            && coordinator.host.records.last?.state == .live) || !coordinator.lifecycleFailures.isEmpty })
        screens.append(path(outer))
        if outer.viewControllers.count == 3 && still(outer.topViewController)
            && coordinator.host.records.last?.state == .live {
            coordinator.popLast { completed += 1 }
            Await.awaitHostIdle(of: [coordinator.host], "progressDetail popped, completion ran", until: { [self] in outer.viewControllers.count == 2 && completed == 1 })
            Await.awaitHostIdle(of: [coordinator.host], "progressDetail onDismiss ran", until: { [self] in dismissed == 1 })
        }
        screens.append(path(outer))
        var failures = coordinator.lifecycleFailures + assertionMessages
        if !screens.contains("home>progressRecord>progressDetail") { failures.append("panel push never arrived in outer nav") }
        if outer.viewControllers.count != 2 { failures.append("panel push did not leave outer nav") }
        if dismissed != 1 { failures.append("panel onDismiss=\(dismissed), expected 1") }
        if completed != 1 { failures.append("panel completion=\(completed), expected 1") }
        finish("DH7", screens, dismissed, completed, failures)
    }

    func testDD3_topMostUIKitPushThenInternalPushAndPopup() {
        func topMost(_ controller: UIViewController) -> UIViewController {
            if let presented = controller.presentedViewController { return topMost(presented) }
            if let navigation = controller as? UINavigationController {
                return topMost(navigation.visibleViewController ?? navigation)
            }
            return controller
        }
        let root = UIViewController(); root.title = "home"
        let navigation = UINavigationController(rootViewController: root)
        show(navigation)
        Await.awaitObserved("root on screen", until: { [self] in still(root) })
        let progress = makeCoordinator(container: .floatingPanel)
        let progressHost = UIHostingController(rootView: progress.view())
        progressHost.title = "progressRecord"
        let appTop = topMost(navigation)
        var screens = [path(navigation)]
        var dismissed = 0, completed = 0
        if still(appTop), let appNavigation = appTop.navigationController {
            appNavigation.pushViewController(progressHost, animated: false)
        }
        Await.awaitObserved("progress host pushed and bound", until: { [self] in still(progressHost) && progress.host.base != nil
            && navigation.topViewController === progressHost })
        if still(progressHost) { screens.append(path(navigation)) }
        if still(progressHost) {
            progress.route(DealerPresentation.push("progressDetail"), to: Text("progressDetail"),
                           id: "progressDetail", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [progress.host], "progressDetail push arrived", until: { [self] in navigation.viewControllers.count == 3 && still(navigation.topViewController)
            && progress.host.records.last?.state == .live })
        let detail = navigation.topViewController
        if navigation.viewControllers.count == 3 && still(detail) {
            screens.append(path(navigation))
            progress.route(DealerPresentation.modal("alert", style: .overFullScreen),
                           to: Text("alert"), id: "alert", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [progress.host], "alert popup arrived", until: { [self] in progress.host.records.last?.viewController?.title == "alert"
            && still(progress.host.records.last?.viewController) })
        let popup = progress.host.records.last?.viewController
        print("DD3_POPUP_CONTEXT presenter=\(popup?.presentingViewController?.title ?? "nil") top=\(topMost(navigation).title ?? "nil") window=\(popup?.viewIfLoaded?.window != nil)")
        let popupArrivedAboveDetail = popup?.title == "alert"
            && still(popup) && popup.map { topMost(navigation) === $0 } == true
        if popupArrivedAboveDetail { screens.append("progressDetail>alert") }
        if still(popup) {
            progress.popLast { completed += 1 }
            Await.awaitHostIdle(of: [progress.host], "alert popup closed", until: { [self] in completed == 1 && dismissed == 1 && popup?.viewIfLoaded?.window == nil })
        }
        if navigation.viewControllers.count == 3 && still(detail) {
            progress.popLast { completed += 1 }
            Await.awaitHostIdle(of: [progress.host], "progressDetail popped", until: { [self] in completed == 2 && dismissed == 2 && navigation.viewControllers.count == 2 })
        }
        screens.append(path(navigation))
        if still(progressHost) { navigation.popViewController(animated: false) }
        Await.awaitObserved("back to root after UIKit pop", until: { [self] in navigation.viewControllers.count == 1 && still(root) })
        screens.append(path(navigation))
        var failures = progress.lifecycleFailures + assertionMessages
        if !popupArrivedAboveDetail { failures.append("popup did not attach above app-pushed progress detail") }
        if screens != ["home", "home>progressRecord", "home>progressRecord>progressDetail",
                       "progressDetail>alert", "home>progressRecord", "home"] {
            failures.append("topMost UIKit push or nested route order changed")
        }
        if dismissed != 2 { failures.append("DD3 onDismiss=\(dismissed), expected 2") }
        if completed != 2 { failures.append("DD3 completion=\(completed), expected 2") }
        if !progress.host.records.isEmpty { failures.append("nested progress routes remained") }
        finish("DD3", screens, dismissed, completed, failures)
    }

    func testDD4_globalUIKitCarDetailPushThenBidPopupChain() {
        func topMost(_ controller: UIViewController) -> UIViewController {
            if let presented = controller.presentedViewController { return topMost(presented) }
            if let navigation = controller as? UINavigationController {
                return topMost(navigation.visibleViewController ?? navigation)
            }
            return controller
        }
        let root = UIViewController(); root.title = "home"
        let navigation = UINavigationController(rootViewController: root)
        show(navigation)
        Await.awaitObserved("root on screen", until: { [self] in still(root) })
        let car = makeCoordinator(container: .floatingPanel)
        let carHost = UIHostingController(rootView: car.view()); carHost.title = "carDetail"
        var screens = [path(navigation)]
        var dismissed = 0, completed = 0
        let appTop = topMost(navigation)
        if still(appTop), let appNavigation = appTop.navigationController {
            appNavigation.pushViewController(carHost, animated: false)
        }
        Await.awaitObserved("carDetail pushed and bound", until: { [self] in navigation.topViewController === carHost && still(carHost) && car.host.base != nil })
        if still(carHost) { screens.append(path(navigation)) }
        if still(carHost) {
            car.route(DealerPresentation.modal("bidInput", style: .overFullScreen),
                      to: Text("bidInput"), id: "bidInput", onDismiss: {
                dismissed += 1
                car.route(DealerPresentation.modal("bidWarning", style: .overFullScreen),
                          to: Text("bidWarning"), id: "bidWarning", onDismiss: { dismissed += 1 })
            })
        }
        Await.awaitHostIdle(of: [car.host], "bidInput popup arrived", until: { [self] in car.host.records.last?.viewController?.title == "bidInput"
            && still(car.host.records.last?.viewController) })
        let bid = car.host.records.last?.viewController
        let bidArrived = bid?.title == "bidInput" && still(bid)
            && bid.map { topMost(navigation) === $0 } == true
        if bidArrived { screens.append("carDetail>bidInput") }
        if bidArrived {
            car.popLast { completed += 1 }
            Await.awaitHostIdle(of: [car.host], "bidInput closed", until: { [self] in completed == 1 && dismissed == 1 })
        }
        Await.awaitHostIdle(of: [car.host], "bidWarning popup arrived", until: { [self] in car.host.records.last?.viewController?.title == "bidWarning"
            && still(car.host.records.last?.viewController) })
        let warning = car.host.records.last?.viewController
        let warningArrived = warning?.title == "bidWarning" && still(warning)
            && warning.map { topMost(navigation) === $0 } == true
        if warningArrived { screens.append("carDetail>bidWarning") }
        if warningArrived {
            car.popLast { completed += 1 }
            Await.awaitHostIdle(of: [car.host], "bidWarning closed", until: { [self] in completed == 2 && dismissed == 2 && car.host.records.isEmpty })
        }
        if still(carHost) { navigation.popViewController(animated: false) }
        Await.awaitObserved("back to root after UIKit pop", until: { [self] in navigation.viewControllers.count == 1 && still(root) })
        screens.append(path(navigation))
        var failures = car.lifecycleFailures + assertionMessages
        if !bidArrived { failures.append("bid popup did not arrive above app-pushed car detail") }
        if !warningArrived { failures.append("warning popup did not arrive after bid close") }
        if screens != ["home", "home>carDetail", "carDetail>bidInput", "carDetail>bidWarning", "home"] {
            failures.append("global UIKit push/popup chain order changed")
        }
        if dismissed != 2 { failures.append("DD4 onDismiss=\(dismissed), expected 2") }
        if completed != 2 { failures.append("DD4 completion=\(completed), expected 2") }
        if !car.host.records.isEmpty { failures.append("car-detail popup routes remained") }
        finish("DD4", screens, dismissed, completed, failures)
    }

    func testDC1_fivePopupWarnings_chainFromViewDisappearance() {
        let coordinator = makeCoordinator(container: .floatingPanel)
        let auction = UIViewController(); auction.title = "auction"
        let navigation = UINavigationController(rootViewController: auction)
        show(navigation)
        let root = UIHostingController(rootView: coordinator.view()); root.title = "carDetail"
        navigation.pushViewController(root, animated: false)
        Await.awaitObserved("carDetail host bound", until: { [self] in still(root) && coordinator.host.base != nil })
        var screens = ["carDetail"]
        var dismissed = 0, completed = 0
        let names = ["lowPrice", "highPrice", "lastBid", "firstLeaseBid", "corporateZero"]
        func routeWarning(_ index: Int) {
            guard index < names.count else { return }
            let title = names[index]
            let content = Text(title).onDisappear {
                if index + 1 < names.count { routeWarning(index + 1) }
            }
            coordinator.route(DealerPresentation.modal(title, style: .overFullScreen),
                              to: content, id: title, onDismiss: { dismissed += 1 })
        }
        routeWarning(0)
        for name in names {
            Await.awaitHostIdle(of: [coordinator.host], "warning popup arrived", until: { [self] in (coordinator.host.records.last?.viewController?.title == name
                && coordinator.host.records.last?.state == .live
                && still(coordinator.host.records.last?.viewController))
                || !coordinator.lifecycleFailures.isEmpty })
            guard let popup = coordinator.host.records.last?.viewController, still(popup) else { break }
            screens.append("carDetail>\(name)")
            coordinator.popLast { completed += 1 }
            Await.awaitHostIdle(of: [coordinator.host], "warning popup completion ran", until: { [self] in completed == screens.count - 1 })
        }
        screens.append("carDetail")
        var failures = coordinator.lifecycleFailures + assertionMessages
        let expected = ["carDetail"] + names.map { "carDetail>\($0)" } + ["carDetail"]
        if screens != expected { failures.append("warning order/arrival differs: \(screens)") }
        if dismissed != 5 { failures.append("warning onDismiss=\(dismissed), expected 5") }
        if completed != 5 { failures.append("warning completion=\(completed), expected 5") }
        if !coordinator.host.records.isEmpty { failures.append("warning route stack is not empty") }
        finish("DC1", screens, dismissed, completed, failures)
    }

    func testDM2_reservationSheetThenApplicationModalThenCardManagement() {
        let coordinator = makeCoordinator(container: .plain)
        let root = UIHostingController(rootView: coordinator.view()); root.title = "driverOptions"
        show(root)
        Await.awaitObserved("root host bound", until: { [self] in still(root) && coordinator.host.base != nil })
        var screens = ["driverOptions"]
        var dismissed = 0, completed = 0
        coordinator.route(DealerPresentation.modal("reservation", style: .pageSheet),
                          to: Text("reservation"), id: "reservation", onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [coordinator.host], "reservation sheet arrived", until: { [self] in still(root.presentedViewController) })
        let reservationArrived = root.presentedViewController?.title == "reservation" && still(root.presentedViewController)
        screens.append("driverOptions>reservation")
        coordinator.popLast {
            completed += 1
            coordinator.route(DealerPresentation.modal("application"),
                              to: Text("application"), id: "application", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [coordinator.host], "application modal arrived", until: { [self] in root.presentedViewController?.title == "application" && still(root.presentedViewController) })
        let applicationArrived = root.presentedViewController?.title == "application" && still(root.presentedViewController)
        screens.append("driverOptions>application")
        var cardAwaitResumed = false
        _ = Task { @MainActor in
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                coordinator.route(to: \.cardManagement, onDismiss: {
                    dismissed += 1
                    continuation.resume()
                })
            }
            cardAwaitResumed = true
        }
        Await.awaitHostIdle(of: [coordinator.host], "cardManagement arrived", until: { [self] in root.presentedViewController?.presentedViewController?.title == "cardManagement"
            && still(root.presentedViewController?.presentedViewController) })
        let cardArrived = root.presentedViewController?.presentedViewController?.title == "cardManagement"
            && still(root.presentedViewController?.presentedViewController)
        screens.append("driverOptions>application>cardManagement")
        coordinator.popLast { completed += 1 }
        Await.awaitHostIdle(of: [coordinator.host], "cardManagement closed", until: { [self] in root.presentedViewController?.presentedViewController == nil
            && completed == 2 && cardAwaitResumed })
        coordinator.popLast { completed += 1 }
        Await.awaitHostIdle(of: [coordinator.host], "application closed", until: { [self] in root.presentedViewController == nil && completed == 3 })
        Await.awaitHostIdle(of: [coordinator.host], "application onDismiss ran", until: { [self] in dismissed == 3 })
        var historyArrived = false
        let history = makeCoordinator(container: .hiddenNavigation)
        if root.presentedViewController == nil && still(root) {
            coordinator.route(DealerPresentation.modal("history"), to: history,
                              id: "history", onDismiss: { dismissed += 1 })
            Await.awaitHostIdle(of: [coordinator.host, history.host], "history modal arrived", until: { [self] in root.presentedViewController?.title == "history"
                && still(root.presentedViewController) && still(history.innerNavigation?.topViewController) })
            historyArrived = root.presentedViewController?.title == "history"
                && still(root.presentedViewController) && still(history.innerNavigation?.topViewController)
            if historyArrived {
                screens.append("driverOptions>history")
                coordinator.popLast { completed += 1 }
                Await.awaitHostIdle(of: [coordinator.host, history.host], "history closed", until: { [self] in root.presentedViewController == nil && completed == 4 })
                Await.awaitHostIdle(of: [coordinator.host, history.host], "history onDismiss ran", until: { [self] in dismissed == 4 })
            }
        }
        screens.append("driverOptions")
        var failures = coordinator.lifecycleFailures + assertionMessages
        if !reservationArrived { failures.append("reservation sheet did not arrive") }
        if !applicationArrived { failures.append("application modal did not arrive after reservation dismissal") }
        if !cardArrived { failures.append("card management did not arrive over application") }
        if !cardAwaitResumed { failures.append("await route(cardManagement) did not resume") }
        if !historyArrived { failures.append("history after application reset did not arrive") }
        if completed != 4 { failures.append("delivery completion=\(completed), expected 4") }
        if dismissed != 4 { failures.append("delivery onDismiss=\(dismissed), expected 4") }
        if root.presentedViewController != nil { failures.append("delivery modal remains presented") }
        failures += history.lifecycleFailures
        finish("DM2", screens, dismissed, completed, failures)
    }

    func testDX1_concurrentWebModalAndAutoSheet_arriveOrFailVisibly() {
        let coordinator = makeCoordinator(container: .plain)
        let root = UIHostingController(rootView: coordinator.view()); root.title = "home"
        show(root)
        Await.awaitObserved("root host bound", until: { [self] in still(root) && coordinator.host.base != nil })
        var screens = ["home"]
        var dismissed = 0, completed = 0
        coordinator.route(DealerPresentation.modal("membershipWeb"),
                          to: Text("membershipWeb"), id: "membershipWeb", onDismiss: { dismissed += 1 })
        coordinator.route(DealerPresentation.modal("autoDeliveryOnboarding", style: .pageSheet),
                          to: Text("autoDeliveryOnboarding"), id: "autoDeliveryOnboarding",
                          onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [coordinator.host], "both routes recorded or a failure reported", until: { [self] in coordinator.host.records.count >= 2 || !coordinator.lifecycleFailures.isEmpty })
        Await.awaitHostIdle(of: [coordinator.host], "first modal arrived", until: { [self] in still(root.presentedViewController) })
        if let first = root.presentedViewController { screens.append("home>\(first.title ?? "untitled")") }
        Await.awaitHostIdle(of: [coordinator.host], "second modal arrived or a failure reported", until: { [self] in still(root.presentedViewController?.presentedViewController)
            || coordinator.lifecycleFailures.count > 0 })
        if let second = root.presentedViewController?.presentedViewController {
            screens.append("home>membershipWeb>\(second.title ?? "untitled")")
        }
        var failures = coordinator.lifecycleFailures + assertionMessages
        if screens != ["home", "home>membershipWeb", "home>membershipWeb>autoDeliveryOnboarding"] {
            failures.append("web and auto sheet did not both arrive in order")
        }
        finish("DX1", screens, dismissed, completed, failures)
    }

    func testDP5_reviewCancelPopupClosesTwoLayersInOrder() {
        let coordinator = makeCoordinator(container: .plain)
        let root = UIHostingController(rootView: coordinator.view()); root.title = "progressRecord"
        show(root)
        Await.awaitObserved("root host bound", until: { [self] in still(root) && coordinator.host.base != nil })
        var screens = ["progressRecord"]
        var dismissed = 0, completed = 0
        coordinator.route(DealerPresentation.modal("reviewWrite"), to: Text("reviewWrite"),
                          id: "reviewWrite", onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [coordinator.host], "reviewWrite arrived", until: { [self] in root.presentedViewController?.title == "reviewWrite" && still(root.presentedViewController) })
        let review = root.presentedViewController
        let reviewArrived = review?.title == "reviewWrite" && still(review)
        screens.append("progressRecord>reviewWrite")
        if reviewArrived {
            coordinator.route(DealerPresentation.modal("cancelConfirm", style: .overFullScreen),
                              to: Text("cancelConfirm"), id: "cancelConfirm",
                              onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [coordinator.host], "cancelConfirm arrived", until: { [self] in review?.presentedViewController?.title == "cancelConfirm"
            && still(review?.presentedViewController) })
        let confirmArrived = review?.presentedViewController?.title == "cancelConfirm"
            && still(review?.presentedViewController)
        screens.append("progressRecord>reviewWrite>cancelConfirm")
        if confirmArrived {
            // ProgressRecordCoordinator.makeCustomerReviewCancelConfirm uses this exact nested close.
            coordinator.popLast {
                completed += 1
                coordinator.popLast { completed += 1 }
            }
        }
        Await.awaitHostIdle(of: [coordinator.host], "both layers closed", until: { [self] in completed == 2 && root.presentedViewController == nil })
        Await.awaitHostIdle(of: [coordinator.host], "onDismiss ran twice", until: { [self] in dismissed == 2 })
        screens.append("progressRecord")
        var failures = coordinator.lifecycleFailures + assertionMessages
        if !reviewArrived { failures.append("reviewWrite fullScreen did not arrive") }
        if !confirmArrived { failures.append("cancelConfirm popup did not arrive") }
        if completed != 2 { failures.append("nested popLast completion=\(completed), expected 2") }
        if dismissed != 2 { failures.append("nested popLast onDismiss=\(dismissed), expected 2") }
        if root.presentedViewController != nil { failures.append("reviewWrite remained presented") }
        finish("DP5", screens, dismissed, completed, failures)
    }

    func testDP2_popToRootAwaitThenPopupAndPush() {
        let coordinator = makeCoordinator(container: .plain)
        let root = UIHostingController(rootView: coordinator.view()); root.title = "progressRecord"
        let navigation = UINavigationController(rootViewController: root)
        show(navigation)
        Await.awaitObserved("root host bound", until: { [self] in still(root) && coordinator.host.base != nil })
        var screens = ["progressRecord"]
        var dismissed = 0, completed = 0
        var allPushesArrived = true
        for title in ["detail", "bidConfirm", "consignment"] {
            coordinator.route(DealerPresentation.push(title), to: Text(title), id: title,
                              onDismiss: { dismissed += 1 })
            Await.awaitHostIdle(of: [coordinator.host], "setup push arrived", until: { [self] in navigation.topViewController?.title == title && still(navigation.topViewController) })
            let arrived = navigation.topViewController?.title == title && still(navigation.topViewController)
            allPushesArrived = allPushesArrived && arrived
            screens.append(path(navigation))
        }
        if allPushesArrived {
            coordinator.route(DealerPresentation.modal("bidResult", style: .pageSheet),
                              to: Text("bidResult"), id: "bidResult", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [coordinator.host], "bidResult modal arrived", until: { [self] in navigation.topViewController?.presentedViewController?.title == "bidResult"
            && still(navigation.topViewController?.presentedViewController) })
        let resultArrived = navigation.topViewController?.presentedViewController?.title == "bidResult"
            && still(navigation.topViewController?.presentedViewController)
        screens.append("progressRecord>detail>bidConfirm>consignment>bidResult")
        var popupRequested = false
        if resultArrived {
            // ProgressRecordViewModel awaits popToRoot completion before refresh and the next route.
            coordinator.popToRoot {
                completed += 1
                Task { @MainActor in
                    // Delay producer, kept: the 100 ms is the mocked refresh/network latency the app awaits after
                    // popToRoot, not a wait for any event; the wait for its result is the host idle below.
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    popupRequested = true
                    coordinator.route(DealerPresentation.modal("dealerStudy", style: .overFullScreen),
                                      to: Text("dealerStudy"), id: "dealerStudy",
                                      onDismiss: { dismissed += 1 })
                }
            }
        }
        Await.awaitHostIdle(of: [coordinator.host], "dealerStudy arrived after popToRoot", until: { [self] in popupRequested && navigation.viewControllers.count == 1
            && still(root.presentedViewController) })
        let popupArrived = popupRequested && navigation.viewControllers.count == 1
            && root.presentedViewController?.title == "dealerStudy" && still(root.presentedViewController)
        screens.append("progressRecord>dealerStudy")
        if popupArrived {
            coordinator.popLast { completed += 1 }
            Await.awaitHostIdle(of: [coordinator.host], "dealerStudy closed", until: { [self] in root.presentedViewController == nil && completed == 2 })
            coordinator.route(DealerPresentation.push("consignmentDelivery"),
                              to: Text("consignmentDelivery"), id: "consignmentDelivery")
            Await.awaitHostIdle(of: [coordinator.host], "consignmentDelivery push arrived", until: { [self] in navigation.topViewController?.title == "consignmentDelivery"
                && still(navigation.topViewController) })
        }
        let finalPushArrived = navigation.topViewController?.title == "consignmentDelivery"
            && still(navigation.topViewController)
        screens.append("progressRecord>consignmentDelivery")
        var failures = coordinator.lifecycleFailures + assertionMessages
        if !allPushesArrived { failures.append("one of three setup pushes did not arrive") }
        if !resultArrived { failures.append("bidResult modal did not arrive") }
        if !popupArrived { failures.append("dealerStudy did not arrive after popToRoot await") }
        if !finalPushArrived { failures.append("consignmentDelivery push did not arrive") }
        if completed != 2 { failures.append("completion=\(completed), expected 2") }
        if dismissed != 5 { failures.append("onDismiss=\(dismissed), expected 5") }
        finish("DP2", screens, dismissed, completed, failures)
    }

    func testDP1_threeNestedCoordinatorPushesDismissOneLevelEach() {
        let progress = makeCoordinator(container: .plain)
        let root = UIHostingController(rootView: progress.view()); root.title = "progressRecord"
        let navigation = UINavigationController(rootViewController: root)
        show(navigation)
        Await.awaitObserved("root host bound", until: { [self] in still(root) && progress.host.base != nil })
        let bid = makeCoordinator(container: .plain)
        let information = makeCoordinator(container: .plain)
        let delivery = makeCoordinator(container: .plain)
        var screens = ["progressRecord"]
        var dismissed = 0, completed = 0
        progress.route(DealerPresentation.push("bidConfirm"), to: bid, id: "bidConfirm",
                       onDismiss: { dismissed += 1 })
        Await.awaitHostIdle(of: [progress.host, bid.host, information.host, delivery.host], "bidConfirm push arrived", until: { [self] in navigation.viewControllers.count == 2 && still(navigation.topViewController)
            && bid.host.base != nil })
        let bidArrived = navigation.topViewController?.title == "bidConfirm"
            && still(navigation.topViewController)
        screens.append(path(navigation))
        if bidArrived {
            bid.route(DealerPresentation.push("importantInformation"), to: information,
                      id: "importantInformation", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [progress.host, bid.host, information.host, delivery.host], "importantInformation push arrived", until: { [self] in navigation.viewControllers.count == 3 && still(navigation.topViewController)
            && information.host.base != nil })
        let infoArrived = navigation.topViewController?.title == "importantInformation"
            && still(navigation.topViewController)
        screens.append(path(navigation))
        if infoArrived {
            information.route(DealerPresentation.push("delivery"), to: delivery,
                              id: "delivery", onDismiss: { dismissed += 1 })
        }
        Await.awaitHostIdle(of: [progress.host, bid.host, information.host, delivery.host], "delivery push arrived", until: { [self] in navigation.viewControllers.count == 4 && still(navigation.topViewController)
            && delivery.host.base != nil })
        let deliveryArrived = navigation.topViewController?.title == "delivery"
            && still(navigation.topViewController)
        screens.append(path(navigation))
        if deliveryArrived { delivery.dismissCoordinator { completed += 1 } }
        Await.awaitHostIdle(of: [progress.host, bid.host, information.host, delivery.host], "delivery dismissed", until: { [self] in navigation.viewControllers.count == 3 && completed == 1 && dismissed == 1 })
        screens.append(path(navigation))
        if navigation.viewControllers.count == 3 && still(navigation.topViewController) {
            information.dismissCoordinator { completed += 1 }
        }
        Await.awaitHostIdle(of: [progress.host, bid.host, information.host, delivery.host], "information dismissed", until: { [self] in navigation.viewControllers.count == 2 && completed == 2 && dismissed == 2 })
        screens.append(path(navigation))
        if navigation.viewControllers.count == 2 && still(navigation.topViewController) {
            bid.dismissCoordinator { completed += 1 }
        }
        Await.awaitHostIdle(of: [progress.host, bid.host, information.host, delivery.host], "bid dismissed", until: { [self] in navigation.viewControllers.count == 1 && completed == 3 && dismissed == 3 })
        screens.append(path(navigation))
        var failures = progress.lifecycleFailures + bid.lifecycleFailures
            + information.lifecycleFailures + delivery.lifecycleFailures + assertionMessages
        if !bidArrived { failures.append("bidConfirm child push did not arrive") }
        if !infoArrived { failures.append("importantInformation child push did not arrive") }
        if !deliveryArrived { failures.append("delivery child push did not arrive") }
        if screens != ["progressRecord", "progressRecord>bidConfirm",
                       "progressRecord>bidConfirm>importantInformation",
                       "progressRecord>bidConfirm>importantInformation>delivery",
                       "progressRecord>bidConfirm>importantInformation",
                       "progressRecord>bidConfirm", "progressRecord"] {
            failures.append("nested coordinator push/dismiss order changed")
        }
        if completed != 3 { failures.append("nested dismiss completion=\(completed), expected 3") }
        if dismissed != 3 { failures.append("nested onDismiss=\(dismissed), expected 3") }
        if !progress.host.records.isEmpty || !bid.host.records.isEmpty || !information.host.records.isEmpty {
            failures.append("nested coordinator route remained after dismissal")
        }
        finish("DP1", screens, dismissed, completed, failures)
    }


}
