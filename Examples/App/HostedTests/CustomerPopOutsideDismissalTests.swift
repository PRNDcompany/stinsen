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
//
// S4F-A2 paths (separate methods below, own judgment; the six above are unchanged):
//   popToRootTwoDeep   two coordinator pushes (onDismiss `first`, then `second`), then
//                      navigation.popToRootViewController(animated: true). Each must fire exactly once.
//   swipeBackCancelled a short, slow edge drag through the same HID helper (request `S4D-swipe-cancel`)
//                      that UIKit cancels. onDismiss must not fire and the screen must stay (navCount 2).
//                      The cancel is proven through the transition coordinator (isInteractive, then
//                      isCancelled); without that proof the run is recorded `via=synthesis_failed` and fails.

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

private enum PopPath: String { case popToRoot, backButton, swipeBack }

private let swipeRequestName = "S4D-swipe"
private let swipeCancelRequestName = "S4D-swipe-cancel"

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

    func testPopToRootTwoDeepFromOutside_plainUIHostingController() throws {
        try observeTwoDeep(.plainHosting)
    }

    func testPopToRootTwoDeepFromOutside_prndHostingController() throws {
        try observeTwoDeep(.prndHosting)
    }

    func testSwipeBackCancelledFromOutside_plainUIHostingController() throws {
        try observeCancelledSwipe(.plainHosting)
    }

    func testSwipeBackCancelledFromOutside_prndHostingController() throws {
        try observeCancelledSwipe(.prndHosting)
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
        let rooted = Await.awaitObserved("the navigation controller shows the coordinator root", timeout: 3) { autoreleasepool { trace.navigation?.topViewController?.viewIfLoaded?.window === window } }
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
        let pushedUp = Await.awaitHostIdle(of: [sell.host], "the route is pushed and UIKit is settled", until: { navCount(navigation) == 2 && isSettled(navigation) }, timeout: 3)
        Await.awaitHostIdle(of: [sell.host], "appearance callbacks of the push have finished")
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
            if Await.awaitObserved("the edge swipe pops the screen", timeout: 8, failsOnTimeout: false, until: { navCount(navigation) == 1 && isSettled(navigation) }) {
                via = "hid_edge_swipe"
            } else {
                clearSwipeRequest()
                trace.log("swipeSynthesisFailed", "navCount=\(navCount(navigation))")
                autoreleasepool { _ = navigation.popViewController(animated: true) }
                via = "synthesis_failed->substitute_popViewController"
            }
        }
        trace.log("popStarted", "via=\(via)")
        let poppedDone = Await.awaitHostIdle(of: [sell.host], "the outside pop is done and UIKit is settled", until: { navCount(navigation) == 1 && isSettled(navigation) }, timeout: 3)
        let popDone = trace.now
        trace.log("popDone", "ok=\(poppedDone) navCount=\(navCount(navigation)) fired=\(trace.fired.count) pushedAlive=\(trace.pushed != nil) children=\(trace.pushed?.children.count ?? -1)")

        // Observe: does onDismiss come without any further coordinator call?
        Await.awaitHostIdle(of: [sell.host], "onDismiss `first` is called", until: { trace.firedCount("first") > 0 }, timeout: 2)
        // Inverted, no sentinel: the test measures what happens with no further coordinator call, and a sentinel route is one.
        Await.awaitNothingMoreObserved("onDismiss `first` is called a second time", for: 0.5) { trace.firedCount("first") > 1 }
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
        Await.awaitHostIdle(of: [sell.host], "the next route is pushed and UIKit is settled", until: { navCount(navigation) == 2 && isSettled(navigation) }, timeout: 1.5)
        Await.awaitHostIdle(of: [sell.host], "appearance callbacks of the next push have finished")
        trace.log("afterNextCall", "firstCalls=\(trace.firedCount("first")) otherCalls=\(trace.firedCount("other")) navCount=\(navCount(navigation)) fired=\(trace.fired.map { "\($0.name)@\($0.at)" })")
        print("S4D_SUMMARY col=\(column) variant=\(kind.rawValue) path=\(path.rawValue) via=\(via) timing=\(timing) firstCallsBeforeNextCall=\(verdictCalls) firstCallsAfterNextCall=\(trace.firedCount("first"))")

        XCTAssertEqual(verdictCalls, 1, "2.1.1 expectation: onDismiss once within the settle window after an outside popToRoot (\(column) \(kind.rawValue): \(timing))")
    }

    // MARK: S4F-A2

    private final class CancelProbe {
        var ended = false
        var cancelled = false
    }

    /// Same window, app-made navigation controller and root as `observe`; runs `body` once rooted.
    private func withFixture(_ kind: Kind, path: String, body: (Trace, Sell, UINavigationController) throws -> Void) throws {
        let trace = Trace(kind.rawValue, path: path)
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

        let rooted = Await.awaitObserved("the navigation controller shows the coordinator root", timeout: 3) { autoreleasepool { trace.navigation?.topViewController?.viewIfLoaded?.window === window } }
        trace.log("rooted", "ok=\(rooted)")
        guard rooted, let navigation = trace.navigation else { return XCTFail("navigation controller did not appear") }
        try body(trace, sell, navigation)
    }

    /// Push through the coordinator and wait until the stack has `count` controllers and is settled.
    private func push(_ kind: Kind, _ sell: Sell, second: Bool, name: String, trace: Trace, navigation: UINavigationController, count: Int) -> Bool {
        _ = autoreleasepool {
            switch (kind, second) {
            case (.plainHosting, false): sell.route(to: \.plain, onDismiss: trace.onDismiss(name))
            case (.plainHosting, true): sell.route(to: \.plainOther, onDismiss: trace.onDismiss(name))
            case (.prndHosting, false): sell.route(to: \.prnd, onDismiss: trace.onDismiss(name))
            case (.prndHosting, true): sell.route(to: \.prndOther, onDismiss: trace.onDismiss(name))
            }
        }
        let up = Await.awaitHostIdle(of: [sell.host], "the route is pushed and UIKit is settled", until: { navCount(navigation) == count && isSettled(navigation) }, timeout: 3)
        Await.awaitHostIdle(of: [sell.host], "appearance callbacks of the push have finished")
        trace.log("pushed", "name=\(name) ok=\(up) navCount=\(navCount(navigation)) fired=\(trace.fired.count)")
        return up
    }

    private func observeTwoDeep(_ kind: Kind) throws {
        try withFixture(kind, path: "popToRootTwoDeep") { trace, sell, navigation in
            guard push(kind, sell, second: false, name: "first", trace: trace, navigation: navigation, count: 2) else {
                return XCTFail("first route did not push onto the navigation controller")
            }
            guard push(kind, sell, second: true, name: "second", trace: trace, navigation: navigation, count: 3) else {
                return XCTFail("second route did not push onto the navigation controller")
            }

            let popStart = trace.now
            autoreleasepool { _ = navigation.popToRootViewController(animated: true) }
            let via = "popToRootViewController"
            trace.log("popStarted", "via=\(via)")
            let poppedDone = Await.awaitHostIdle(of: [sell.host], "the outside pop is done and UIKit is settled", until: { navCount(navigation) == 1 && isSettled(navigation) }, timeout: 3)
            let popDone = trace.now
            trace.log("popDone", "ok=\(poppedDone) navCount=\(navCount(navigation)) fired=\(trace.fired.count)")

            // Settle window as in `observe`: wait for both, then 0.5 s more to catch a second call.
            Await.awaitHostIdle(of: [sell.host], "onDismiss `first` and `second` are called", until: { trace.firedCount("first") > 0 && trace.firedCount("second") > 0 }, timeout: 2)
            // Inverted, no sentinel: the test measures what happens with no further coordinator call, and a sentinel route is one.
            Await.awaitNothingMoreObserved("onDismiss is called a second time", for: 0.5) { trace.firedCount("first") > 1 || trace.firedCount("second") > 1 }
            let firstCalls = trace.firedCount("first")
            let secondCalls = trace.firedCount("second")
            @MainActor func timing(_ name: String) -> String {
                guard let at = trace.fired.first(where: { $0.name == name })?.at else { return "never_within_2s" }
                return at <= popDone + 50 ? "immediate" : "late+\(at - popDone)ms"
            }
            trace.log("observed", "firstCalls=\(firstCalls) secondCalls=\(secondCalls) popStart=\(popStart) popDone=\(popDone) fired=\(trace.fired.map { "\($0.name)@\($0.at)" })")
            print("S4D_SUMMARY col=\(column) variant=\(kind.rawValue) path=popToRootTwoDeep via=\(via) timingFirst=\(timing("first")) timingSecond=\(timing("second")) firstCalls=\(firstCalls) secondCalls=\(secondCalls)")

            XCTAssertEqual(firstCalls, 1, "onDismiss `first` once within the settle window after an outside popToRoot, two deep (\(column) \(kind.rawValue): \(timing("first")))")
            XCTAssertEqual(secondCalls, 1, "onDismiss `second` once within the settle window after an outside popToRoot, two deep (\(column) \(kind.rawValue): \(timing("second")))")
        }
    }

    private func observeCancelledSwipe(_ kind: Kind) throws {
        try withFixture(kind, path: "swipeBackCancelled") { trace, sell, navigation in
            guard push(kind, sell, second: false, name: "first", trace: trace, navigation: navigation, count: 2) else {
                return XCTFail("route did not push onto the navigation controller")
            }

            // Short (60 pt) and slow (the helper uses 1.5 s) drag from the left edge, then release.
            let rect = autoreleasepool { navigation.view.convert(navigation.view.bounds, to: nil) }
            let coordinates = [rect.minX + 2, rect.midY, rect.minX + 62, rect.midY]
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(swipeCancelRequestName)
            try coordinates.map { String(Int($0)) }.joined(separator: " ").write(to: url, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: url) }
            trace.log("swipeCancelRequested")

            // Proof of a cancelled interactive pop: an interactive transition appears, then ends cancelled.
            let probe = CancelProbe()
            var registered = false
            _ = Await.awaitObserved("the interactive pop ends", timeout: 8, failsOnTimeout: false, until: {
                autoreleasepool {
                    if !registered, let coordinator = navigation.transitionCoordinator, coordinator.isInteractive {
                        registered = true
                        coordinator.notifyWhenInteractionChanges { [probe] context in
                            probe.ended = true
                            probe.cancelled = context.isCancelled
                        }
                    }
                }
                return probe.ended
            })
            let proven = probe.ended && probe.cancelled
            let via = proven ? "hid_edge_drag_cancelled" : "synthesis_failed"
            trace.log("swipeCancelResult", "via=\(via) interactiveSeen=\(registered) ended=\(probe.ended) cancelled=\(probe.cancelled) navCount=\(navCount(navigation))")
            let settled = Await.awaitHostIdle(of: [sell.host], "UIKit is settled after the cancelled swipe", until: { isSettled(navigation) }, timeout: 3)
            // Inverted, no sentinel: a cancelled swipe must report nothing on its own; a sentinel route is a coordinator call.
            Await.awaitNothingMoreObserved("onDismiss is called after a cancelled swipe", for: 1.0) { trace.firedCount("first") > 0 }
            let verdictCalls = trace.firedCount("first")
            let navAfterCancel = navCount(navigation)
            trace.log("observed", "settled=\(settled) firstCalls=\(verdictCalls) navCount=\(navAfterCancel) fired=\(trace.fired.map { "\($0.name)@\($0.at)" })")
            guard proven else {
                print("S4D_SUMMARY col=\(column) variant=\(kind.rawValue) path=swipeBackCancelled via=\(via) firstCallsBeforeNextCall=\(verdictCalls) firstCallsAfterNextCall=not_run navCountAfterCancel=\(navAfterCancel)")
                return XCTFail("cancelled swipe was not proven (via=synthesis_failed)")
            }

            // The next coordinator call: it must not bring a stale onDismiss up either.
            _ = push(kind, sell, second: true, name: "other", trace: trace, navigation: navigation, count: navAfterCancel + 1)
            let afterNext = trace.firedCount("first")
            trace.log("afterNextCall", "firstCalls=\(afterNext) otherCalls=\(trace.firedCount("other")) navCount=\(navCount(navigation)) fired=\(trace.fired.map { "\($0.name)@\($0.at)" })")
            print("S4D_SUMMARY col=\(column) variant=\(kind.rawValue) path=swipeBackCancelled via=\(via) firstCallsBeforeNextCall=\(verdictCalls) firstCallsAfterNextCall=\(afterNext) navCountAfterCancel=\(navAfterCancel)")

            XCTAssertEqual(verdictCalls, 0, "onDismiss must not fire for a cancelled swipe (\(column) \(kind.rawValue))")
            XCTAssertEqual(navAfterCancel, 2, "the pushed screen must stay on the stack after a cancelled swipe (\(column) \(kind.rawValue))")
            XCTAssertEqual(afterNext, 0, "onDismiss must still be 0 after the next coordinator call (\(column) \(kind.rawValue))")
        }
    }
}
