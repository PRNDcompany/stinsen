//
//  Q16EntryPointHoleTests.swift
//  StinsenHostedTests
//
//  Q1.6a-g2. Hole candidates found by reading the entry points, written before any fix so each is
//  red or green on the code as it stands. A red one is a behaviour an app would see change when it
//  is fixed after the 3.0.0 tag.
//
//  H3  What `popLast` closes when a screen has no lifecycle probe on it.
//      The README says navigation never depends on the probe ("only lifecycle reporting does"),
//      but `ScreenChain.slots` tells a flow's screens from strangers by asking whether a
//      host's probe is attached (`isObserved(byAnyOf:)`). An app that reassigns a screen's
//      children removes the probe. Both shapes are run with the probe and with it taken off,
//      and must close the same thing.
//        a. a child coordinator's screen (parent.popLast closes the whole child flow);
//        b. a screen pushed by the coordinator that is the parent's root (parent.popLast has
//           nothing of its own to close).
//
//  M7  The same root switch and the same routes through the three ways a coordinator is shown:
//        nav      `coordinator.navigationController()`           (Stinsen's delegate proxy is installed)
//        vc       `coordinator.viewController()` inside a navigation controller the app built
//        swiftui  `coordinator.view()` inside a `UIHostingController` inside one
//      - the outgoing root's screen is closed, its `onDismiss` runs inside the `root(...)` call,
//        and the outgoing root is released, plain and animated;
//      - an animated SwiftUI-to-SwiftUI switch releases the outgoing root;
//      - a modal and a push through `route(...)` open and close alike.
//
//  L11 Where `onDismiss` runs for the same close, through the same three entries:
//        - a close the coordinator makes (`popLast`, `dismissCoordinator`, `popToRoot`):
//          inside the closing call;
//        - a pop UIKit makes without the coordinator (`popViewController(animated: false)`):
//          once the screen is gone from UIKit, `onDismiss` ran exactly once and the books no
//          longer hold the screen (the pop call cannot tell the coordinator, so not inside it).
//
//  Same shape as `TransitionQueueContractTests`: [setup] is the scenario not being put in place,
//  [contract] is the behaviour; waits end on their event (`awaitCallback`, `awaitArrival`, `awaitHostIdle`,
//  `awaitObserved`) with a ceiling, and "does not run again" is read after a route sent afterwards has arrived
//  (`awaitSentinel`); the order of events is
//  printed as `Q1_EVENT|<label>|<index>|<event>` and `Q1_SEQUENCE|<label>|...`; a release is read
//  outside the autorelease pool the scene ran in. Internals are not asserted, except the probe
//  itself, which is what H3 takes away.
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
private final class HoleLog {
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
private final class HoleScreen: UIViewController {
    let name: String
    private let log: HoleLog

    init(_ name: String, log: HoleLog) {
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
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        log.add("\(name).viewDidDisappear")
    }
}

/// A coordinator with one view as its root. Used as the screen-owning coordinator in every test.
@MainActor
private final class HoleFlow: NavigationCoordinatable {
    let stack = CoordinatorStack<HoleFlow>(initial: \.main)

    @Root var main = makeMain

    let name: String
    private let log: HoleLog

    init(_ name: String, log: HoleLog) {
        self.name = name
        self.log = log
    }

    func makeMain() -> some View { Text(name) }
}

/// The coordinator whose root is switched: `outgoing` is a coordinator, `incoming` a view.
/// It keeps the outgoing child weakly, so holding it does not keep the child alive.
@MainActor
private final class HoleRootShell: NavigationCoordinatable {
    let stack = CoordinatorStack<HoleRootShell>(initial: \.outgoing)

    @Root var outgoing = makeOutgoing
    @Root var incoming = makeIncoming

    private let log: HoleLog
    private(set) weak var outgoingChild: HoleFlow?

    init(log: HoleLog) {
        self.log = log
    }

    func makeOutgoing() -> HoleFlow {
        let child = HoleFlow("outgoing", log: log)
        outgoingChild = child
        return child
    }

    func makeIncoming() -> some View { Text("incoming") }
}

/// What a SwiftUI root keeps alive: an object its view holds, as an app's view model or store would be.
@MainActor
private final class HoleSwiftUIRootProbe {}

private struct HoleSwiftUIRootView: View {
    let probe: HoleSwiftUIRootProbe
    var body: some View { Text("outgoing") }
}

/// A coordinator whose two roots are both views, so a switch between them stays inside one
/// SwiftUI renderer. It keeps the outgoing view's probe weakly.
@MainActor
private final class HoleSwiftUIRootShell: NavigationCoordinatable {
    let stack = CoordinatorStack<HoleSwiftUIRootShell>(initial: \.outgoing)

    @Root var outgoing = makeOutgoing
    @Root var incoming = makeIncoming

    private(set) weak var outgoingProbe: HoleSwiftUIRootProbe?

    func makeOutgoing() -> some View {
        let probe = HoleSwiftUIRootProbe()
        outgoingProbe = probe
        return HoleSwiftUIRootView(probe: probe)
    }

    func makeIncoming() -> some View { Text("incoming") }
}

/// The three ways an app shows a coordinator.
private enum Entry: CaseIterable {
    case nav
    case vc
    case swiftui

    var label: String {
        switch self {
        case .nav: return "nav"
        case .vc: return "vc"
        case .swiftui: return "swiftui"
        }
    }

    var summary: String {
        switch self {
        case .nav: return "navigationController()"
        case .vc: return "viewController() in an app-built navigation controller"
        case .swiftui: return "view() in a hosting controller in a navigation controller"
        }
    }
}

/// A window on the app's scene with the coordinator shown through `entry`. The navigation
/// controller is the one pushes land on in all three.
@MainActor
private final class EntryRig<Root: NavigationCoordinatable> {
    let coordinator: Root
    let window: UIWindow
    let navigation: UINavigationController

    init(_ coordinator: Root, entry: Entry) {
        self.coordinator = coordinator
        switch entry {
        case .nav:
            navigation = coordinator.navigationController()
        case .vc:
            navigation = UINavigationController(rootViewController: coordinator.viewController())
        case .swiftui:
            navigation = UINavigationController(rootViewController: UIHostingController(rootView: coordinator.view()))
        }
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

/// What a `popLast` left behind. Compared as text between the two H3 runs.
private struct PopLastOutcome: CustomStringConvertible {
    let onlyEntryLeft: Bool
    let stack: String
    let dismissedInsideCall: [String]
    let completions: Int

    var description: String {
        "stack=\(stack) dismissedInsideCall=\(dismissedInsideCall) completions=\(completions)"
    }
}

// MARK: - Tests

@MainActor
final class Q16EntryPointHoleTests: XCTestCase {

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

    private func makeRig<Root: NavigationCoordinatable>(_ coordinator: Root, entry: Entry) -> EntryRig<Root> {
        let rig = EntryRig(coordinator, entry: entry)
        closers.append { rig.close() }
        awaitHostIdle(of: [coordinator.host], "the root screen and the host's base are in the window", until: {
            rig.navigation.viewControllers.first?.viewIfLoaded?.window != nil
                && rig.coordinator.host.base?.viewIfLoaded?.window != nil
        }, timeout: 3)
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

    private func finish(_ log: HoleLog) {
        log.dump()
        for report in misuse {
            print("Q1_MISUSE|\(log.label)|\(report.replacingOccurrences(of: "\n", with: " "))")
        }
    }

    private func probes(on screen: UIViewController) -> [ScreenProbe] {
        screen.children.compactMap { $0 as? ScreenProbe }
    }

    /// What an app that reassigns a screen's children does to the probe, step for step the way
    /// the core itself takes one off (`NavigationHost.detachProbe`), without telling the host.
    private func stripProbes(from screen: UIViewController) {
        for probe in probes(on: screen) {
            probe.willMove(toParent: nil)
            probe.view.removeFromSuperview()
            probe.removeFromParent()
        }
    }

    private func atRest(_ navigation: UINavigationController, count: Int) -> Bool {
        navigation.viewControllers.count == count
            && navigation.transitionCoordinator == nil
            && navigation.topViewController?.viewIfLoaded?.window != nil
    }

    // MARK: - H3a. A child coordinator's screen without its probe

    /// A parent closes the child coordinator it pushed (`popLast`) while one of the child's screens
    /// has lost its probe. The child's flow is the child's screens too, so all of it must go.
    private func closeChildFlow(probe keepsProbe: Bool) -> PopLastOutcome? {
        let log = HoleLog("H3a.parentPopLastOverChildFlow.\(keepsProbe ? "withProbe" : "withoutProbe")")
        defer { finish(log) }
        let shell = HoleFlow("shell", log: log)
        let rig = makeRig(shell, entry: .nav)
        defer { rig.close() }
        let navigation = rig.navigation

        let child = HoleFlow("child", log: log)
        shell.route(.push, to: child, id: "child", onDismiss: { log.add("child.onDismiss") })
        awaitHostIdle(of: [shell.host], "the child coordinator is on the stack and at rest",
                      until: { self.atRest(navigation, count: 2) }, timeout: 3)
        guard setup(atRest(navigation, count: 2),
                    "the child coordinator is on the stack and at rest: \(titles(navigation))") else { return nil }
        let shellContainer = navigation.viewControllers[0]

        let screen = HoleScreen("a", log: log)
        child.route(.push, to: screen, id: "a", onDismiss: { log.add("a.onDismiss") })
        awaitHostIdle(of: [shell.host, child.host], "the child's screen is on the stack and at rest",
                      until: { log.count("a.viewDidAppear") == 1 && self.atRest(navigation, count: 3) }, timeout: 3)
        guard setup(atRest(navigation, count: 3) && probes(on: screen).count == 1,
                    "the child's screen is on the stack, at rest, with its probe: \(titles(navigation)), probes \(probes(on: screen).count)") else { return nil }

        if !keepsProbe {
            stripProbes(from: screen)
            guard setup(probes(on: screen).isEmpty, "the probe is off the child's screen") else { return nil }
        }

        awaitCallback("the close's completion ran", timeout: 2) { fulfill in
            log.add("popLast.call")
            shell.popLast {
                log.add("popLast.completion")
                fulfill()
            }
            log.add("popLast.returned")
        }
        awaitHostIdle(of: [shell.host, child.host], "UIKit is still after the close",
                      until: { navigation.transitionCoordinator == nil }, timeout: 2)

        // The stack is read before the sentinel, which puts a screen of its own on it; the completion count after.
        let onlyEntryLeft = navigation.viewControllers.count == 1 && navigation.viewControllers.first === shellContainer
        let stack = titles(navigation)
        awaitSentinel(shell, "a push sent after the close")

        return PopLastOutcome(
            onlyEntryLeft: onlyEntryLeft,
            stack: stack,
            dismissedInsideCall: ["a", "child"].filter {
                log.happened("\($0).onDismiss", between: "popLast.call", and: "popLast.returned")
            },
            completions: log.count("popLast.completion")
        )
    }

    func testH3_popLastClosesTheSameFlowWithAndWithoutTheProbe_childCoordinatorsScreen() {
        guard let with = closeChildFlow(probe: true), let without = closeChildFlow(probe: false) else { return }
        print("Q1_OUTCOME|H3a|withProbe|\(with)")
        print("Q1_OUTCOME|H3a|withoutProbe|\(without)")

        contract(with.onlyEntryLeft && with.dismissedInsideCall == ["a", "child"] && with.completions == 1,
                 "with the probe, the parent's popLast closes the child and its screen inside the call, once (\(with))")
        contract(without.onlyEntryLeft,
                 "without the probe on the child's screen, the parent's popLast still closes the whole child flow (\(without))")
        contract(without.dismissedInsideCall == ["a", "child"],
                 "without the probe, both onDismiss run inside the popLast call (\(without))")
        contract(String(describing: without) == String(describing: with),
                 "popLast closes the same screens with and without the probe (with: \(with); without: \(without))")
    }

    // MARK: - H3b. The screen of the coordinator that is the parent's root, without its probe

    /// The shell's root is a coordinator, and that coordinator pushed a screen. The shell opened
    /// nothing itself, so its `popLast` has nothing of its own to close.
    private func popLastOverRootChildScreen(probe keepsProbe: Bool) -> PopLastOutcome? {
        let log = HoleLog("H3b.shellPopLastOverRootChildScreen.\(keepsProbe ? "withProbe" : "withoutProbe")")
        defer { finish(log) }
        let shell = HoleRootShell(log: log)
        let rig = makeRig(shell, entry: .nav)
        defer { rig.close() }
        let navigation = rig.navigation
        guard let outgoing = shell.outgoingChild else {
            setup(false, "the shell never built its outgoing root coordinator")
            return nil
        }

        let screen = HoleScreen("x", log: log)
        outgoing.route(.push, to: screen, id: "x", onDismiss: { log.add("x.onDismiss") })
        awaitHostIdle(of: [shell.host, outgoing.host], "x is on the stack and at rest",
                      until: { log.count("x.viewDidAppear") == 1 && self.atRest(navigation, count: 2) }, timeout: 3)
        guard setup(atRest(navigation, count: 2) && probes(on: screen).count == 1,
                    "x is on the stack, at rest, with its probe: \(titles(navigation)), probes \(probes(on: screen).count)") else { return nil }

        if !keepsProbe {
            stripProbes(from: screen)
            guard setup(probes(on: screen).isEmpty, "the probe is off x") else { return nil }
        }

        awaitCallback("the close's completion ran", timeout: 2) { fulfill in
            log.add("popLast.call")
            shell.popLast {
                log.add("popLast.completion")
                fulfill()
            }
            log.add("popLast.returned")
        }
        awaitHostIdle(of: [shell.host, outgoing.host], "UIKit is still after the close",
                      until: { navigation.transitionCoordinator == nil }, timeout: 2)

        // The stack is read before the sentinel, which puts a screen of its own on it; the completion count after.
        let onlyEntryLeft = !navigation.viewControllers.contains { $0 === screen }
        let stack = titles(navigation)
        awaitSentinel(shell, "a push sent after the close")

        return PopLastOutcome(
            onlyEntryLeft: onlyEntryLeft,
            stack: stack,
            dismissedInsideCall: ["x"].filter {
                log.happened("\($0).onDismiss", between: "popLast.call", and: "popLast.returned")
            },
            completions: log.count("popLast.completion")
        )
    }

    func testH3_popLastClosesTheSameScreenWithAndWithoutTheProbe_rootCoordinatorsScreen() {
        guard let with = popLastOverRootChildScreen(probe: true),
              let without = popLastOverRootChildScreen(probe: false) else { return }
        print("Q1_OUTCOME|H3b|withProbe|\(with)")
        print("Q1_OUTCOME|H3b|withoutProbe|\(without)")

        // `onlyEntryLeft` reads "x is gone" here. With the probe, the shell has nothing of its own
        // to close, so x stays; that is what the probe-less run is compared with.
        contract(!with.onlyEntryLeft && with.dismissedInsideCall.isEmpty && with.completions == 1,
                 "with the probe, the shell's popLast closes nothing of its root coordinator's (\(with))")
        contract(!without.onlyEntryLeft && without.dismissedInsideCall.isEmpty,
                 "without the probe on x, the shell's popLast still closes nothing of its root coordinator's (\(without))")
        contract(String(describing: without) == String(describing: with),
                 "popLast closes the same screens with and without the probe (with: \(with); without: \(without))")
    }

    // MARK: - M7. A root switch through each entry

    private func rootSwitchScenario(_ entry: Entry, animated: Bool) {
        weak var weakOutgoing: HoleFlow?
        // The scene runs in a pool of its own and the release is read outside it: an app drains a
        // pool on every run loop turn, a test method only when it returns.
        autoreleasepool {
            let log = HoleLog("M7.rootSwitch.\(entry.label).\(animated ? "animated" : "plain")")
            defer { finish(log) }
            let shell = HoleRootShell(log: log)
            let rig = makeRig(shell, entry: entry)
            let navigation = rig.navigation

            // Nothing in this test may hold the outgoing coordinator after the switch: not a local,
            // not a closure. Only the weak reference below is read, and only after the switch.
            let screen = HoleScreen("x", log: log)
            do {
                guard let outgoing = shell.outgoingChild else {
                    setup(false, "the shell never built its outgoing root coordinator")
                    return
                }
                weakOutgoing = outgoing
                // Weak: the wait must not be what keeps the outgoing coordinator alive.
                awaitHostIdle(of: [shell.host], "the outgoing root's base is in the window",
                              until: { [weak outgoing] in outgoing?.host.base?.viewIfLoaded?.window != nil }, timeout: 3)
                outgoing.route(.push, to: screen, id: "x", onDismiss: { log.add("x.onDismiss") })
            }
            awaitHostIdle(of: [shell.host], "x is on the stack and at rest",
                          until: { log.count("x.viewDidAppear") == 1 && self.atRest(navigation, count: 2) }, timeout: 3)
            guard setup(atRest(navigation, count: 2) && navigation.viewControllers.contains { $0 === screen },
                        "[\(entry.summary)] x is on the stack and at rest before the switch: \(titles(navigation))") else { return }
            let entryScreen = navigation.viewControllers[0]

            log.add("root.call")
            if animated {
                shell.root(\.incoming, animation: .easeInOut)
            } else {
                shell.root(\.incoming)
            }
            log.add("root.returned")

            awaitHostIdle(of: [shell.host], "x is gone and UIKit is still",
                          until: { !navigation.viewControllers.contains { $0 === screen } && navigation.transitionCoordinator == nil },
                          timeout: 2)

            // The stack is asserted before the sentinel, which puts a screen of its own on it; the count after.
            contract(!navigation.viewControllers.contains { $0 === screen },
                     "[\(entry.summary)] x is no longer in UIKit's screen stack, found \(titles(navigation))")
            contract(navigation.viewControllers.count == 1 && navigation.viewControllers.first === entryScreen,
                     "[\(entry.summary)] only the shell is left on the stack, found \(titles(navigation))")
            contract(shell.hasRoot(\.incoming),
                     "[\(entry.summary)] the incoming root is the active root")
            awaitSentinel(shell, "a push sent after the root switch")
            contract(log.count("x.onDismiss") == 1,
                     "[\(entry.summary)] x reports onDismiss exactly once (saw \(log.count("x.onDismiss")))")
            contract(log.happened("x.onDismiss", between: "root.call", and: "root.returned"),
                     "[\(entry.summary)] x reports onDismiss inside the root switch, not later")
        }
        // A release has no signal to hook: the pool the scene ran in has drained, and the object is looked for at
        // the end of each run loop turn.
        awaitObserved("the outgoing root coordinator is released", timeout: 3) { weakOutgoing == nil }
        contract(weakOutgoing == nil,
                 "[\(entry.summary)] the outgoing root coordinator is released once the \(animated ? "animated " : "")switch is over")
    }

    func testM7_rootSwitch_closesTheChildsScreenAndReleasesTheOutgoingRoot_nav() {
        rootSwitchScenario(.nav, animated: false)
    }

    func testM7_rootSwitch_closesTheChildsScreenAndReleasesTheOutgoingRoot_vc() {
        rootSwitchScenario(.vc, animated: false)
    }

    func testM7_rootSwitch_closesTheChildsScreenAndReleasesTheOutgoingRoot_swiftui() {
        rootSwitchScenario(.swiftui, animated: false)
    }

    func testM7_animatedRootSwitch_closesTheChildsScreenAndReleasesTheOutgoingRoot_nav() {
        rootSwitchScenario(.nav, animated: true)
    }

    func testM7_animatedRootSwitch_closesTheChildsScreenAndReleasesTheOutgoingRoot_vc() {
        rootSwitchScenario(.vc, animated: true)
    }

    func testM7_animatedRootSwitch_closesTheChildsScreenAndReleasesTheOutgoingRoot_swiftui() {
        rootSwitchScenario(.swiftui, animated: true)
    }

    // MARK: - M7. An animated SwiftUI-to-SwiftUI switch through the other two entries

    /// `releaseInactiveSlot` is called from `CoordinatorNavigationViewController` only; the
    /// `view()` entry renders the slots itself.
    private func swiftUIRootSwitchScenario(_ entry: Entry) {
        weak var weakOutgoing: HoleSwiftUIRootProbe?
        autoreleasepool {
            let log = HoleLog("M7.swiftUIRootSwitch.\(entry.label)")
            defer { finish(log) }
            let shell = HoleSwiftUIRootShell()
            let rig = makeRig(shell, entry: entry)
            let navigation = rig.navigation

            weakOutgoing = shell.outgoingProbe
            guard setup(weakOutgoing != nil, "[\(entry.summary)] the shell never built its outgoing root"),
                  setup(shell.hasRoot(\.outgoing) && navigation.transitionCoordinator == nil,
                        "[\(entry.summary)] the outgoing root is shown and nothing is in flight") else { return }

            log.add("root.call")
            shell.root(\.incoming, animation: .easeInOut)
            log.add("root.returned")

            awaitHostIdle(of: [shell.host], "the animated switch is over", timeout: 1)

            setup(shell.hasRoot(\.incoming), "[\(entry.summary)] the incoming root is the active root now")
        }
        awaitObserved("the outgoing root's object is released", timeout: 3) { weakOutgoing == nil }
        contract(weakOutgoing == nil,
                 "[\(entry.summary)] the outgoing root's object is released once the animated switch is over")
    }

    func testM7_animatedSwiftUIRootSwitch_releasesTheOutgoingRoot_vc() {
        swiftUIRootSwitchScenario(.vc)
    }

    func testM7_animatedSwiftUIRootSwitch_releasesTheOutgoingRoot_swiftui() {
        swiftUIRootSwitchScenario(.swiftui)
    }

    // MARK: - M7. A push and a modal through each entry

    private func presentedScreen(_ navigation: UINavigationController) -> UIViewController? {
        navigation.presentedViewController ?? navigation.topViewController?.presentedViewController
    }

    /// Push a, present m over it, close m, close a, then push b: the same screens appear and go
    /// whichever way the coordinator is shown.
    private func pushModalScenario(_ entry: Entry) {
        let log = HoleLog("M7.pushModal.\(entry.label)")
        defer { finish(log) }
        let shell = HoleFlow("shell", log: log)
        let rig = makeRig(shell, entry: entry)
        let navigation = rig.navigation
        let entryScreen = navigation.viewControllers[0]

        let a = HoleScreen("a", log: log)
        shell.route(.push, to: a, id: "a", onDismiss: { log.add("a.onDismiss") })
        awaitHostIdle(of: [shell.host], "a is pushed and at rest",
                      until: { log.count("a.viewDidAppear") == 1 && self.atRest(navigation, count: 2) }, timeout: 3)
        guard setup(atRest(navigation, count: 2) && navigation.viewControllers[1] === a,
                    "[\(entry.summary)] a is pushed and at rest: \(titles(navigation))") else { return }

        let m = HoleScreen("m", log: log)
        shell.route(.modal, to: m, id: "m", onDismiss: { log.add("m.onDismiss") })
        awaitHostIdle(of: [shell.host], "m is presented and at rest", until: {
            m.presentingViewController != nil
                && m.viewIfLoaded?.window != nil
                && !m.isBeingPresented
                && m.transitionCoordinator == nil
        }, timeout: 5)
        guard setup(m.presentingViewController != nil && log.count("m.viewDidAppear") == 1,
                    "[\(entry.summary)] m is presented and at rest (a is under it: \(titles(navigation)))") else { return }
        contract(navigation.viewControllers.count == 2 && navigation.viewControllers[1] === a,
                 "[\(entry.summary)] presenting m leaves the stack as it was, found \(titles(navigation))")

        awaitCallback("m's close completion ran", timeout: 5) { fulfill in
            log.add("closeM.call")
            shell.popLast {
                log.add("closeM.completion")
                fulfill()
            }
            log.add("closeM.returned")
        }
        awaitHostIdle(of: [shell.host], "m is gone and UIKit is still",
                      until: { self.presentedScreen(navigation) == nil && navigation.transitionCoordinator == nil }, timeout: 5)
        contract(log.count("m.onDismiss") == 1 && log.happened("m.onDismiss", between: "closeM.call", and: "closeM.returned"),
                 "[\(entry.summary)] m reports onDismiss once, inside the closing call (saw \(log.count("m.onDismiss")))")
        contract(log.count("closeM.completion") == 1 && presentedScreen(navigation) == nil,
                 "[\(entry.summary)] m is gone and the completion ran once (completions \(log.count("closeM.completion")))")
        contract(navigation.viewControllers.count == 2 && navigation.viewControllers[1] === a,
                 "[\(entry.summary)] a is still the top of the stack after m closes, found \(titles(navigation))")

        awaitCallback("a's close completion ran", timeout: 3) { fulfill in
            log.add("closeA.call")
            shell.popLast {
                log.add("closeA.completion")
                fulfill()
            }
            log.add("closeA.returned")
        }
        awaitHostIdle(of: [shell.host], "a is gone and UIKit is still", until: { self.atRest(navigation, count: 1) }, timeout: 3)
        contract(log.count("a.onDismiss") == 1 && log.happened("a.onDismiss", between: "closeA.call", and: "closeA.returned"),
                 "[\(entry.summary)] a reports onDismiss once, inside the closing call (saw \(log.count("a.onDismiss")))")
        contract(navigation.viewControllers.count == 1 && navigation.viewControllers.first === entryScreen,
                 "[\(entry.summary)] only the shell is left, found \(titles(navigation))")

        let b = HoleScreen("b", log: log)
        shell.route(.push, to: b, id: "b", onDismiss: { log.add("b.onDismiss") })
        awaitHostIdle(of: [shell.host], "b is pushed and at rest",
                      until: { log.count("b.viewDidAppear") == 1 && self.atRest(navigation, count: 2) }, timeout: 3)
        // The stack is read before the sentinel, which puts a screen of its own on it; the appearance count after.
        let bOnTop = navigation.viewControllers.count == 2 && navigation.viewControllers[1] === b
        let stackNow = titles(navigation)
        awaitSentinel(shell, "a push sent after b")
        contract(log.count("b.viewDidAppear") == 1 && bOnTop,
                 "[\(entry.summary)] a push made afterwards arrives once on the entry's navigation controller, found \(stackNow)")
    }

    func testM7_pushThenModalThenCloseBoth_nav() { pushModalScenario(.nav) }
    func testM7_pushThenModalThenCloseBoth_vc() { pushModalScenario(.vc) }
    func testM7_pushThenModalThenCloseBoth_swiftui() { pushModalScenario(.swiftui) }

    // MARK: - L11. A close the coordinator makes

    /// One close: `perform` starts it with the completion it must run; the books and UIKit are
    /// read once it is over.
    private func closeStep(
        _ name: String,
        log: HoleLog,
        navigation: UINavigationController,
        hosts: [NavigationHost],
        entry: Entry,
        remaining: Int,
        onDismiss lines: [String],
        perform: (@escaping () -> Void) -> Void
    ) {
        awaitCallback("\(name): the completion ran") { fulfill in
            log.add("\(name).call")
            perform {
                log.add("\(name).completion")
                fulfill()
            }
            log.add("\(name).returned")
        }
        awaitHostIdle(of: hosts, "\(name): \(remaining) screens are left and UIKit is still",
                      until: { self.atRest(navigation, count: remaining) }, timeout: 3)
        for line in lines {
            contract(log.count(line) == 1,
                     "[\(entry.summary)] \(name): \(line) ran exactly once (saw \(log.count(line)))")
            contract(log.happened(line, between: "\(name).call", and: "\(name).returned"),
                     "[\(entry.summary)] \(name): \(line) ran inside the closing call, not after it")
        }
        contract(log.count("\(name).completion") == 1,
                 "[\(entry.summary)] \(name): the completion ran exactly once (saw \(log.count("\(name).completion")))")
        contract(navigation.viewControllers.count == remaining,
                 "[\(entry.summary)] \(name): \(remaining) screens are left, found \(titles(navigation))")
    }

    private func coordinatorCloseScenario(_ entry: Entry) {
        let log = HoleLog("L11.coordinatorClose.\(entry.label)")
        defer { finish(log) }
        let shell = HoleFlow("shell", log: log)
        let rig = makeRig(shell, entry: entry)
        let navigation = rig.navigation

        let a = HoleScreen("a", log: log)
        shell.route(.push, to: a, id: "a", onDismiss: { log.add("a.onDismiss") })
        let child = HoleFlow("child", log: log)
        shell.route(.push, to: child, id: "child", onDismiss: { log.add("child.onDismiss") })
        awaitHostIdle(of: [shell.host, child.host], "a and the child coordinator are on the stack and at rest",
                      until: { self.atRest(navigation, count: 3) && log.count("a.viewDidAppear") >= 1 }, timeout: 3)
        guard setup(atRest(navigation, count: 3),
                    "[\(entry.summary)] a and the child coordinator are on the stack and at rest: \(titles(navigation))") else { return }

        let c = HoleScreen("c", log: log)
        child.route(.push, to: c, id: "c", onDismiss: { log.add("c.onDismiss") })
        awaitHostIdle(of: [shell.host, child.host], "the child's screen c is on the stack and at rest",
                      until: { log.count("c.viewDidAppear") == 1 && self.atRest(navigation, count: 4) }, timeout: 3)
        guard setup(atRest(navigation, count: 4),
                    "[\(entry.summary)] the child's screen c is on the stack and at rest: \(titles(navigation))") else { return }

        closeStep("c.popLast", log: log, navigation: navigation, hosts: [shell.host, child.host], entry: entry, remaining: 3, onDismiss: ["c.onDismiss"]) {
            child.popLast($0)
        }
        closeStep("child.dismissCoordinator", log: log, navigation: navigation, hosts: [shell.host, child.host], entry: entry, remaining: 2, onDismiss: ["child.onDismiss"]) {
            child.dismissCoordinator($0)
        }
        closeStep("shell.popToRoot", log: log, navigation: navigation, hosts: [shell.host, child.host], entry: entry, remaining: 1, onDismiss: ["a.onDismiss"]) {
            shell.popToRoot($0)
        }
        // A push sent after the last close and awaited: whatever was still going to run again has run.
        awaitSentinel(shell, "a push sent after the last close")
        for line in ["a.onDismiss", "child.onDismiss", "c.onDismiss"] {
            contract(log.count(line) == 1, "[\(entry.summary)] \(line) did not run again later (saw \(log.count(line)))")
        }
    }

    func testL11_coordinatorClose_onDismissRunsInsideTheCall_nav() { coordinatorCloseScenario(.nav) }
    func testL11_coordinatorClose_onDismissRunsInsideTheCall_vc() { coordinatorCloseScenario(.vc) }
    func testL11_coordinatorClose_onDismissRunsInsideTheCall_swiftui() { coordinatorCloseScenario(.swiftui) }

    // MARK: - L11. A pop UIKit makes without the coordinator

    /// UIKit's own `popViewController` gives the coordinator no way to know inside the call, so the
    /// contract is what follows once UIKit has taken the screen away: `onDismiss` ran exactly once
    /// (not zero, not twice) and the coordinator's books no longer hold the screen. This replaces an
    /// earlier "inside the pop call" check that no public API could satisfy.
    private func uikitPopScenario(_ entry: Entry) {
        let log = HoleLog("L11.uikitPop.\(entry.label)")
        defer { finish(log) }
        let shell = HoleFlow("shell", log: log)
        let rig = makeRig(shell, entry: entry)
        let navigation = rig.navigation

        let a = HoleScreen("a", log: log)
        shell.route(.push, to: a, id: "a", onDismiss: { log.add("a.onDismiss") })
        awaitHostIdle(of: [shell.host], "a is pushed and at rest",
                      until: { log.count("a.viewDidAppear") == 1 && self.atRest(navigation, count: 2) }, timeout: 3)
        guard setup(atRest(navigation, count: 2) && navigation.viewControllers[1] === a,
                    "[\(entry.summary)] a is pushed and at rest: \(titles(navigation))") else { return }

        log.add("uikitPop.call")
        navigation.popViewController(animated: false)
        log.add("uikitPop.returned")

        awaitHostIdle(of: [shell.host], "UIKit reported a gone, onDismiss ran and the stack is at rest", until: {
            log.count("a.viewDidDisappear") >= 1 && log.count("a.onDismiss") >= 1 && self.atRest(navigation, count: 1)
        }, timeout: 2)

        // The stack and the books are read before the sentinel, which puts a screen of its own on both; the counts after.
        let stackIsRoot = navigation.viewControllers.count == 1
        let stackNow = titles(navigation)
        let booksEmpty = shell.stack.value.isEmpty
        let booksNow = shell.stack.value.map(\.route.name)
        awaitSentinel(shell, "a push sent after UIKit's pop")

        guard setup(log.count("a.viewDidDisappear") == 1 && stackIsRoot,
                    "[\(entry.summary)] UIKit took a off the stack and reported it gone once: \(stackNow), saw \(log.count("a.viewDidDisappear")) viewDidDisappear") else { return }
        contract(log.count("a.onDismiss") == 1,
                 "[\(entry.summary)] a reports onDismiss exactly once after UIKit removed it (saw \(log.count("a.onDismiss")))")
        contract(booksEmpty,
                 "[\(entry.summary)] the coordinator's books no longer hold a, found \(booksNow)")
    }

    func testL11_uikitPop_onDismissRunsExactlyOnceAfterUIKitRemovesTheScreen_nav() { uikitPopScenario(.nav) }
    func testL11_uikitPop_onDismissRunsExactlyOnceAfterUIKitRemovesTheScreen_vc() { uikitPopScenario(.vc) }
    func testL11_uikitPop_onDismissRunsExactlyOnceAfterUIKitRemovesTheScreen_swiftui() { uikitPopScenario(.swiftui) }
}
