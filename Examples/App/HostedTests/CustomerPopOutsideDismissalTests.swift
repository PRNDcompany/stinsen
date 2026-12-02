import Stinsen
import SwiftUI
import UIKit
import XCTest

// UV3b-C2-S4d. Comparison host only (FixtureTools/prepare_s4d_host.py): compiled on the new core
// and on Stinsen 2.1.1 with the customer lib's push presentation, hosting controller and
// HiddenNavigationView copied in. Not part of the Examples app project.
//
// Input: a plain app-made navigation controller (HiddenNavigationController, no Stinsen delegate
// proxy), a coordinator route pushed onto it with `route(to:onDismiss:)`, then a pop from outside
// the coordinator. The test records when `onDismiss` is called. Everything except the last
// assertion of each test is an observation, not a check.
//
// Outside pop paths (`PopPath`), same observation and same assertion for each:
//   popToRoot  navigation.popToRootViewController(animated: true). The first S4d pair.
//   backButton navigation.popViewController(animated: true). SUBSTITUTE, not a bar tap: the customer
//              HiddenNavigationController forces `isNavigationBarHidden` to true, so no
//              UINavigationBar back button exists in that app (its on-screen back button is a SwiftUI
//              view calling `dismissMode`, a coordinator-driven path this file does not cover).
//   swipeBack  a real edge swipe: the test writes `S4D-swipe` (window-point coordinates) into its
//              temporary directory and run.sh's FixtureTools/s4d_hid.py performs it with idb HID on the
//              same simulator. If no pop happens within 8 s the swipe is recorded as `synthesis_failed`
//              and `popViewController` is called instead (`via=substitute...`); that run is NOT a swipe
//              observation.

#if C4A_NEW_CORE
private let column = "new"
#else
private let column = "v211"
#endif

private extension AnyPresentationType {
    /// A push whose screen is a stock `UIHostingController` (no `removeChildren`).
    static func hostingPush() -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in UIHostingController(rootView: content) },
            present: { parent, viewController in
                parent.getNearestNavigationController()?.pushViewController(viewController, animated: true)
            },
            dismiss: { viewController in
                viewController.navigationController?.popViewController(animated: true)
            }
        ))
    }
}

@MainActor
private final class Trace {
    let variant: String
    let path: String
    let start = ProcessInfo.processInfo.systemUptime
    var fired = [(name: String, at: Int)]()
    weak var navigation: UINavigationController?
    weak var pushed: UIViewController?

    init(_ variant: String, path: String) { self.variant = variant; self.path = path }

    var now: Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }

    func log(_ event: String, _ detail: String = "") {
        print("S4D_EVENT col=\(column) variant=\(variant) path=\(path) t=\(now) ev=\(event) \(detail)")
    }

    func firedCount(_ name: String) -> Int { fired.filter { $0.name == name }.count }

    func onDismiss(_ name: String) -> () -> Void {
        {
            self.fired.append((name, self.now))
            self.log("onDismiss", "name=\(name)")
        }
    }
}

@MainActor
private final class Sell: NavigationCoordinatable {
    let stack = Stinsen.NavigationStack<Sell>(initial: \.root)
    let trace: Trace
    @Root var root = makeRoot
    @Route(.hostingPush()) var plain = makePage
    @Route(.hostingPush()) var plainOther = makePage
    @Route(.push()) var prnd = makePage
    @Route(.push()) var prndOther = makePage
    init(_ trace: Trace) { self.trace = trace }

    func makeRoot() -> some View { Text("sell root") }
    func makePage() -> some View { Text("sell page") }
    func customize(_ view: AnyView) -> some View {
        HiddenNavigationView { view }.onSetNavigationController { [weak trace] in
            trace?.navigation = $0
        }.ignoresSafeArea()
    }
}

// UIKit getters hand back autoreleased objects. 2.1.1 calls onDismiss from the pushed screen's
// deinit, so nothing in this test may keep that screen alive until the test method returns:
// every UIKit read or call that can touch it runs in its own pool.
@MainActor
private func navCount(_ navigation: UINavigationController) -> Int {
    autoreleasepool { navigation.viewControllers.count }
}

@MainActor
private func isSettled(_ navigation: UINavigationController) -> Bool {
    autoreleasepool { navigation.transitionCoordinator == nil }
}

@MainActor
private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    while !condition(), ProcessInfo.processInfo.systemUptime < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    return condition()
}

private enum PopPath: String { case popToRoot, backButton, swipeBack }

private let swipeRequestName = "S4D-swipe"

@MainActor
final class CustomerPopOutsideDismissalTests: XCTestCase {
    private enum Kind: String { case plainHosting, prndHosting }

    func testPopToRootFromOutside_plainUIHostingController() throws {
        try observe(.plainHosting)
    }

    func testPopToRootFromOutside_prndHostingController() throws {
        try observe(.prndHosting)
    }

    func testBackButtonFromOutside_plainUIHostingController() throws {
        try observe(.plainHosting, path: .backButton)
    }

    func testBackButtonFromOutside_prndHostingController() throws {
        try observe(.prndHosting, path: .backButton)
    }

    func testSwipeBackFromOutside_plainUIHostingController() throws {
        try observe(.plainHosting, path: .swipeBack)
    }

    func testSwipeBackFromOutside_prndHostingController() throws {
        try observe(.prndHosting, path: .swipeBack)
    }

    /// Edge swipe through idb HID (run by s4d_hid.py), request via a file in the app's tmp.
    private func requestEdgeSwipe(on navigation: UINavigationController) throws {
        let rect = autoreleasepool { navigation.view.convert(navigation.view.bounds, to: nil) }
        let coordinates = [rect.minX + 2, rect.midY, rect.maxX - 10, rect.midY]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(swipeRequestName)
        try coordinates.map { String(Int($0)) }.joined(separator: " ").write(to: url, atomically: true, encoding: .utf8)
    }

    private func clearSwipeRequest() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(swipeRequestName))
    }

    private func observe(_ kind: Kind, path: PopPath = .popToRoot) throws {
        let trace = Trace(kind.rawValue, path: path.rawValue)
        clearSwipeRequest()
        let sell = Sell(trace)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        let root = UIHostingController(rootView: sell.view())
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer {
            clearSwipeRequest()
            root.dismiss(animated: false)
            window.isHidden = true
            previous?.makeKey()
        }

        // Setup: the app-made navigation controller shows the coordinator root.
        let rooted = pump(until: { autoreleasepool { trace.navigation?.topViewController?.viewIfLoaded?.window === window } }, timeout: 3)
        trace.log("rooted", "ok=\(rooted)")
        guard rooted, let navigation = trace.navigation else { return XCTFail("navigation controller did not appear") }
        trace.log("nav", "delegate=\(navigation.delegate.map { String(describing: type(of: $0)) } ?? "nil")")

        // Push through the coordinator, with onDismiss.
        _ = autoreleasepool {
            switch kind {
            case .plainHosting: sell.route(to: \.plain, onDismiss: trace.onDismiss("first"))
            case .prndHosting: sell.route(to: \.prnd, onDismiss: trace.onDismiss("first"))
            }
        }
        let pushedUp = pump(until: { navCount(navigation) == 2 && isSettled(navigation) }, timeout: 3)
        _ = pump(until: { false }, timeout: 0.3)   // let appearance callbacks finish
        autoreleasepool {
            trace.pushed = navigation.viewControllers.last
            trace.log("pushed", "ok=\(pushedUp) navCount=\(navigation.viewControllers.count) vc=\(trace.pushed.map { String(describing: type(of: $0)) } ?? "nil") children=\(trace.pushed?.children.count ?? -1) fired=\(trace.fired.count)")
        }
        guard pushedUp else { return XCTFail("route did not push onto the navigation controller") }

        // The outside pop.
        let popStart = trace.now
        let via: String
        switch path {
        case .popToRoot:
            autoreleasepool { _ = navigation.popToRootViewController(animated: true) }
            via = "popToRootViewController"
        case .backButton:
            autoreleasepool { _ = navigation.popViewController(animated: true) }
            via = "substitute_popViewController(no_bar_back_button)"
        case .swipeBack:
            try requestEdgeSwipe(on: navigation)
            trace.log("swipeRequested")
            if pump(until: { navCount(navigation) == 1 && isSettled(navigation) }, timeout: 8) {
                via = "hid_edge_swipe"
            } else {
                clearSwipeRequest()
                trace.log("swipeSynthesisFailed", "navCount=\(navCount(navigation))")
                autoreleasepool { _ = navigation.popViewController(animated: true) }
                via = "synthesis_failed->substitute_popViewController"
            }
        }
        trace.log("popStarted", "via=\(via)")
        let poppedDone = pump(until: { navCount(navigation) == 1 && isSettled(navigation) }, timeout: 3)
        let popDone = trace.now
        trace.log("popDone", "ok=\(poppedDone) navCount=\(navCount(navigation)) fired=\(trace.fired.count) pushedAlive=\(trace.pushed != nil) children=\(trace.pushed?.children.count ?? -1)")

        // Observe: does onDismiss come without any further coordinator call?
        _ = pump(until: { trace.firedCount("first") > 0 }, timeout: 2)
        _ = pump(until: { false }, timeout: 0.5)   // catches a second call
        let firstCalls = trace.firedCount("first")
        let timing: String
        if let at = trace.fired.first(where: { $0.name == "first" })?.at {
            timing = at <= popDone + 50 ? "immediate" : "late+\(at - popDone)ms"
        } else {
            timing = "never_within_2s"
        }
        trace.log("observed", "firstCalls=\(firstCalls) timing=\(timing) popStart=\(popStart) popDone=\(popDone) pushedAlive=\(trace.pushed != nil)")

        // Judgment (the 2.1.1 expectation), recorded before the next coordinator call below can
        // change the answer.
        let verdictCalls = firstCalls

        // The next coordinator call: does it bring onDismiss up to date?
        _ = autoreleasepool {
            switch kind {
            case .plainHosting: sell.route(to: \.plainOther, onDismiss: trace.onDismiss("other"))
            case .prndHosting: sell.route(to: \.prndOther, onDismiss: trace.onDismiss("other"))
            }
        }
        _ = pump(until: { navCount(navigation) == 2 && isSettled(navigation) }, timeout: 1.5)
        _ = pump(until: { false }, timeout: 0.3)
        trace.log("afterNextCall", "firstCalls=\(trace.firedCount("first")) otherCalls=\(trace.firedCount("other")) navCount=\(navCount(navigation)) fired=\(trace.fired.map { "\($0.name)@\($0.at)" })")
        print("S4D_SUMMARY col=\(column) variant=\(kind.rawValue) path=\(path.rawValue) via=\(via) timing=\(timing) firstCallsBeforeNextCall=\(verdictCalls) firstCallsAfterNextCall=\(trace.firedCount("first"))")

        XCTAssertEqual(verdictCalls, 1, "2.1.1 expectation: onDismiss once within the settle window after an outside popToRoot (\(column) \(kind.rawValue): \(timing))")
    }
}
