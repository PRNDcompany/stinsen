//
//  Q16MiscHoleTests.swift
//  StinsenHostedTests
//
//  Q1.6a-g3. Hole candidates that change what an app sees if they are fixed after the tag. Each
//  test says what an app should be able to rely on once the hole is closed, and is not softened
//  to match the code as it is. Whether it is red or green on the code as it is, is for the
//  Q1.6b run to say.
//
//    1. A root that needs an input is chosen without one, `root(\.needsInput)`. It compiles
//       (the `Input` overloads of `root(_:)` take no argument) and then traps on `() as! Input`
//       (`NavigationCoordinatable._createRouteOutput`). Expected: it is reported as a misuse and
//       ignored — the current root stays, the app keeps running. A trap cannot be caught, so the
//       test is named `testCrash_...` and is run on its own.
//    2. A tab chosen from code (`selectTab`, `focusFirst`) is announced to the tab's `onTapped` as
//       a re-tap when it is the tab already showing. `onTapped(isRepeat: true)` is how an app
//       pops a tab's flow back to its start when the user taps the tab they are on; code that
//       merely makes sure a tab is showing must not do that. A real user re-tap must keep doing it.
//    3. The DEBUG leak detector's alert is presented on the topmost presented screen, and the
//       screen chain then counts the alert as the frontmost screen of the app. Expected: the next
//       `route` opens over the app's own screens whether or not the alert is up (a push still
//       lands on the navigation controller; a modal is not presented by the alert).
//
//  They live here, not in `Tests/StinsenTests`, for the reasons given in
//  `TransitionQueueContractTests.swift`: the transition and the alert need a real scene.
//
//  What is observed, and what each word means
//  - Every assertion message starts with `[setup]` (the scenario could not be put in place; not
//    a verdict about the code) or `[contract]` (the behaviour under test).
//  - The order in which things happened is printed as `Q1_EVENT|<test>|<index>|<event>` and once
//    more as `Q1_SEQUENCE|<test>|...`. Reports of `PresentationMisuse` are printed as
//    `Q1_MISUSE|<test>|...`.
//  - Waits are `settle(until:)` with a deadline. Something that never comes shows up as a failed
//    assertion at the deadline; the deadline is not lengthened. There is no fixed-time wait except
//    `quietPeriod()`, which only gives a duplicate the time to show itself.
//
//  Internals are not asserted (no tokens, no slot indexes): only what an app can see.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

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

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        log.add("\(name).viewDidAppear")
    }
}

/// A coordinator with one view as its root: the screen-owning coordinator of test 3 (and the leaker it keeps alive).
@MainActor
private final class ShellCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<ShellCoordinator>(initial: \.main)

    @Root var main = makeMain

    let name: String

    init(_ name: String) { self.name = name }

    func makeMain() -> some View { Text(name) }
}

/// A coordinator with a root that needs no input and one that needs a `String`.
@MainActor
private final class InputRootShell: NavigationCoordinatable {
    let stack = CoordinatorStack<InputRootShell>(initial: \.main)

    @Root var main = makeMain
    @Root var needsInput = makeNeedsInput

    private(set) var needsInputBuilds: [String] = []

    func makeMain() -> some View { Text("main") }

    func makeNeedsInput(_ token: String) -> some View {
        needsInputBuilds.append(token)
        return Text("needs input: \(token)")
    }
}

/// Two view tabs. Each reports a tap to `taps` as `<tab>/<repeat|switch>`, in order.
@MainActor
private final class TapTabs: TabCoordinatable {
    let child = TabChild(startingItems: [\TapTabs.first, \TapTabs.second])

    private(set) var taps: [String] = []

    @Route(tabItem: makeTabItem, tabBarItem: makeFirstBarItem, onTapped: tappedFirst) var first = makeFirst
    @Route(tabItem: makeTabItem, tabBarItem: makeSecondBarItem, onTapped: tappedSecond) var second = makeSecond

    func makeFirst() -> some View { Text("first") }
    func makeSecond() -> some View { Text("second") }
    func makeTabItem(isActive: Bool) -> some View { EmptyView() }
    func makeFirstBarItem() -> UITabBarItem { UITabBarItem(title: "first", image: nil, tag: 0) }
    func makeSecondBarItem() -> UITabBarItem { UITabBarItem(title: "second", image: nil, tag: 1) }

    func tappedFirst(_ isRepeat: Bool, view: AnyView) {
        taps.append("first/" + (isRepeat ? "repeat" : "switch"))
    }

    func tappedSecond(_ isRepeat: Bool, view: AnyView) {
        taps.append("second/" + (isRepeat ? "repeat" : "switch"))
    }

    var repeatTaps: [String] { taps.filter { $0.hasSuffix("/repeat") } }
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

/// A window on the app's scene with a tab coordinator's `UITabBarController` as its root.
@MainActor
private final class TabRig {
    let tabs: TapTabs
    let window: UIWindow
    let tabBarController: UITabBarController

    init?(_ tabs: TapTabs) {
        self.tabs = tabs
        guard let controller = tabs.viewController() as? UITabBarController else { return nil }
        tabBarController = controller
        window = AppHostWindow.make()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.loadViewIfNeeded()
        window.layoutIfNeeded()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// What UIKit does when the user taps a tab: the selection moves, then the delegate is told.
    /// Tapping the tab already showing reaches the delegate the same way.
    func userTaps(_ index: Int) {
        guard let controllers = tabBarController.viewControllers, controllers.indices.contains(index) else { return }
        tabBarController.selectedIndex = index
        tabBarController.delegate?.tabBarController?(tabBarController, didSelect: controllers[index])
    }
}

/// The window the DEBUG leak detector presents its alert from.
///
/// `CoordinatorMemoryLeakDetector` looks for `connectedScenes.first`'s `windows.first` and
/// presents on the top of that window's root. So the coordinator under test has to be inside
/// exactly that window, or the alert goes over some other screen and the scenario is not the
/// one it is meant to be. The scene's own first window is borrowed when it has one (its root
/// is put back on close), and one is made on the scene when it has none.
@MainActor
private final class LeakRig<Root: NavigationCoordinatable> {
    let coordinator: Root
    let window: UIWindow
    let navigation: UINavigationController
    private let borrowedRoot: UIViewController?
    private let ownsWindow: Bool

    init?(_ coordinator: Root) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return nil }
        self.coordinator = coordinator
        navigation = coordinator.navigationController()
        if let existing = scene.windows.first {
            window = existing
            ownsWindow = false
            borrowedRoot = existing.rootViewController
        } else {
            let made = UIWindow(windowScene: scene)
            made.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window = made
            ownsWindow = true
            borrowedRoot = nil
        }
        window.rootViewController = navigation
        if ownsWindow { window.makeKeyAndVisible() }
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()
    }

    func close() {
        if ownsWindow {
            window.isHidden = true
            window.rootViewController = nil
        } else {
            window.rootViewController = borrowedRoot
        }
    }
}

// MARK: - Tests

@MainActor
final class Q16MiscHoleTests: XCTestCase {

    private var misuse: [String] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?
    private var closers: [() -> Void] = []
    /// Objects a test keeps alive on purpose, released at tear down.
    private var retained: [AnyObject] = []

    override func setUp() {
        super.setUp()
        misuse = []
        retained = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        // `assertionFailure` ends the process, so DEBUG's half of a report is dropped here and
        // the report itself is read from the observer, which is told of every report once.
        PresentationMisuse.assertHandler = { _ in }
        PresentationMisuse.observer = { [unowned self] message in self.misuse.append(message) }
    }

    override func tearDown() {
        closers.forEach { $0() }
        closers = []
        retained = []
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Pumps the run loop until `condition` holds, then stops.
    private func settle(until condition: () -> Bool, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func makeRig<Root: NavigationCoordinatable>(_ coordinator: Root) -> Rig<Root> {
        let rig = Rig(coordinator)
        closers.append { rig.close() }
        settle(until: { rig.navigation.viewControllers.first?.viewIfLoaded?.window != nil })
        return rig
    }

    private func makeTabRig(_ tabs: TapTabs) -> TabRig? {
        guard let rig = TabRig(tabs) else { return nil }
        closers.append { rig.close() }
        settle(until: { rig.tabBarController.viewIfLoaded?.window != nil })
        return rig
    }

    private func makeLeakRig<Root: NavigationCoordinatable>(_ coordinator: Root) -> LeakRig<Root>? {
        guard let rig = LeakRig(coordinator) else { return nil }
        closers.append { rig.close() }
        settle(until: { rig.navigation.viewControllers.first?.viewIfLoaded?.window != nil })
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
        "[" + navigation.viewControllers.map { $0.title ?? String(describing: type(of: $0)) }.joined(separator: ", ") + "]"
    }

    private func finish(_ log: EventLog) {
        log.dump()
        for report in misuse {
            print("Q1_MISUSE|\(log.label)|\(report.replacingOccurrences(of: "\n", with: " "))")
        }
    }

    /// Lets a duplicate show itself: a notification that runs twice does so shortly after the first.
    private func quietPeriod() {
        settle(until: { false }, timeout: 0.5)
    }

    private func topmostPresented(from controller: UIViewController) -> UIViewController {
        var top = controller
        while let presented = top.presentedViewController { top = presented }
        return top
    }

    // MARK: - 1. A root that needs an input is chosen without one

    /// Run on its own: today this traps on `() as! Input`, which no assertion can survive, so a
    /// run of the whole suite would end here. After the fix the call is reported and ignored.
    func testCrash_rootWithoutItsRequiredInput_isReportedAndIgnored() {
        let log = EventLog("1.rootWithoutRequiredInput")
        defer { finish(log) }
        let shell = InputRootShell()
        let rig = makeRig(shell)
        let navigation = rig.navigation
        guard setup(shell.hasRoot(\.main), "`main` is the root before the switch") else { return }
        let before = navigation.viewControllers.first
        guard setup(before != nil, "the root is on screen before the switch") else { return }

        // `needsInput` takes a String; this call gives it none. It compiles.
        log.add("root.call")
        shell.root(\.needsInput)
        log.add("root.returned")
        settle(until: { !self.misuse.isEmpty }, timeout: 1)
        quietPeriod()

        contract(shell.hasRoot(\.main),
                 "the call without the input leaves the current root in place")
        contract(!shell.hasRoot(\.needsInput),
                 "the root that needs an input is not chosen without one")
        contract(shell.needsInputBuilds.isEmpty,
                 "the root's builder was not run with an input nobody gave (ran with \(shell.needsInputBuilds))")
        contract(navigation.viewControllers.first === before && navigation.viewControllers.count == 1,
                 "what is on screen did not change (stack: \(titles(navigation)))")
        contract(!misuse.isEmpty,
                 "the call is reported as a misuse, not swallowed silently")

        // The app is still usable: the same root, given its input, is chosen.
        shell.root(\.needsInput, "token")
        settle(until: { shell.hasRoot(\.needsInput) })
        log.add("root.withInput.returned")
        contract(shell.hasRoot(\.needsInput) && shell.needsInputBuilds == ["token"],
                 "after the ignored call, the root can still be chosen with its input (builds: \(shell.needsInputBuilds))")
    }

    // MARK: - 2. A tab chosen from code is not a re-tap

    func testSelectTabOnTheActiveTab_isNotAnnouncedAsARepeatTap() {
        let log = EventLog("2a.selectTabOnActiveTab")
        defer { finish(log) }
        let tabs = TapTabs()
        guard let rig = makeTabRig(tabs) else {
            setup(false, "the tab coordinator hosts a UITabBarController")
            return
        }
        guard setup(rig.tabBarController.selectedIndex == 0 && tabs.child.activeTab == 0,
                    "the first tab is showing (selected \(rig.tabBarController.selectedIndex), active \(tabs.child.activeTab))")
        else { return }

        log.add("selectTab(0).call")
        tabs.selectTab(0)
        log.add("selectTab(0).returned")
        quietPeriod()
        log.add("taps=\(tabs.taps)")

        contract(tabs.repeatTaps.isEmpty,
                 "choosing the tab that is already showing, from code, is not reported to onTapped as the user tapping it again (taps: \(tabs.taps))")
        contract(rig.tabBarController.selectedIndex == 0 && tabs.child.activeTab == 0,
                 "the same tab is still showing (selected \(rig.tabBarController.selectedIndex), active \(tabs.child.activeTab))")
    }

    func testFocusFirstOnTheActiveTab_isNotAnnouncedAsARepeatTap() {
        let log = EventLog("2b.focusFirstOnActiveTab")
        defer { finish(log) }
        let tabs = TapTabs()
        guard let rig = makeTabRig(tabs) else {
            setup(false, "the tab coordinator hosts a UITabBarController")
            return
        }
        guard setup(rig.tabBarController.selectedIndex == 0 && tabs.child.activeTab == 0,
                    "the first tab is showing (selected \(rig.tabBarController.selectedIndex), active \(tabs.child.activeTab))")
        else { return }

        log.add("focusFirst(first).call")
        tabs.focusFirst(\.first)
        log.add("focusFirst(first).returned")
        quietPeriod()
        log.add("taps=\(tabs.taps)")

        contract(tabs.repeatTaps.isEmpty,
                 "focusing the tab that is already showing is not reported to onTapped as the user tapping it again (taps: \(tabs.taps))")
        contract(rig.tabBarController.selectedIndex == 0 && tabs.child.activeTab == 0,
                 "the same tab is still showing (selected \(rig.tabBarController.selectedIndex), active \(tabs.child.activeTab))")
    }

    func testCodeSelectionOfAnotherTab_neverProducesARepeatTap() {
        let log = EventLog("2c.codeSelectionNeverRepeats")
        defer { finish(log) }
        let tabs = TapTabs()
        guard let rig = makeTabRig(tabs) else {
            setup(false, "the tab coordinator hosts a UITabBarController")
            return
        }
        guard setup(rig.tabBarController.selectedIndex == 0, "the first tab is showing") else { return }

        // Moves to the second tab and then asks for it again, by both entrances. Whether the move
        // itself is announced is not what is asserted here: only that nothing is a re-tap.
        tabs.selectTab(1)
        log.add("selectTab(1).returned selected=\(rig.tabBarController.selectedIndex)")
        tabs.selectTab(1)
        log.add("selectTab(1).again.returned")
        tabs.focusFirst(\.second)
        log.add("focusFirst(second).returned")
        quietPeriod()
        log.add("taps=\(tabs.taps)")

        guard setup(rig.tabBarController.selectedIndex == 1 && tabs.child.activeTab == 1,
                    "the second tab is showing (selected \(rig.tabBarController.selectedIndex), active \(tabs.child.activeTab))")
        else { return }
        contract(tabs.repeatTaps.isEmpty,
                 "nothing chosen from code is announced as a re-tap (taps: \(tabs.taps))")
    }

    /// The other half of the same promise: what the user does is still announced.
    func testUserRetap_isStillAnnouncedAsARepeatTap_evenAfterTheTabWasChosenFromCode() {
        let log = EventLog("2d.userRetapStillAnnounced")
        defer { finish(log) }
        let tabs = TapTabs()
        guard let rig = makeTabRig(tabs) else {
            setup(false, "the tab coordinator hosts a UITabBarController")
            return
        }
        guard setup(rig.tabBarController.selectedIndex == 0, "the first tab is showing") else { return }

        // From code, the second tab comes up. Then the user taps it: that is a tap on the tab
        // they are on, however it got there.
        tabs.selectTab(1)
        guard setup(rig.tabBarController.selectedIndex == 1 && tabs.child.activeTab == 1,
                    "the second tab is showing after the code selection") else { return }
        let tapsBeforeUser = tabs.taps
        log.add("userTaps(1).call tapsBefore=\(tapsBeforeUser)")
        rig.userTaps(1)
        log.add("userTaps(1).returned")
        quietPeriod()
        log.add("taps=\(tabs.taps)")

        let sinceUser = Array(tabs.taps.dropFirst(tapsBeforeUser.count))
        contract(sinceUser == ["second/repeat"],
                 "the user tapping the tab they are on is announced once, as a re-tap (announced since: \(sinceUser))")

        // And a user move to the other tab, then back to a re-tap there.
        rig.userTaps(0)
        let afterSwitch = tabs.taps.count
        rig.userTaps(0)
        let sinceSwitch = Array(tabs.taps.dropFirst(afterSwitch))
        quietPeriod()
        log.add("taps=\(tabs.taps)")
        contract(sinceSwitch == ["first/repeat"],
                 "a second user tap on the same tab is a re-tap (announced since: \(sinceSwitch))")
    }

    // MARK: - 3. The leak detector's alert is not the base of the next route

    /// Puts the DEBUG leak alert on screen. The detector reports a coordinator that is still alive
    /// two seconds after it was tracked, so one is kept alive on purpose.
    private func raiseLeakAlert<Root: NavigationCoordinatable>(
        over rig: LeakRig<Root>, log: EventLog
    ) -> UIAlertController? {
        let leaker = ShellCoordinator("leaker")
        retained.append(leaker)
        leaker.trackForMemoryLeak()
        log.add("leak.tracked")
        settle(until: { self.topmostPresented(from: rig.navigation) is UIAlertController }, timeout: 5)
        guard let alert = topmostPresented(from: rig.navigation) as? UIAlertController else { return nil }
        settle(until: { alert.viewIfLoaded?.window != nil && !alert.isBeingPresented })
        log.add("alert.visible")
        return alert
    }

    func testPushWhileTheLeakAlertIsUp_landsOnTheAppsNavigationStack() {
        let log = EventLog("3a.pushOverLeakAlert")
        defer { finish(log) }
        let shell = ShellCoordinator("shell")
        guard let rig = makeLeakRig(shell) else {
            setup(false, "the app has a window scene to put the coordinator in")
            return
        }
        let navigation = rig.navigation
        guard setup(navigation.viewControllers.count == 1, "the shell is the only screen: \(titles(navigation))") else { return }
        guard let alert = raiseLeakAlert(over: rig, log: log) else {
            setup(false, "the leak alert came up over the coordinator's navigation controller "
                  + "(DEBUG build; the scene's first window is the one that holds it). "
                  + "Presented on top: \(String(describing: type(of: topmostPresented(from: navigation))))")
            return
        }
        guard setup(alert.presentingViewController != nil, "the alert is presented") else { return }

        let next = RecordingScreen("next", log: log)
        shell.route(.push, to: next, id: "next", onDismiss: { log.add("next.onDismiss") })
        log.add("route.returned")
        settle(until: { navigation.viewControllers.contains { $0 === next } || !self.misuse.isEmpty }, timeout: 3)
        settle(until: { navigation.transitionCoordinator == nil })
        quietPeriod()
        log.add("stack=\(titles(navigation))")

        contract(navigation.viewControllers.contains { $0 === next },
                 "the next route is pushed onto the app's navigation stack although the alert is up (stack: \(titles(navigation)))")
        contract(misuse.isEmpty,
                 "the route is not reported as failing to find somewhere to go: \(misuse.map { $0.replacingOccurrences(of: "\n", with: " ") })")
        contract(log.count("next.onDismiss") == 0,
                 "the screen was not removed again (onDismiss ran \(log.count("next.onDismiss")) times)")
    }

    func testModalWhileTheLeakAlertIsUp_isNotPresentedByTheAlert() {
        let log = EventLog("3b.modalOverLeakAlert")
        defer { finish(log) }
        let shell = ShellCoordinator("shell")
        guard let rig = makeLeakRig(shell) else {
            setup(false, "the app has a window scene to put the coordinator in")
            return
        }
        let navigation = rig.navigation
        guard let alert = raiseLeakAlert(over: rig, log: log) else {
            setup(false, "the leak alert came up over the coordinator's navigation controller "
                  + "(DEBUG build; the scene's first window is the one that holds it). "
                  + "Presented on top: \(String(describing: type(of: topmostPresented(from: navigation))))")
            return
        }

        let next = RecordingScreen("next", log: log)
        shell.route(.modal, to: next, id: "next", onDismiss: { log.add("next.onDismiss") })
        log.add("route.returned")
        settle(until: { next.presentingViewController != nil && next.viewIfLoaded?.window != nil && !next.isBeingPresented }, timeout: 3)
        quietPeriod()
        let presenter = next.presentingViewController
        log.add("presenter=\(presenter.map { String(describing: type(of: $0)) } ?? "nil")")

        contract(presenter != nil && next.viewIfLoaded?.window != nil,
                 "the next route's screen came up (presented by \(presenter.map { String(describing: type(of: $0)) } ?? "nobody"))")
        contract(!(presenter is UIAlertController) && presenter !== alert,
                 "the next route is opened over the app's screens, not presented by the alert (presented by \(presenter.map { String(describing: type(of: $0)) } ?? "nobody"))")
        contract(misuse.isEmpty,
                 "nothing was reported as a misuse: \(misuse.map { $0.replacingOccurrences(of: "\n", with: " ") })")
    }
}
