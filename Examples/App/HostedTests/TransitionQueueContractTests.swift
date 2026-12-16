//
//  TransitionQueueContractTests.swift
//  StinsenHostedTests
//
//  Q1.1. Six regression tests for the two promises 3.0.0 makes about closing, written before
//  the fix so they are red on the code they describe.
//
//  Overlapping closes (a transition is in flight when something closes):
//    1. a child coordinator dismisses itself while its own push is still animating;
//    2. `popLast` is called on the same coordinator while its `route` is still animating;
//    6. a parent closes (`popLast`) the child it pushed while that child's host is pushing a screen.
//  Root switches (the screens the outgoing root opened go with it):
//    3. a screen pushed by the root's child coordinator is gone after `root(_:)`;
//    4. so is the screen of a coordinator that child pushed (a grandchild);
//    5. an animated `root(_:, animation:)` started over a push in flight waits for that push,
//       and once it is over the outgoing root coordinator is released.
//
//  They live here, not in `Tests/StinsenTests`, because a bare XCTest host never finishes a
//  navigation transition (`Tests/StinsenTests/TransitionArrivalTests.swift`, header); the example
//  app (TEST_HOST) does.
//
//  What is observed, and what each word means
//  - "push completed" is UIKit's `viewDidAppear` of the pushed screen. `route(...)` has no
//    completion argument; this is the one signal an app sees for it. It must come exactly once.
//  - "close completion" is the closure given to `popLast(_:)` / `dismissCoordinator(_:)`. It must
//    run exactly once, after UIKit has finished removing the screens.
//  - `onDismiss` and the books are the call's own business: they are reported inside the closing
//    call, not after the animation.
//  - Every assertion message starts with `[setup]` (the scenario could not be put in place; not
//    a verdict about the code) or `[contract]` (the behaviour under test).
//  - The order in which things happened is printed as `Q1_EVENT|<test>|<index>|<event>` and once
//    more as `Q1_SEQUENCE|<test>|...`. Test 1 also prints `Q1_TC_OBSERVATION|...`: whether
//    `navigationController.transitionCoordinator` is nil right after `pushViewController(_:animated:)`
//    returns, in the same run loop turn.
//  - Waits end on their event (`awaitCallback`, `awaitArrival`, `awaitHostIdle`, `awaitObserved`) with a
//    ceiling. A completion that never comes shows up as a failed assertion at the ceiling; the ceiling is not
//    lengthened. "Does not run again" is read after a route sent to the host afterwards has arrived
//    (`awaitSentinel`), with the stack asserted before it.
//
//  Internals are not asserted (no tokens, no slot indexes): only what an app can see.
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
    var onDidAppear: (() -> Void)?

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

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        log.add("\(name).viewDidAppear")
        onDidAppear?()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        log.add("\(name).viewDidDisappear")
    }
}

/// A coordinator with one view as its root. Used as the screen-owning coordinator in every test.
@MainActor
private final class FlowCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<FlowCoordinator>(initial: \.main)

    @Root var main = makeMain

    let name: String
    private let log: EventLog

    init(_ name: String, log: EventLog) {
        self.name = name
        self.log = log
    }

    func makeMain() -> some View { Text(name) }

    func screenDidAppear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        log.add("\(name).lifecycle.screenDidAppear(\(route.name ?? "?"))")
    }
}

/// The coordinator whose root is switched: `outgoing` is a coordinator, `incoming` a view.
/// It keeps the outgoing child weakly, so holding it does not keep the child alive.
@MainActor
private final class RootSwitchShell: NavigationCoordinatable {
    let stack = CoordinatorStack<RootSwitchShell>(initial: \.outgoing)

    @Root var outgoing = makeOutgoing
    @Root var incoming = makeIncoming

    private let log: EventLog
    private(set) weak var outgoingChild: FlowCoordinator?

    init(log: EventLog) {
        self.log = log
    }

    func makeOutgoing() -> FlowCoordinator {
        let child = FlowCoordinator("outgoing", log: log)
        outgoingChild = child
        return child
    }

    func makeIncoming() -> some View { Text("incoming") }
}

/// What a SwiftUI root keeps alive: an object its view holds, as an app's view model or store would be.
/// A coordinator cannot stand in for it, because a root that is a coordinator is rendered by UIKit.
@MainActor
private final class SwiftUIRootProbe {}

private struct SwiftUIRootView: View {
    let probe: SwiftUIRootProbe
    var body: some View { Text("outgoing") }
}

/// A coordinator whose two roots are both views, so a switch between them stays inside one
/// SwiftUI renderer. It keeps the outgoing view's probe weakly, so holding the shell does not
/// keep the probe alive.
@MainActor
private final class SwiftUIRootShell: NavigationCoordinatable {
    let stack = CoordinatorStack<SwiftUIRootShell>(initial: \.outgoing)

    @Root var outgoing = makeOutgoing
    @Root var incoming = makeIncoming

    private(set) weak var outgoingProbe: SwiftUIRootProbe?

    func makeOutgoing() -> some View {
        let probe = SwiftUIRootProbe()
        outgoingProbe = probe
        return SwiftUIRootView(probe: probe)
    }

    func makeIncoming() -> some View { Text("incoming") }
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

// MARK: - Tests

@MainActor
final class TransitionQueueContractTests: XCTestCase {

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

    // MARK: - 1. A child dismisses itself while its own push is animating

    func testChildDismissDuringChildPush_pushAndCloseCompleteExactlyOnceEach() {
        let log = EventLog("1.childDismissDuringChildPush")
        defer { finish(log) }
        let shell = FlowCoordinator("shell", log: log)
        let rig = makeRig(shell)
        let navigation = rig.navigation

        let child = FlowCoordinator("child", log: log)
        shell.route(.push, to: child, id: "child", onDismiss: { log.add("child.onDismiss") })
        awaitHostIdle(of: [shell.host], "the child coordinator is on the stack and at rest", until: {
            navigation.viewControllers.count == 2
                && navigation.transitionCoordinator == nil
                && navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 3)
        guard setup(navigation.viewControllers.count == 2 && navigation.transitionCoordinator == nil,
                    "the child coordinator is on the stack and at rest: \(titles(navigation))") else { return }
        let shellContainer = navigation.viewControllers[0]
        let childContainer = navigation.viewControllers[1]

        // The child opens a screen of its own. This is the push that is in flight when it closes.
        let screen = RecordingScreen("a", log: log)
        child.route(.push, to: screen, id: "a", onDismiss: { log.add("a.onDismiss") })

        // The open question of Q1: is there a transition coordinator in the same run loop turn?
        let pushRecorded = navigation.viewControllers.contains { $0 === screen }
        let nilRightAfterPush = navigation.transitionCoordinator == nil
        let startedAt = CACurrentMediaTime()
        awaitObserved("the transition has begun", timeout: 1) { navigation.transitionCoordinator != nil || log.count("a.viewDidAppear") > 0 }
        let milliseconds = Int((CACurrentMediaTime() - startedAt) * 1000)
        let inFlight = navigation.transitionCoordinator != nil
        let observation = "pushRecordedRightAfterCall=\(pushRecorded) "
            + "transitionCoordinatorNilRightAfterPush=\(nilRightAfterPush) "
            + "transitionCoordinatorNonNilAfterPump=\(inFlight) afterMs=\(milliseconds)"
        print("Q1_TC_OBSERVATION|\(log.label)|\(observation)")
        log.add("observe.\(observation)")
        guard setup(inFlight && log.count("a.viewDidAppear") == 0,
                    "the child's push is still animating when it closes (\(observation))") else { return }

        var stackAtCompletion: [UIViewController] = []
        #if DEBUG
        let watchdogBefore = NavigationHost.watchdogStats.values.reduce(0, +)
        #endif
        log.add("close.call")
        child.dismissCoordinator {
            stackAtCompletion = navigation.viewControllers
            log.add("close.completion")
        }
        log.add("close.returned")

        awaitHostIdle(of: [shell.host, child.host], "the push and the close are over and UIKit is still", until: {
            log.count("close.completion") >= 1
                && log.count("a.viewDidAppear") >= 1
                && navigation.transitionCoordinator == nil
        }, timeout: 3)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(navigation.viewControllers.count == 1 && navigation.viewControllers.first === shellContainer,
                 "only the shell is left on the stack, found \(titles(navigation))")
        awaitSentinel(shell, "a push sent after the last close or route")

        let pushCompleted = log.count("a.viewDidAppear")
        let closeCompleted = log.count("close.completion")
        contract(pushCompleted == 1,
                 "the push that was in flight reports its completion exactly once (saw \(pushCompleted))")
        contract(closeCompleted == 1,
                 "the close completion runs exactly once (saw \(closeCompleted))")
        contract(log.count("a.onDismiss") == 1 && log.count("child.onDismiss") == 1,
                 "each onDismiss runs exactly once (a: \(log.count("a.onDismiss")), child: \(log.count("child.onDismiss")))")
        contract(log.happened("a.onDismiss", between: "close.call", and: "close.returned"),
                 "the child's screen reports onDismiss inside the closing call, not after the animation")
        contract(log.happened("child.onDismiss", between: "close.call", and: "close.returned"),
                 "the child coordinator reports onDismiss inside the closing call, not after the animation")
        if let completion = log.first("close.completion"), let pushed = log.first("a.viewDidAppear") {
            contract(pushed < completion, "the earlier push completes before the close completion")
        }
        if closeCompleted >= 1 {
            contract(!stackAtCompletion.contains { $0 === childContainer } && !stackAtCompletion.contains { $0 === screen },
                     "UIKit has finished removing the screens when the completion runs (stack then: \(titles(stackAtCompletion)))")
        }
        // In this scenario the close completion has only ever come from the host's watchdog (since Q1): time
        // standing in for UIKit's signal, a hole in R1. Red until that is fixed (DRI 2026-12-17).
        #if DEBUG
        contract(NavigationHost.watchdogStats.values.reduce(0, +) == watchdogBefore,
                 "the close completes on UIKit's signal, not on the host's 3 s watchdog")
        #endif
    }

    // MARK: - 2. popLast while the same coordinator's route is animating

    func testPopLastDuringRoute_bothCompleteAndTheQueueIsNotLost() {
        let log = EventLog("2.popLastDuringRoute")
        defer { finish(log) }
        let shell = FlowCoordinator("shell", log: log)
        let rig = makeRig(shell)
        let navigation = rig.navigation

        let first = RecordingScreen("a", log: log)
        shell.route(.push, to: first, id: "a", onDismiss: { log.add("a.onDismiss") })
        awaitHostIdle(of: [shell.host], "a is on the stack and at rest",
                      until: { log.count("a.viewDidAppear") == 1 && navigation.transitionCoordinator == nil }, timeout: 3)
        guard setup(navigation.viewControllers.count == 2 && log.count("a.viewDidAppear") == 1,
                    "screen a is on the stack and at rest: \(titles(navigation))") else { return }
        let shellContainer = navigation.viewControllers[0]

        let second = RecordingScreen("b", log: log)
        shell.route(.push, to: second, id: "b", onDismiss: { log.add("b.onDismiss") })
        awaitObserved("the transition has begun", timeout: 1) { navigation.transitionCoordinator != nil || log.count("b.viewDidAppear") > 0 }
        guard setup(navigation.transitionCoordinator != nil && log.count("b.viewDidAppear") == 0,
                    "b's push is still animating when popLast is called") else { return }

        var stackAtCompletion: [UIViewController] = []
        log.add("popLast.call")
        shell.popLast {
            stackAtCompletion = navigation.viewControllers
            log.add("popLast.completion")
        }
        log.add("popLast.returned")

        awaitHostIdle(of: [shell.host], "b has arrived, popLast is over and UIKit is still", until: {
            log.count("popLast.completion") >= 1
                && log.count("b.viewDidAppear") >= 1
                && navigation.transitionCoordinator == nil
        }, timeout: 3)
        // The stack is asserted first. Route `c`, made afterwards and awaited, is the sentinel: the counts are read after it.
        contract(navigation.viewControllers.count == 2
                 && navigation.viewControllers[0] === shellContainer
                 && navigation.viewControllers[1] === first,
                 "the stack is the shell and a, found \(titles(navigation))")

        // The queue is still usable: a later route is not left behind a transition nobody ends.
        let third = RecordingScreen("c", log: log)
        shell.route(.push, to: third, id: "c", onDismiss: { log.add("c.onDismiss") })
        awaitHostIdle(of: [shell.host], "c is on the stack and at rest",
                      until: { log.count("c.viewDidAppear") == 1 && navigation.transitionCoordinator == nil }, timeout: 3)

        let routeCompleted = log.count("b.viewDidAppear")
        let closeCompleted = log.count("popLast.completion")
        contract(routeCompleted == 1,
                 "the route that was in flight reports its completion exactly once (saw \(routeCompleted))")
        contract(closeCompleted == 1,
                 "the popLast completion runs exactly once (saw \(closeCompleted))")
        contract(log.count("b.onDismiss") == 1,
                 "b reports onDismiss exactly once (saw \(log.count("b.onDismiss")))")
        contract(log.happened("b.onDismiss", between: "popLast.call", and: "popLast.returned"),
                 "b reports onDismiss inside the popLast call, not after the animation")
        if let completion = log.first("popLast.completion"), let arrived = log.first("b.viewDidAppear") {
            contract(arrived < completion, "the earlier route completes before the popLast completion")
        }
        if closeCompleted >= 1 {
            contract(!stackAtCompletion.contains { $0 === second },
                     "UIKit has finished removing b when the completion runs (stack then: \(titles(stackAtCompletion)))")
        }
        contract(log.count("c.viewDidAppear") == 1,
                 "a route made afterwards still arrives (c appeared \(log.count("c.viewDidAppear")) times)")
        contract(shell.stack.value.map(\.route.name) == ["a", "c"],
                 "the books list a and c, found \(shell.stack.value.map { $0.route.name ?? "?" })")
    }

    // MARK: - 3. The screen the root's child pushed goes with the root

    func testRootSwitch_closesTheScreenPushedByTheRootsChild() {
        let log = EventLog("3.rootSwitchClosesChildScreen")
        defer { finish(log) }
        let shell = RootSwitchShell(log: log)
        let rig = makeRig(shell)
        let navigation = rig.navigation
        guard let outgoing = shell.outgoingChild else {
            setup(false, "the shell never built its outgoing root coordinator")
            return
        }

        let screen = RecordingScreen("x", log: log)
        outgoing.route(.push, to: screen, id: "x", onDismiss: { log.add("x.onDismiss") })
        awaitHostIdle(of: [shell.host, outgoing.host], "x is on the stack and at rest",
                      until: { log.count("x.viewDidAppear") == 1 && navigation.transitionCoordinator == nil }, timeout: 3)
        guard setup(navigation.viewControllers.count == 2 && navigation.viewControllers.contains { $0 === screen },
                    "x is on the stack and at rest before the switch: \(titles(navigation))") else { return }
        let shellContainer = navigation.viewControllers[0]

        log.add("root.call")
        shell.root(\.incoming)
        log.add("root.returned")

        awaitHostIdle(of: [shell.host, outgoing.host], "x is gone and UIKit is still",
                      until: { !navigation.viewControllers.contains { $0 === screen } && navigation.transitionCoordinator == nil },
                      timeout: 2)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(!navigation.viewControllers.contains { $0 === screen },
                 "x is no longer in UIKit's screen stack, found \(titles(navigation))")
        contract(navigation.viewControllers.count == 1 && navigation.viewControllers.first === shellContainer,
                 "only the shell is left on the stack, found \(titles(navigation))")
        awaitSentinel(shell, "a push sent after the last close or route")

        contract(log.count("x.onDismiss") == 1,
                 "x reports onDismiss exactly once (saw \(log.count("x.onDismiss")))")
        contract(log.happened("x.onDismiss", between: "root.call", and: "root.returned"),
                 "x reports onDismiss inside the root switch, not later")
    }

    // MARK: - 4. So does the screen of a coordinator the root's child pushed

    func testRootSwitch_closesTheScreenOfAGrandchildCoordinator() {
        let log = EventLog("4.rootSwitchClosesGrandchildScreen")
        defer { finish(log) }
        let shell = RootSwitchShell(log: log)
        let rig = makeRig(shell)
        let navigation = rig.navigation
        guard let outgoing = shell.outgoingChild else {
            setup(false, "the shell never built its outgoing root coordinator")
            return
        }

        let grandchild = FlowCoordinator("grandchild", log: log)
        outgoing.route(.push, to: grandchild, id: "grandchild", onDismiss: { log.add("grandchild.onDismiss") })
        awaitHostIdle(of: [shell.host, outgoing.host], "the grandchild coordinator is on the stack and at rest", until: {
            navigation.viewControllers.count == 2
                && navigation.transitionCoordinator == nil
                && navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 3)
        guard setup(navigation.viewControllers.count == 2 && navigation.transitionCoordinator == nil,
                    "the grandchild coordinator is on the stack and at rest: \(titles(navigation))") else { return }

        let screen = RecordingScreen("y", log: log)
        grandchild.route(.push, to: screen, id: "y", onDismiss: { log.add("y.onDismiss") })
        awaitHostIdle(of: [shell.host, outgoing.host, grandchild.host], "y is on the stack and at rest",
                      until: { log.count("y.viewDidAppear") == 1 && navigation.transitionCoordinator == nil }, timeout: 3)
        guard setup(navigation.viewControllers.count == 3 && navigation.viewControllers.contains { $0 === screen },
                    "y is on the stack and at rest before the switch: \(titles(navigation))") else { return }
        let shellContainer = navigation.viewControllers[0]

        log.add("root.call")
        shell.root(\.incoming)
        log.add("root.returned")

        awaitHostIdle(of: [shell.host, outgoing.host, grandchild.host], "only the shell is left and UIKit is still",
                      until: { navigation.viewControllers.count == 1 && navigation.transitionCoordinator == nil }, timeout: 2)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(!navigation.viewControllers.contains { $0 === screen },
                 "y is no longer in UIKit's screen stack, found \(titles(navigation))")
        contract(navigation.viewControllers.count == 1 && navigation.viewControllers.first === shellContainer,
                 "only the shell is left on the stack, found \(titles(navigation))")
        awaitSentinel(shell, "a push sent after the last close or route")

        contract(log.count("y.onDismiss") == 1 && log.count("grandchild.onDismiss") == 1,
                 "each onDismiss runs exactly once (y: \(log.count("y.onDismiss")), grandchild: \(log.count("grandchild.onDismiss")))")
        contract(log.happened("y.onDismiss", between: "root.call", and: "root.returned"),
                 "the grandchild's screen reports onDismiss inside the root switch, not later")
        contract(log.happened("grandchild.onDismiss", between: "root.call", and: "root.returned"),
                 "the grandchild coordinator reports onDismiss inside the root switch, not later")
    }

    // MARK: - 5. An animated root switch over a push in flight

    func testAnimatedRootSwitchDuringPush_waitsForThePush_thenReleasesTheOutgoingRoot() {
        weak var weakOutgoing: FlowCoordinator?
        // The scene runs in a pool of its own and the release is read outside it: an app drains
        // a pool on every run loop turn, a test method only when it returns, so an object UIKit
        // autoreleased while the switch ran would otherwise outlive the test body however long it waits.
        autoreleasepool {
            let log = EventLog("5.animatedRootSwitchDuringPush")
            defer { finish(log) }
            let shell = RootSwitchShell(log: log)
            let rig = makeRig(shell)
            let navigation = rig.navigation

            // Nothing in this test may hold the outgoing coordinator after the switch: not a local,
            // not a closure, not the shell (which keeps it weakly). Only the weak reference below
            // is read, and only after the switch is over.
            let screen = RecordingScreen("x", log: log)
            do {
                guard let outgoing = shell.outgoingChild else {
                    setup(false, "the shell never built its outgoing root coordinator")
                    return
                }
                weakOutgoing = outgoing
                outgoing.route(.push, to: screen, id: "x", onDismiss: { log.add("x.onDismiss") })
            }
            let shellContainer = navigation.viewControllers[0]

            // What the shell's container shows at the moment the earlier push is over.
            var outgoingRootShownWhenPushCompleted: Bool?
            screen.onDidAppear = { [weak shellContainer] in
                let shown = shellContainer?.children.contains { $0 is CoordinatorNavigationViewController<FlowCoordinator> } ?? false
                outgoingRootShownWhenPushCompleted = shown
                log.add("observe.outgoingRootShownWhenPushCompleted=\(shown)")
            }

            awaitObserved("the transition has begun", timeout: 1) { navigation.transitionCoordinator != nil || log.count("x.viewDidAppear") > 0 }
            guard setup(navigation.transitionCoordinator != nil && log.count("x.viewDidAppear") == 0,
                        "x's push is still animating when the root switch starts") else { return }

            log.add("root.call")
            shell.root(\.incoming, animation: .easeInOut)
            log.add("root.returned")

            // Not `weakOutgoing == nil`: inside this pool an object UIKit autoreleased while the switch ran cannot be
            // gone yet, so the release is read after the pool (below). What ends this wait is the switch being over:
            // x came and went, UIKit is still, and the shell shows the incoming root.
            awaitHostIdle(of: [shell.host], "x has appeared and gone, the shell shows the incoming root and UIKit is still", until: {
                log.count("x.viewDidAppear") >= 1
                    && log.count("x.viewDidDisappear") >= 1
                    && navigation.transitionCoordinator == nil
                    && shellContainer.children.count == 1
                    && !(shellContainer.children[0] is CoordinatorNavigationViewController<FlowCoordinator>)
            }, timeout: 3)

            // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
            contract(!navigation.viewControllers.contains { $0 === screen },
                     "x is no longer in UIKit's screen stack, found \(titles(navigation))")
            contract(navigation.viewControllers.count == 1
                     && navigation.viewControllers.first === shellContainer
                     && shellContainer.children.count == 1
                     && !(shellContainer.children[0] is CoordinatorNavigationViewController<FlowCoordinator>),
                     "the incoming root is what the shell shows now (children: \(titles(shellContainer.children)))")
            awaitSentinel(shell, "a push sent after the root switch")

            contract(log.count("x.onDismiss") == 1,
                     "x reports onDismiss exactly once (saw \(log.count("x.onDismiss")))")
            contract(log.happened("x.onDismiss", between: "root.call", and: "root.returned"),
                     "x reports onDismiss inside the root switch call, not after the animations")
            contract(log.count("x.viewDidAppear") == 1,
                     "the push that was in flight reports its completion exactly once (saw \(log.count("x.viewDidAppear")))")
            contract(outgoingRootShownWhenPushCompleted == true,
                     "the outgoing root is still in place when the earlier push completes; the slot is replaced after it "
                     + "(shown then: \(outgoingRootShownWhenPushCompleted.map { "\($0)" } ?? "push never completed"))")
            if let appeared = log.first("x.viewDidAppear"), let disappeared = log.first("x.viewDidDisappear") {
                contract(appeared < disappeared, "UIKit removes x after the earlier push completed, not during it")
            } else {
                contract(false, "x was removed by UIKit after its push completed (appear: \(log.count("x.viewDidAppear")), disappear: \(log.count("x.viewDidDisappear")))")
            }
        }
        // A release has no signal to hook: the pool the scene ran in has drained, and the object is looked for at
        // the end of each run loop turn.
        awaitObserved("the outgoing root coordinator is released", timeout: 3) { weakOutgoing == nil }
        contract(weakOutgoing == nil, "the outgoing root coordinator is released once the switch is over")
    }

    // MARK: - 6. A parent closes while a child coordinator's host is pushing

    func testParentPopLastDuringChildHostPush_waitsForTheChildPushAndCompletesOnce() {
        let log = EventLog("6.parentPopLastDuringChildHostPush")
        defer { finish(log) }
        let shell = FlowCoordinator("shell", log: log)
        let rig = makeRig(shell)
        let navigation = rig.navigation

        let child = FlowCoordinator("child", log: log)
        shell.route(.push, to: child, id: "child", onDismiss: { log.add("child.onDismiss") })
        awaitHostIdle(of: [shell.host], "the child coordinator is on the stack and at rest", until: {
            navigation.viewControllers.count == 2
                && navigation.transitionCoordinator == nil
                && navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 3)
        guard setup(navigation.viewControllers.count == 2 && navigation.transitionCoordinator == nil,
                    "the child coordinator is on the stack and at rest: \(titles(navigation))") else { return }
        let shellContainer = navigation.viewControllers[0]
        let childContainer = navigation.viewControllers[1]

        // The child opens a screen of its own. This is the push that is in flight when the parent closes.
        let screen = RecordingScreen("a", log: log)
        child.route(.push, to: screen, id: "a", onDismiss: { log.add("a.onDismiss") })

        awaitObserved("the transition has begun", timeout: 1) { navigation.transitionCoordinator != nil || log.count("a.viewDidAppear") > 0 }
        guard setup(navigation.transitionCoordinator != nil && log.count("a.viewDidAppear") == 0,
                    "the child's push is still animating when the parent closes") else { return }
        guard setup(navigation.viewControllers.count == 3 && navigation.viewControllers.contains { $0 === screen },
                    "the child's screen is on the stack: \(titles(navigation))") else { return }

        // The parent closes the child it opened. The child's container and its screen are in range.
        var stackAtCompletion: [UIViewController] = []
        #if DEBUG
        let watchdogBefore = NavigationHost.watchdogStats.values.reduce(0, +)
        #endif
        log.add("close.call")
        shell.popLast {
            stackAtCompletion = navigation.viewControllers
            log.add("close.completion")
        }
        log.add("close.returned")

        awaitHostIdle(of: [shell.host, child.host], "the push and the close are over and UIKit is still", until: {
            log.count("close.completion") >= 1
                && log.count("a.viewDidAppear") >= 1
                && navigation.transitionCoordinator == nil
        }, timeout: 3)
        // The stack is asserted before the sentinel, which puts a screen of its own on it; the counts after it.
        contract(navigation.viewControllers.count == 1 && navigation.viewControllers.first === shellContainer,
                 "only the shell is left on the stack, found \(titles(navigation))")
        awaitSentinel(shell, "a push sent after the last close or route")

        let pushCompleted = log.count("a.viewDidAppear")
        let closeCompleted = log.count("close.completion")
        contract(pushCompleted == 1,
                 "the push that was in flight reports its completion exactly once (saw \(pushCompleted))")
        contract(closeCompleted == 1,
                 "the close completion runs exactly once (saw \(closeCompleted))")
        contract(log.count("a.onDismiss") == 1 && log.count("child.onDismiss") == 1,
                 "each onDismiss runs exactly once (a: \(log.count("a.onDismiss")), child: \(log.count("child.onDismiss")))")
        contract(log.happened("a.onDismiss", between: "close.call", and: "close.returned"),
                 "the child's screen reports onDismiss inside the closing call, not after the animation")
        contract(log.happened("child.onDismiss", between: "close.call", and: "close.returned"),
                 "the child coordinator reports onDismiss inside the closing call, not after the animation")
        if let completion = log.first("close.completion"), let pushed = log.first("a.viewDidAppear") {
            contract(pushed < completion, "the earlier push completes before the close completion")
        }
        if closeCompleted >= 1 {
            contract(!stackAtCompletion.contains { $0 === childContainer } && !stackAtCompletion.contains { $0 === screen },
                     "UIKit has finished removing the screens when the completion runs (stack then: \(titles(stackAtCompletion)))")
        }
        // Same hole as the child dismiss during a child push: closing while the child's push is in flight, the child
        // container's only disappear is `.covered` once, so the close completion has come from the 3 s watchdog.
        // Time instead of UIKit's signal; red until fixed (DRI 2026-12-17).
        #if DEBUG
        contract(NavigationHost.watchdogStats.values.reduce(0, +) == watchdogBefore,
                 "the close completes on UIKit's signal, not on the host's 3 s watchdog")
        #endif
    }

    // MARK: - 7. An animated root switch between two SwiftUI roots

    func testAnimatedSwiftUIRootSwitch_releasesTheOutgoingRoot() {
        weak var weakOutgoing: SwiftUIRootProbe?
        // Same arrangement as 5: the scene runs in a pool of its own and the release is read outside it.
        autoreleasepool {
            let log = EventLog("7.animatedSwiftUIRootSwitch")
            defer { finish(log) }
            let shell = SwiftUIRootShell()
            let rig = makeRig(shell)
            let navigation = rig.navigation

            // Only the weak reference is read, and only after the switch is over: no local holds the probe.
            weakOutgoing = shell.outgoingProbe
            let shellContainer = navigation.viewControllers[0]
            let hostingBefore = shellContainer.children.first
            guard setup(weakOutgoing != nil, "the shell never built its outgoing root"),
                  setup(shell.hasRoot(\.outgoing) && navigation.transitionCoordinator == nil,
                        "the outgoing root is shown and nothing is in flight"),
                  setup(hostingBefore is UIHostingController<AnyView> && shellContainer.children.count == 1,
                        "the outgoing root is drawn by SwiftUI (children: \(titles(shellContainer.children)))") else { return }

            log.add("root.call")
            shell.root(\.incoming, animation: .easeInOut)
            log.add("root.returned")

            awaitHostIdle(of: [shell.host], "the animated switch is over", timeout: 1)

            setup(shell.hasRoot(\.incoming), "the incoming root is the active root now")
            setup(shellContainer.children.count == 1 && shellContainer.children.first === hostingBefore,
                  "the incoming root is drawn by the same SwiftUI hosting controller, so the switch went from SwiftUI to SwiftUI "
                  + "(children: \(titles(shellContainer.children)))")
        }
        awaitObserved("the outgoing root's object is released", timeout: 3) { weakOutgoing == nil }
        contract(weakOutgoing == nil, "the outgoing root's object is released once the switch is over")
    }
}
