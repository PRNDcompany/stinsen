//
//  Q16TransitionQueueHoleTests.swift
//  StinsenHostedTests
//
//  Q1.6a-g1. Hole candidates for the transition queue that `TransitionQueueContractTests` does
//  not cover. Each test states what an app would expect once the candidate is fixed, and is
//  written before the verdict: whether it is red or green on the code as it stands is decided
//  by running it, not by shaping the assertion to match.
//
//    H2-a  Parent and child coordinator share one UINavigationController, and one of them routes
//          while the other's route is still animating (both directions): the two pushes do not
//          overlap and both arrive, once each.
//    H2-b  Same shared container, a child closes (`popLast` of its own screen, or
//          `dismissCoordinator`) while its parent's `popToRoot` arrives: each completion runs
//          once and nothing is left on the stack.
//    L10   A tab is selected while the push inside the selected tab is still animating: the
//          push completes once, the tab bar and the model agree afterwards, and the tab that
//          was left still takes routes.
//    D     `dismissCoordinator` that closes nothing must not make the next one a silent no-op.
//          Three ways to fail the first close: no parent at all (the coordinator was never shown
//          by anyone), a SwiftUI entry whose proxy parent has no screen to close yet, and a
//          forwarding wrapper that has no parent yet.
//
//  Same conventions as `TransitionQueueContractTests`: waits end on their event (`awaitCallback`, `awaitArrival`, `awaitHostIdle`, `awaitObserved`) with a
//  ceiling that is not lengthened, and "does not run again" is read after a route sent afterwards has arrived
//  (`awaitSentinel`) or, where no route can be sent, over a window (`awaitNothingMoreObserved`); `[setup]` means the scenario could not be put in place,
//  `[contract]` is the behaviour under test; the order of events is printed as
//  `Q1_EVENT|<test>|<index>|<event>` and once more as `Q1_SEQUENCE|<test>|...`.
//
//  Nothing here crashes the process: the one misuse report DEBUG would assert on goes through
//  `PresentationMisuse.assertHandler`, which the test replaces with a recorder.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

// MARK: - Waits

/// A route that has not been presented yet (`.pending`, waiting behind a transition) has no `viewController` on its
/// record; the screen it will present is the one it was given.
private extension RouteRecord {
    func carries(_ screen: UIViewController) -> Bool {
        if viewController === screen { return true }
        if case .viewController(let given) = content { return given === screen }
        return false
    }
}

@MainActor
private extension XCTestCase {
    /// The arrival of the route that put `screen` on the host's books; the wait is the host's own.
    @discardableResult
    func awaitScreenArrival(_ screen: UIViewController, on host: NavigationHost, _ what: String,
                            timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard let id = host.records.first(where: { $0.carries(screen) })?.id else {
            XCTFail("the screen is not on the host's books: \(what)", file: file, line: line)
            return false
        }
        return awaitArrival(of: id, on: host, what, timeout: timeout, file: file, line: line)
    }

    /// A push sent to the host after everything under test, and awaited. Whatever was still going to
    /// happen before it has happened by the time it has arrived, so a count read after it is final.
    func awaitSentinel<Root: NavigationCoordinatable>(_ coordinator: Root, _ what: String,
                                                      file: StaticString = #filePath, line: UInt = #line) {
        let sentinel = UIViewController()
        coordinator.route(.push, to: sentinel)
        awaitScreenArrival(sentinel, on: coordinator.host, what, file: file, line: line)
    }
}

// MARK: - Event log

@MainActor
private final class EventLog {
    let label: String
    private(set) var lines: [String] = []

    init(_ label: String) { self.label = label }

    func add(_ line: String) {
        print("Q1_EVENT|\(label)|\(lines.count)|\(line)")
        lines.append(line)
    }

    func count(_ line: String) -> Int { lines.filter { $0 == line }.count }
    func first(_ line: String) -> Int? { lines.firstIndex(of: line) }

    /// Whether `line` first happened after `start` and before `end`.
    func happened(_ line: String, between start: String, and end: String) -> Bool {
        guard let from = first(start), let to = first(end), let at = first(line) else { return false }
        return from < at && at < to
    }

    /// Whether both happened and `earlier` first happened before `later` first did.
    func happened(_ earlier: String, before later: String) -> Bool {
        guard let from = first(earlier), let to = first(later) else { return false }
        return from < to
    }

    func dump() {
        print("Q1_SEQUENCE|\(label)|" + lines.joined(separator: " > "))
    }
}

// MARK: - Fixtures

/// A plain view controller the coordinator presents as it is, which reports what UIKit says.
@MainActor
private final class RecordingScreen: UIViewController {
    let name: String
    private let log: EventLog

    init(_ name: String, log: EventLog) {
        self.name = name
        self.log = log
        super.init(nibName: nil, bundle: nil)
        title = name
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        log.add("\(name).viewWillAppear")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        log.add("\(name).viewDidAppear")
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        log.add("\(name).viewDidDisappear")
    }
}

/// A coordinator with one view as its root. Used as the shell, the child and the tab flow.
@MainActor
private final class FlowCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<FlowCoordinator>(initial: \.main)

    @Root var main = makeMain

    let name: String

    init(_ name: String) {
        self.name = name
    }

    func makeMain() -> some View { Text(name) }
}

/// A coordinator whose root is a coordinator. Its own root is rendered by UIKit, so it builds no
/// SwiftUI root of its own and SwiftUI never installs a proxy as its parent.
@MainActor
private final class HostShell: NavigationCoordinatable {
    let stack = CoordinatorStack<HostShell>(initial: \.main)

    @Root var main = makeMain

    func makeMain() -> FlowCoordinator { FlowCoordinator("inner") }
}

/// A window on the app's scene with the coordinator inside a navigation controller.
@MainActor
private final class Rig<Root: NavigationCoordinatable> {
    let coordinator: Root
    let window: UIWindow
    let navigation: UINavigationController

    init(_ coordinator: Root) {
        self.coordinator = coordinator
        navigation = coordinator.navigationController()
        window = AppHostWindow.make()
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

/// A tab whose content is a navigation coordinator inside its own navigation controller, which
/// is what a push needs and what a bare tab bar controller does not give a coordinator tab.
@MainActor
private final class NavigationTab<Inner: NavigationCoordinatable>: Coordinatable, ChildCoordinatorExposing {
    weak var parent: ChildDismissable?
    let inner: Inner

    init(_ inner: Inner) {
        self.inner = inner
        inner.parent = self
    }

    var childCoordinators: [AnyObject] { [inner] }

    func view() -> AnyView { inner.view() }

    func viewController() -> UIViewController { inner.navigationController() }

    func dismissChild<T: Coordinatable>(coordinator: T, action: (() -> Void)?) {
        parent?.dismissChild(coordinator: self, action: action)
    }
}

@MainActor
private final class TwoTabs: TabCoordinatable {
    let child = TabChild(activeTab: 0)
}

/// Two tabs, each a flow in a navigation controller of its own, as a real tab bar controller.
@MainActor
private final class TabRig {
    let tabs: TwoTabs
    let flowA: FlowCoordinator
    let flowB: FlowCoordinator
    let bar: UITabBarController
    let navA: UINavigationController
    let navB: UINavigationController
    let window: UIWindow

    init?() {
        // Built in locals first: nothing of `self` is read before every property has a value.
        let tabs = TwoTabs()
        let flowA = FlowCoordinator("flowA")
        let flowB = FlowCoordinator("flowB")
        tabs.addTab(
            NavigationTab(flowA),
            tabItem: { _ in Text("A") },
            tabBarItem: { UITabBarItem(title: "A", image: nil, tag: 0) }
        )
        tabs.addTab(
            NavigationTab(flowB),
            tabItem: { _ in Text("B") },
            tabBarItem: { UITabBarItem(title: "B", image: nil, tag: 1) }
        )
        guard let bar = tabs.viewController() as? UITabBarController,
              let controllers = bar.viewControllers as? [UINavigationController],
              controllers.count == 2 else { return nil }
        let window = AppHostWindow.make()
        window.rootViewController = bar
        window.makeKeyAndVisible()
        bar.loadViewIfNeeded()
        window.layoutIfNeeded()

        self.tabs = tabs
        self.flowA = flowA
        self.flowB = flowB
        self.bar = bar
        self.navA = controllers[0]
        self.navB = controllers[1]
        self.window = window
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

// MARK: - Tests

@MainActor
final class Q16TransitionQueueHoleTests: XCTestCase {

    private var misuse: [String] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?
    private var closers: [() -> Void] = []

    override func setUp() {
        super.setUp()
        misuse = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        // `assertionFailure` ends the process, so DEBUG's half of a report goes to a recorder.
        PresentationMisuse.assertHandler = { [unowned self] message in self.misuse.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.misuse.append(message) }
    }

    override func tearDown() {
        closers.forEach { $0() }
        closers = []
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeRig<Root: NavigationCoordinatable>(_ coordinator: Root) -> Rig<Root> {
        let rig = Rig(coordinator)
        closers.append { rig.close() }
        awaitHostIdle(of: [coordinator.host], "the root screen is in the window",
                      until: { rig.navigation.viewControllers.first?.viewIfLoaded?.window != nil }, timeout: 3)
        return rig
    }

    private func makeTabRig() -> TabRig? {
        guard let rig = TabRig() else { return nil }
        closers.append { rig.close() }
        // A tab coordinator has no host to ask; the view reaching the window is only seen by UIKit.
        awaitObserved("tab A's root screen is in the window", timeout: 3) { rig.navA.viewControllers.first?.viewIfLoaded?.window != nil }
        return rig
    }

    /// The scenario could not be put in place. Not a verdict about the code under test.
    @discardableResult
    private func setup(_ condition: @autoclosure () -> Bool, _ message: String,
                       file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let holds = condition()
        if !holds { XCTFail("[setup] \(message)", file: file, line: line) }
        return holds
    }

    /// The behaviour under test.
    private func contract(_ condition: @autoclosure () -> Bool, _ message: String,
                          file: StaticString = #filePath, line: UInt = #line) {
        if !condition() { XCTFail("[contract] \(message)", file: file, line: line) }
    }

    private func titles(_ navigation: UINavigationController) -> String {
        titles(navigation.viewControllers)
    }

    private func titles(_ controllers: [UIViewController]) -> String {
        "[" + controllers.map { $0.title ?? String(describing: type(of: $0)) }.joined(separator: ", ") + "]"
    }

    private func finish(_ log: EventLog) {
        log.dump()
        for report in misuse {
            print("Q1_MISUSE|\(log.label)|\(report.replacingOccurrences(of: "\n", with: " "))")
        }
    }

    /// `count` screens on the stack, nothing animating, and the top one in a window.
    private func isAtRest(_ navigation: UINavigationController, count: Int) -> Bool {
        navigation.viewControllers.count == count
            && navigation.transitionCoordinator == nil
            && navigation.topViewController?.viewIfLoaded?.window != nil
    }

    // MARK: - H2-a. Parent and child share one navigation controller; one routes while the other's route animates

    /// The parent's push is in flight when its child coordinator routes. They are two hosts with a
    /// queue each and one UINavigationController between them.
    func testH2a_parentRouteInFlight_childRouteDoesNotOverlapAndBothArrive() {
        let log = EventLog("H2a.parentRouteThenChildRoute")
        defer { finish(log) }
        let shell = FlowCoordinator("shell")
        let rig = makeRig(shell)
        let navigation = rig.navigation

        let child = FlowCoordinator("child")
        shell.route(.push, to: child, id: "child", onDismiss: { log.add("child.onDismiss") })
        awaitHostIdle(of: [shell.host], "the child coordinator is on the stack and at rest",
                      until: { self.isAtRest(navigation, count: 2) }, timeout: 3)
        guard setup(isAtRest(navigation, count: 2),
                    "the child coordinator is on the stack and at rest: \(titles(navigation))") else { return }
        let shellContainer = navigation.viewControllers[0]
        let childContainer = navigation.viewControllers[1]

        let parentScreen = RecordingScreen("p", log: log)
        shell.route(.push, to: parentScreen, id: "p", onDismiss: { log.add("p.onDismiss") })
        awaitObserved("the transition has begun", timeout: 1) { navigation.transitionCoordinator != nil || log.count("p.viewDidAppear") > 0 }
        guard setup(navigation.transitionCoordinator != nil && log.count("p.viewDidAppear") == 0,
                    "the parent's push is still animating when the child routes") else { return }

        let childScreen = RecordingScreen("c", log: log)
        log.add("childRoute.call")
        child.route(.push, to: childScreen, id: "c", onDismiss: { log.add("c.onDismiss") })
        log.add("childRoute.returned")

        awaitHostIdle(of: [shell.host, child.host], "both pushes have arrived and UIKit is still", until: {
            log.count("p.viewDidAppear") >= 1
                && log.count("c.viewDidAppear") >= 1
                && navigation.transitionCoordinator == nil
        }, timeout: 3)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(navigation.viewControllers.count == 4
                 && navigation.viewControllers[0] === shellContainer
                 && navigation.viewControllers[1] === childContainer
                 && navigation.viewControllers[2] === parentScreen
                 && navigation.viewControllers[3] === childScreen,
                 "the stack is shell, child, p, c, found \(titles(navigation))")
        awaitSentinel(shell, "a push sent after the last close or route")

        contract(log.count("p.viewDidAppear") == 1,
                 "the parent's push reports its completion exactly once (saw \(log.count("p.viewDidAppear")))")
        contract(log.count("c.viewDidAppear") == 1,
                 "the child's push reports its completion exactly once (saw \(log.count("c.viewDidAppear")))")
        contract(log.happened("p.viewDidAppear", before: "c.viewWillAppear"),
                 "the two pushes do not overlap: the child's screen starts appearing only after the parent's has arrived")
        contract(log.count("p.onDismiss") == 0 && log.count("c.onDismiss") == 0 && log.count("child.onDismiss") == 0,
                 "nothing was reported closed (p: \(log.count("p.onDismiss")), c: \(log.count("c.onDismiss")), child: \(log.count("child.onDismiss")))")
        contract(misuse.isEmpty, "no presentation failure was reported (saw \(misuse))")
    }

    /// The other direction: the child's push is in flight when its parent routes.
    func testH2a_childRouteInFlight_parentRouteDoesNotOverlapAndBothArrive() {
        let log = EventLog("H2a.childRouteThenParentRoute")
        defer { finish(log) }
        let shell = FlowCoordinator("shell")
        let rig = makeRig(shell)
        let navigation = rig.navigation

        let child = FlowCoordinator("child")
        shell.route(.push, to: child, id: "child", onDismiss: { log.add("child.onDismiss") })
        awaitHostIdle(of: [shell.host], "the child coordinator is on the stack and at rest",
                      until: { self.isAtRest(navigation, count: 2) }, timeout: 3)
        guard setup(isAtRest(navigation, count: 2),
                    "the child coordinator is on the stack and at rest: \(titles(navigation))") else { return }
        let shellContainer = navigation.viewControllers[0]
        let childContainer = navigation.viewControllers[1]

        let childScreen = RecordingScreen("c", log: log)
        child.route(.push, to: childScreen, id: "c", onDismiss: { log.add("c.onDismiss") })
        awaitObserved("the transition has begun", timeout: 1) { navigation.transitionCoordinator != nil || log.count("c.viewDidAppear") > 0 }
        guard setup(navigation.transitionCoordinator != nil && log.count("c.viewDidAppear") == 0,
                    "the child's push is still animating when the parent routes") else { return }

        let parentScreen = RecordingScreen("p", log: log)
        log.add("parentRoute.call")
        shell.route(.push, to: parentScreen, id: "p", onDismiss: { log.add("p.onDismiss") })
        log.add("parentRoute.returned")

        awaitHostIdle(of: [shell.host, child.host], "both pushes have arrived and UIKit is still", until: {
            log.count("c.viewDidAppear") >= 1
                && log.count("p.viewDidAppear") >= 1
                && navigation.transitionCoordinator == nil
        }, timeout: 3)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(navigation.viewControllers.count == 4
                 && navigation.viewControllers[0] === shellContainer
                 && navigation.viewControllers[1] === childContainer
                 && navigation.viewControllers[2] === childScreen
                 && navigation.viewControllers[3] === parentScreen,
                 "the stack is shell, child, c, p, found \(titles(navigation))")
        awaitSentinel(shell, "a push sent after the last close or route")

        contract(log.count("c.viewDidAppear") == 1,
                 "the child's push reports its completion exactly once (saw \(log.count("c.viewDidAppear")))")
        contract(log.count("p.viewDidAppear") == 1,
                 "the parent's push reports its completion exactly once (saw \(log.count("p.viewDidAppear")))")
        contract(log.happened("c.viewDidAppear", before: "p.viewWillAppear"),
                 "the two pushes do not overlap: the parent's screen starts appearing only after the child's has arrived")
        contract(log.count("p.onDismiss") == 0 && log.count("c.onDismiss") == 0 && log.count("child.onDismiss") == 0,
                 "nothing was reported closed (p: \(log.count("p.onDismiss")), c: \(log.count("c.onDismiss")), child: \(log.count("child.onDismiss")))")
        contract(misuse.isEmpty, "no presentation failure was reported (saw \(misuse))")
    }

    // MARK: - H2-b. Parent and child share one navigation controller; the child closes while the parent pops to root

    /// The child pops its own screen; while that pop animates the parent pops to root. The parent's
    /// host has no transition of its own in flight, only the child's host does.
    func testH2b_childPopLastInFlight_parentPopToRootCompletesOnceAndLeavesNothing() {
        let log = EventLog("H2b.childPopLastThenParentPopToRoot")
        defer { finish(log) }
        let shell = FlowCoordinator("shell")
        let rig = makeRig(shell)
        let navigation = rig.navigation

        let child = FlowCoordinator("child")
        shell.route(.push, to: child, id: "child", onDismiss: { log.add("child.onDismiss") })
        awaitHostIdle(of: [shell.host], "the child coordinator is on the stack and at rest",
                      until: { self.isAtRest(navigation, count: 2) }, timeout: 3)
        guard setup(isAtRest(navigation, count: 2),
                    "the child coordinator is on the stack and at rest: \(titles(navigation))") else { return }
        let shellContainer = navigation.viewControllers[0]
        let childContainer = navigation.viewControllers[1]

        let screen = RecordingScreen("a", log: log)
        child.route(.push, to: screen, id: "a", onDismiss: { log.add("a.onDismiss") })
        awaitHostIdle(of: [shell.host, child.host], "the child's screen is on the stack and at rest",
                      until: { self.isAtRest(navigation, count: 3) && log.count("a.viewDidAppear") == 1 }, timeout: 3)
        guard setup(isAtRest(navigation, count: 3) && log.count("a.viewDidAppear") == 1,
                    "the child's screen is on the stack and at rest: \(titles(navigation))") else { return }

        var screenOnScreenAtPopLastCompletion = false
        log.add("childPopLast.call")
        child.popLast {
            screenOnScreenAtPopLastCompletion = screen.viewIfLoaded?.window != nil
            log.add("childPopLast.completion")
        }
        log.add("childPopLast.returned")
        awaitObserved("the transition has begun", timeout: 1) { navigation.transitionCoordinator != nil || log.count("a.viewDidDisappear") > 0 }
        guard setup(navigation.transitionCoordinator != nil && log.count("a.viewDidDisappear") == 0,
                    "the child's pop is still animating when the parent pops to root") else { return }

        var stackAtCompletion: [UIViewController] = []
        var childOnScreenAtCompletion = false
        log.add("popToRoot.call")
        shell.popToRoot {
            stackAtCompletion = navigation.viewControllers
            childOnScreenAtCompletion = childContainer.viewIfLoaded?.window != nil || screen.viewIfLoaded?.window != nil
            log.add("popToRoot.completion")
        }
        log.add("popToRoot.returned")

        // Two seconds, less than the 3 s watchdog: a completion only the watchdog could bring is a failure.
        awaitHostIdle(of: [shell.host, child.host], "both closes are over and UIKit is still", until: {
            log.count("childPopLast.completion") >= 1
                && log.count("popToRoot.completion") >= 1
                && navigation.viewControllers.count == 1
                && navigation.transitionCoordinator == nil
        }, timeout: 2)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(navigation.viewControllers.count == 1 && navigation.viewControllers.first === shellContainer,
                 "only the shell is left on the stack, found \(titles(navigation))")
        awaitSentinel(shell, "a push sent after the last close or route")

        contract(log.count("childPopLast.completion") == 1,
                 "the child's popLast completion runs exactly once (saw \(log.count("childPopLast.completion")))")
        contract(log.count("popToRoot.completion") == 1,
                 "the parent's popToRoot completion runs exactly once (saw \(log.count("popToRoot.completion")))")
        contract(!screenOnScreenAtPopLastCompletion,
                 "the child's screen is off screen when its own popLast completion runs")
        contract(log.count("a.onDismiss") == 1 && log.count("child.onDismiss") == 1,
                 "each onDismiss runs exactly once (a: \(log.count("a.onDismiss")), child: \(log.count("child.onDismiss")))")
        contract(log.happened("a.onDismiss", between: "childPopLast.call", and: "childPopLast.returned"),
                 "the child's screen reports onDismiss inside the popLast call, not after the animation")
        contract(log.happened("child.onDismiss", between: "popToRoot.call", and: "popToRoot.returned"),
                 "the child coordinator reports onDismiss inside the popToRoot call, not after the animation")
        if log.count("popToRoot.completion") >= 1 {
            contract(!stackAtCompletion.contains { $0 === childContainer } && !stackAtCompletion.contains { $0 === screen },
                     "UIKit has finished removing the screens when the popToRoot completion runs (stack then: \(titles(stackAtCompletion)))")
            contract(!childOnScreenAtCompletion,
                     "the child's container and screen are off screen, not still animating, when the popToRoot completion runs")
            contract(log.happened("a.viewDidDisappear", before: "popToRoot.completion"),
                     "the popToRoot completion runs after the screen that was being popped has gone")
        }
        contract(misuse.isEmpty, "no presentation failure was reported (saw \(misuse))")
    }

    /// The child closes itself (`dismissCoordinator`), which its parent's host carries out; while
    /// that animates the parent pops to root.
    func testH2b_childDismissCoordinatorInFlight_parentPopToRootCompletesOnceAndLeavesNothing() {
        let log = EventLog("H2b.childDismissThenParentPopToRoot")
        defer { finish(log) }
        let shell = FlowCoordinator("shell")
        let rig = makeRig(shell)
        let navigation = rig.navigation

        let child = FlowCoordinator("child")
        shell.route(.push, to: child, id: "child", onDismiss: { log.add("child.onDismiss") })
        awaitHostIdle(of: [shell.host], "the child coordinator is on the stack and at rest",
                      until: { self.isAtRest(navigation, count: 2) }, timeout: 3)
        guard setup(isAtRest(navigation, count: 2),
                    "the child coordinator is on the stack and at rest: \(titles(navigation))") else { return }
        let shellContainer = navigation.viewControllers[0]
        let childContainer = navigation.viewControllers[1]

        var childOnScreenAtDismissCompletion = false
        log.add("dismiss.call")
        child.dismissCoordinator {
            childOnScreenAtDismissCompletion = childContainer.viewIfLoaded?.window != nil
            log.add("dismiss.completion")
        }
        log.add("dismiss.returned")
        awaitObserved("the transition has begun", timeout: 1) { navigation.transitionCoordinator != nil || log.count("dismiss.completion") > 0 }
        guard setup(navigation.transitionCoordinator != nil && log.count("dismiss.completion") == 0,
                    "the child's close is still animating when the parent pops to root") else { return }

        var stackAtCompletion: [UIViewController] = []
        var childOnScreenAtCompletion = false
        log.add("popToRoot.call")
        shell.popToRoot {
            stackAtCompletion = navigation.viewControllers
            childOnScreenAtCompletion = childContainer.viewIfLoaded?.window != nil
            log.add("popToRoot.completion")
        }
        log.add("popToRoot.returned")

        // Two seconds, less than the 3 s watchdog: a completion only the watchdog could bring is a failure.
        awaitHostIdle(of: [shell.host, child.host], "both closes are over and UIKit is still", until: {
            log.count("dismiss.completion") >= 1
                && log.count("popToRoot.completion") >= 1
                && navigation.viewControllers.count == 1
                && navigation.transitionCoordinator == nil
        }, timeout: 2)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(navigation.viewControllers.count == 1 && navigation.viewControllers.first === shellContainer,
                 "only the shell is left on the stack, found \(titles(navigation))")
        awaitSentinel(shell, "a push sent after the last close or route")

        contract(log.count("dismiss.completion") == 1,
                 "the child's dismissCoordinator completion runs exactly once (saw \(log.count("dismiss.completion")))")
        contract(log.count("popToRoot.completion") == 1,
                 "the parent's popToRoot completion runs exactly once (saw \(log.count("popToRoot.completion")))")
        contract(!childOnScreenAtDismissCompletion,
                 "the child's container is off screen when its own dismissCoordinator completion runs")
        contract(log.count("child.onDismiss") == 1,
                 "the child coordinator reports onDismiss exactly once (saw \(log.count("child.onDismiss")))")
        contract(log.happened("child.onDismiss", between: "dismiss.call", and: "dismiss.returned"),
                 "the child coordinator reports onDismiss inside the closing call, not after the animation")
        if log.count("popToRoot.completion") >= 1 {
            contract(!stackAtCompletion.contains { $0 === childContainer },
                     "UIKit has finished removing the child when the popToRoot completion runs (stack then: \(titles(stackAtCompletion)))")
            contract(!childOnScreenAtCompletion,
                     "the child's container is off screen, not still animating, when the popToRoot completion runs")
        }
        contract(misuse.isEmpty, "no presentation failure was reported (saw \(misuse))")
    }

    // MARK: - L10. A tab is selected while the push inside the selected tab animates

    /// The push is started in tab A, and tab B is selected before it ends. Selecting a tab is not a
    /// transition of any coordinator's host.
    func testL10_tabSelectedDuringPush_pushCompletesOnceAndTheTabsAgree() {
        let log = EventLog("L10.tabSelectedDuringPush")
        defer { finish(log) }
        guard let rig = makeTabRig() else {
            setup(false, "the tab bar controller with two navigation tabs could not be built")
            return
        }
        guard setup(rig.bar.selectedIndex == 0 && rig.navA.viewControllers.count == 1 && rig.navB.viewControllers.count == 1,
                    "tab A is selected and both tabs hold their root only: A \(titles(rig.navA)), B \(titles(rig.navB))") else { return }
        let rootA = rig.navA.viewControllers[0]
        let rootB = rig.navB.viewControllers[0]

        let screen = RecordingScreen("x", log: log)
        rig.flowA.route(.push, to: screen, id: "x", onDismiss: { log.add("x.onDismiss") })
        awaitObserved("the transition has begun", timeout: 1) { rig.navA.transitionCoordinator != nil || log.count("x.viewDidAppear") > 0 }
        guard setup(rig.navA.transitionCoordinator != nil && log.count("x.viewDidAppear") == 0,
                    "tab A's push is still animating when tab B is selected") else { return }

        log.add("selectTab.call")
        rig.tabs.selectTab(1)
        log.add("selectTab.returned")
        log.add("observe.selectedIndexRightAfterCall=\(rig.bar.selectedIndex)")

        awaitHostIdle(of: [rig.flowA.host, rig.flowB.host], "x has appeared, tab B is selected and tab A is still", until: {
            log.count("x.viewDidAppear") >= 1
                && rig.bar.selectedIndex == 1
                && rig.navA.transitionCoordinator == nil
        }, timeout: 2)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(rig.bar.selectedIndex == 1 && rig.tabs.child.activeTab == 1 && rig.bar.selectedViewController === rig.navB,
                 "the tab bar and the model agree on tab B (bar: \(rig.bar.selectedIndex), model: \(rig.tabs.child.activeTab))")
        contract(rig.navA.viewControllers.count == 2
                 && rig.navA.viewControllers[0] === rootA
                 && rig.navA.viewControllers[1] === screen,
                 "tab A holds its root and x, found \(titles(rig.navA))")
        contract(rig.navB.viewControllers.count == 1 && rig.navB.viewControllers[0] === rootB,
                 "tab B holds its root only, found \(titles(rig.navB))")
        awaitSentinel(rig.flowB, "a push sent after the last close or route")
        log.add("observe.xViewDidAppearBeforeTabWasSelected=\(log.happened("x.viewDidAppear", before: "selectTab.returned"))")

        contract(log.count("x.viewDidAppear") == 1,
                 "the push that was in flight reports its completion exactly once (saw \(log.count("x.viewDidAppear")))")
        contract(log.count("x.onDismiss") == 0, "x was not reported closed (saw \(log.count("x.onDismiss")))")
        contract(misuse.isEmpty, "no presentation failure was reported (saw \(misuse))")
    }

    /// After the tab change, neither tab's queue is left behind a transition nobody ends: tab B takes
    /// a route, and tab A takes one once it is selected again.
    func testL10_tabSelectedDuringPush_bothTabsStillTakeRoutesAfterwards() {
        let log = EventLog("L10.routesAfterTabSelectedDuringPush")
        defer { finish(log) }
        guard let rig = makeTabRig() else {
            setup(false, "the tab bar controller with two navigation tabs could not be built")
            return
        }
        guard setup(rig.bar.selectedIndex == 0 && rig.navA.viewControllers.count == 1 && rig.navB.viewControllers.count == 1,
                    "tab A is selected and both tabs hold their root only: A \(titles(rig.navA)), B \(titles(rig.navB))") else { return }

        let first = RecordingScreen("x", log: log)
        // Every wait below is short: z must arrive well before the 3 s watchdog (which would
        // release a queue nobody ended) could have run for x, or the watchdog hides the hole.
        let startedAt = CACurrentMediaTime()
        func elapsed() -> Double { CACurrentMediaTime() - startedAt }
        rig.flowA.route(.push, to: first, id: "x", onDismiss: { log.add("x.onDismiss") })
        awaitObserved("the transition has begun", timeout: 1) { rig.navA.transitionCoordinator != nil || log.count("x.viewDidAppear") > 0 }
        guard setup(rig.navA.transitionCoordinator != nil && log.count("x.viewDidAppear") == 0,
                    "tab A's push is still animating when tab B is selected") else { return }
        rig.tabs.selectTab(1)
        awaitObserved("tab B is selected", timeout: 1) { rig.bar.selectedIndex == 1 }

        // Tab B is the selected tab: its flow routes.
        let inB = RecordingScreen("y", log: log)
        rig.flowB.route(.push, to: inB, id: "y", onDismiss: { log.add("y.onDismiss") })
        awaitHostIdle(of: [rig.flowB.host], "y is on tab B and at rest",
                      until: { self.isAtRest(rig.navB, count: 2) && log.count("y.viewDidAppear") == 1 }, timeout: 1.5)
        contract(log.count("y.viewDidAppear") == 1 && rig.navB.viewControllers.contains { $0 === inB },
                 "tab B, the selected tab, takes a route after the change (y appeared \(log.count("y.viewDidAppear")) times, B: \(titles(rig.navB)))")

        // Back to tab A, whose earlier push was cut across by the tab change.
        rig.tabs.selectTab(0)
        let second = RecordingScreen("z", log: log)
        let routedAt = elapsed()
        rig.flowA.route(.push, to: second, id: "z", onDismiss: { log.add("z.onDismiss") })
        awaitHostIdle(of: [rig.flowA.host], "z has appeared", until: { log.count("z.viewDidAppear") >= 1 }, timeout: 2)
        let arrivedAt = elapsed()
        log.add(String(format: "observe.zRoutedAfter=%.2fs zArrivedAfter=%.2fs (since x was routed)", routedAt, arrivedAt))
        guard setup(routedAt < 2, "z was routed before the 3 s watchdog could have run for x (routed after \(routedAt)s)") else { return }
        awaitHostIdle(of: [rig.flowA.host], "tab A holds three screens and is at rest",
                      until: { self.isAtRest(rig.navA, count: 3) }, timeout: 3)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(rig.navA.viewControllers.count == 3
                 && rig.navA.viewControllers[1] === first
                 && rig.navA.viewControllers[2] === second,
                 "tab A holds its root, x and z, found \(titles(rig.navA))")
        awaitSentinel(rig.flowA, "a push sent after the last close or route")

        contract(log.count("z.viewDidAppear") == 1 && arrivedAt < 2.5,
                 "tab A takes a route once it is selected again, without waiting for the watchdog "
                 + "(z appeared \(log.count("z.viewDidAppear")) times, \(String(format: "%.2f", arrivedAt))s after x was routed)")
        // An arrival is an appearance with no disappearance before it: coming back to tab A shows x
        // again, which UIKit reports as one more viewDidAppear, not as a second arrival of the push.
        var hasDisappeared = false
        var arrivals = 0
        for line in log.lines {
            if line == "x.viewDidDisappear" { hasDisappeared = true }
            if line == "x.viewDidAppear" && !hasDisappeared { arrivals += 1 }
        }
        contract(arrivals == 1,
                 "x's push arrival is reported exactly once (arrivals \(arrivals), appearances \(log.count("x.viewDidAppear")) "
                 + "— a reappearance after returning to tab A is UIKit visibility, not a second arrival)")
        contract(misuse.isEmpty, "no presentation failure was reported (saw \(misuse))")
    }

    // MARK: - D. A close that closed nothing must not block the next one

    /// The coordinator was never shown by anyone: there is nothing to close, and it says so. Shown
    /// afterwards, closing it must work. (`dismissalRequested` is put back on this path.)
    ///
    /// The coordinator's own root is a coordinator, so it renders no SwiftUI root of its own and
    /// SwiftUI does not install a proxy as its parent when it is shown: the second close really
    /// takes the no-parent path, which the `[setup]` lines check.
    func testD_closeWithNoParentThatClosesNothing_nextCloseStillWorks() {
        let log = EventLog("D.failedCloseWithoutParent")
        defer { finish(log) }
        let shell = HostShell()
        let navigation = shell.navigationController()

        var first = 0
        shell.dismissCoordinator { first += 1 }
        guard setup(!misuse.isEmpty && navigation.presentingViewController == nil && shell.stack.parent == nil,
                    "the first close found nothing to close and said so (reports: \(misuse.count), parent: \(String(describing: shell.stack.parent)))") else { return }
        misuse = []

        // Now it is shown the way an app shows a flow: presented from another screen.
        let window = AppHostWindow.make()
        let outer = UIViewController()
        window.rootViewController = outer
        window.makeKeyAndVisible()
        closers.append {
            window.isHidden = true
            window.rootViewController = nil
        }
        outer.present(navigation, animated: false)
        // UIKit's own presentation, made by the test; the flow has no parent, so no host reports it.
        awaitObserved("the flow is presented from another screen", timeout: 3) { navigation.presentingViewController === outer && navigation.viewIfLoaded?.window != nil }
        guard setup(navigation.presentingViewController === outer && shell.stack.parent == nil,
                    "the flow is presented from another screen and still has no parent (parent: \(String(describing: shell.stack.parent)))") else { return }

        var second = 0
        log.add("close.call")
        shell.dismissCoordinator {
            second += 1
            log.add("close.completion")
        }
        log.add("close.returned")
        awaitObserved("the second close ran its completion and the flow is gone", timeout: 3) { second >= 1 && navigation.presentingViewController == nil }
        // The flow is gone and its coordinator has no screen left to route a sentinel through, so a second run of
        // the completion is watched for over a window.
        awaitNothingMoreObserved("the second close's completion ran again", happened: { second > 1 })

        contract(second == 1,
                 "the second close runs its completion exactly once (saw \(second); the first ran \(first))")
        contract(navigation.presentingViewController == nil,
                 "the presented flow was closed by the second close")
        contract(misuse.isEmpty,
                 "the second close was not refused as 'already closed' (reports: \(misuse))")
    }

    /// The SwiftUI entry: the coordinator's parent is the proxy SwiftUI installs, and at first its
    /// navigation controller is the window root, so there is nothing to close. Presented afterwards,
    /// closing it must work.
    func testD_closeThroughSwiftUIProxyThatClosesNothing_nextCloseStillWorks() {
        let log = EventLog("D.failedCloseThroughProxy")
        defer { finish(log) }
        let flow = FlowCoordinator("flow")
        let navigation = UINavigationController(rootViewController: UIHostingController(rootView: flow.view()))
        let window = AppHostWindow.make()
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        closers.append {
            window.isHidden = true
            window.rootViewController = nil
        }
        // SwiftUI installs the proxy when the hosting controller loads its view; nothing reports it.
        awaitObserved("SwiftUI has installed its dismiss proxy as the coordinator's parent", timeout: 3) { flow.stack.parent != nil }
        guard setup(flow.stack.parent != nil && navigation.presentingViewController == nil,
                    "SwiftUI has installed its dismiss proxy as the coordinator's parent, and the flow is the window root") else { return }

        var first = 0
        flow.dismissCoordinator { first += 1 }
        misuse = []

        // Now it is shown the way an app shows a flow: presented from another screen.
        window.rootViewController = nil
        let outer = UIViewController()
        window.rootViewController = outer
        outer.present(navigation, animated: false)
        // UIKit's own presentation, made by the test; the flow's parent is SwiftUI's proxy, no host reports it.
        awaitObserved("the flow is presented from another screen", timeout: 3) { navigation.presentingViewController === outer && navigation.viewIfLoaded?.window != nil }
        guard setup(navigation.presentingViewController === outer,
                    "the flow is presented from another screen") else { return }

        var second = 0
        log.add("close.call")
        flow.dismissCoordinator {
            second += 1
            log.add("close.completion")
        }
        log.add("close.returned")
        awaitObserved("the second close ran its completion and the flow is gone", timeout: 3) { second >= 1 && navigation.presentingViewController == nil }
        // The flow is gone and its coordinator has no screen left to route a sentinel through, so a second run of
        // the completion is watched for over a window.
        awaitNothingMoreObserved("the second close's completion ran again", happened: { second > 1 })

        contract(navigation.presentingViewController == nil,
                 "the presented flow was closed by the second close (the first, which had nothing to close, ran its completion \(first) times)")
        contract(second == 1,
                 "the second close runs its completion exactly once (saw \(second))")
        contract(misuse.isEmpty,
                 "the second close was not refused as 'already closed' (reports: \(misuse))")
    }

    /// A forwarding wrapper (the shape of an app's replace-coordinator): the flow's parent is the
    /// wrapper, and the wrapper has no parent of its own yet, so the first close goes nowhere. The
    /// wrapper is then presented by a coordinator, which sets the wrapper's parent and not the
    /// flow's. Closing the flow must work then.
    func testD_closeThroughForwardingWrapperWithNoParentYet_nextCloseStillWorks() {
        let log = EventLog("D.failedCloseThroughWrapper")
        defer { finish(log) }
        let shell = FlowCoordinator("shell")
        let rig = makeRig(shell)
        let navigation = rig.navigation

        let flow = FlowCoordinator("flow")
        let wrapper = NavigationTab(flow)
        guard setup(flow.stack.parent === wrapper && wrapper.parent == nil,
                    "the flow's parent is the wrapper, which has no parent yet") else { return }

        var first = 0
        flow.dismissCoordinator { first += 1 }
        misuse = []

        shell.route(.modal, to: wrapper, id: "wrapper", onDismiss: { log.add("wrapper.onDismiss") })
        awaitHostIdle(of: [shell.host], "the wrapper is presented over the shell and UIKit is still", until: {
            navigation.presentedViewController != nil
                && navigation.presentedViewController?.viewIfLoaded?.window != nil
                && navigation.presentedViewController?.isBeingPresented == false
                && navigation.transitionCoordinator == nil
        }, timeout: 3)
        guard setup(navigation.presentedViewController != nil && wrapper.parent === shell,
                    "the wrapper is presented over the shell and its parent is the shell") else { return }

        var second = 0
        log.add("close.call")
        flow.dismissCoordinator {
            second += 1
            log.add("close.completion")
        }
        log.add("close.returned")
        awaitHostIdle(of: [shell.host], "the second close ran its completion and the flow is gone",
                      until: { second >= 1 && navigation.presentedViewController == nil }, timeout: 2)
        // The flow is gone and its coordinator has no screen left to route a sentinel through, so a second run of
        // the completion is watched for over a window.
        awaitNothingMoreObserved("the second close's completion ran again", happened: { second > 1 })

        contract(navigation.presentedViewController == nil,
                 "the presented flow was closed by the second close (the first, which had nowhere to go, ran its completion \(first) times)")
        contract(second == 1,
                 "the second close runs its completion exactly once (saw \(second))")
        contract(log.count("wrapper.onDismiss") == 1,
                 "the wrapper's route reports onDismiss exactly once (saw \(log.count("wrapper.onDismiss")))")
        contract(misuse.isEmpty,
                 "the second close was not refused as 'already closed' (reports: \(misuse))")
    }
}
