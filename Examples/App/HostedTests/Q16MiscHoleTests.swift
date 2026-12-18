//
//  Q16MiscHoleTests.swift
//  StinsenHostedTests
//
//  Q1.6a-g3. Hole candidates that change what an app sees if they are fixed after the tag. Each
//  test says what an app should be able to rely on once the hole is closed, and is not softened
//  to match the code as it is. Whether it is red or green on the code as it is, is for the
//  Q1.6b run to say.
//
//    1. (Removed in Q3.) A root that needs an input chosen without one, `root(\.needsInput)`, used
//       to compile and then trap. The overload that allowed it is gone, so the call no longer
//       compiles and there is nothing left to test at run time.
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
//  - Waits end on their event (`awaitCallback`, `awaitArrival`, `awaitHostIdle`, `awaitObserved`) with a
//    ceiling. Something that never comes shows up as a failed assertion at the ceiling; the ceiling is not
//    lengthened. "Nothing more happens" is read after a route sent to the host has arrived
//    (`awaitSentinel`), or, where no route can be sent, over a window (`awaitNothingMoreObserved`).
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

    /// A route sent to the host after everything under test, and awaited. Whatever was still going to
    /// happen before it has happened by the time it has arrived, so a count read after it is final.
    func awaitSentinel<Root: NavigationCoordinatable>(_ coordinator: Root, _ presentation: AnyPresentationType, _ what: String,
                                                      file: StaticString = #filePath, line: UInt = #line) {
        let sentinel = UIViewController()
        coordinator.route(presentation, to: sentinel)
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

/// The window the coordinator under test of test 3 is put in.
///
/// `CoordinatorMemoryLeakDetector` shows its alert in a window of its own, above the app's windows
/// and not key, so where the coordinator sits does not decide where the alert goes. The scene's own
/// first window is still borrowed when it has one (its root is put back on close), so that the
/// coordinator is on the app's own screens as it is in the app, and one is made on the scene when
/// it has none. The alert is looked for in the scene's other windows.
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
        removeLeakAlertWindows()
        retained = []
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

    private func makeTabRig(_ tabs: TapTabs) -> TabRig? {
        guard let rig = TabRig(tabs) else { return nil }
        closers.append { rig.close() }
        // A tab coordinator has no host to ask; the view reaching the window is only seen by UIKit.
        awaitObserved("the tab bar controller is in the window", timeout: 3) { rig.tabBarController.viewIfLoaded?.window != nil }
        return rig
    }

    private func makeLeakRig<Root: NavigationCoordinatable>(_ coordinator: Root) -> LeakRig<Root>? {
        guard let rig = LeakRig(coordinator) else { return nil }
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
        "[" + navigation.viewControllers.map { $0.title ?? String(describing: type(of: $0)) }.joined(separator: ", ") + "]"
    }

    private func finish(_ log: EventLog) {
        log.dump()
        for report in misuse {
            print("Q1_MISUSE|\(log.label)|\(report.replacingOccurrences(of: "\n", with: " "))")
        }
    }

    private func topmostPresented(from controller: UIViewController) -> UIViewController {
        var top = controller
        while let presented = top.presentedViewController { top = presented }
        return top
    }

    /// The leak detector's window: the alert on top of the chain of a window of the scene other than `app`.
    private func leakAlertWindow(besides app: UIWindow) -> (window: UIWindow, alert: UIAlertController)? {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where window !== app {
                if let root = window.rootViewController, let alert = topmostPresented(from: root) as? UIAlertController {
                    return (window, alert)
                }
            }
        }
        return nil
    }

    /// The detector keeps its window for the next alert; none is left showing, or holding an alert, for the next test.
    private func removeLeakAlertWindows() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where window.windowLevel == .alert + 1 {
                window.rootViewController?.presentedViewController?.dismiss(animated: false)
                window.isHidden = true
            }
        }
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
        // A tab coordinator takes no route to send as a sentinel, so the repeat tap is watched for over a window.
        awaitNothingMoreObserved("onTapped announces a repeat tap", happened: { !tabs.repeatTaps.isEmpty })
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
        XCTAssertNoThrow(try tabs.focusFirst(\.first))
        log.add("focusFirst(first).returned")
        // A tab coordinator takes no route to send as a sentinel, so the repeat tap is watched for over a window.
        awaitNothingMoreObserved("onTapped announces a repeat tap", happened: { !tabs.repeatTaps.isEmpty })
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
        XCTAssertNoThrow(try tabs.focusFirst(\.second))
        log.add("focusFirst(second).returned")
        // A tab coordinator takes no route to send as a sentinel, so the repeat tap is watched for over a window.
        awaitNothingMoreObserved("onTapped announces a repeat tap", happened: { !tabs.repeatTaps.isEmpty })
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
        awaitObserved("the user's tap is announced", timeout: 3) { tabs.taps.count > tapsBeforeUser.count }
        // A tab coordinator takes no route to send as a sentinel, so a second announcement is watched for over a window.
        awaitNothingMoreObserved("the user's tap is announced a second time",
                                 happened: { tabs.taps.count - tapsBeforeUser.count > 1 })
        log.add("taps=\(tabs.taps)")

        let sinceUser = Array(tabs.taps.dropFirst(tapsBeforeUser.count))
        contract(sinceUser == ["second/repeat"],
                 "the user tapping the tab they are on is announced once, as a re-tap (announced since: \(sinceUser))")

        // And a user move to the other tab, then back to a re-tap there.
        rig.userTaps(0)
        let afterSwitch = tabs.taps.count
        rig.userTaps(0)
        awaitObserved("the second user tap is announced", timeout: 3) { tabs.taps.count > afterSwitch }
        // A tab coordinator takes no route to send as a sentinel, so a second announcement is watched for over a window.
        awaitNothingMoreObserved("the second user tap is announced a second time",
                                 happened: { tabs.taps.count - afterSwitch > 1 })
        let sinceSwitch = Array(tabs.taps.dropFirst(afterSwitch))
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
        // The detector presents it on a timer of its own (about 2.5 s), with no signal to hook, in a window of its own.
        awaitObserved("the leak alert is presented in a window other than the app's", timeout: 5) {
            self.leakAlertWindow(besides: rig.window) != nil
        }
        guard let alert = leakAlertWindow(besides: rig.window)?.alert else { return nil }
        guard setup(!(topmostPresented(from: rig.navigation) is UIAlertController),
                    "the alert is not in the app's own presentation chain (presented on top of the app's navigation controller: "
                    + "\(String(describing: type(of: topmostPresented(from: rig.navigation)))))") else { return nil }
        awaitObserved("the alert is in the window and no longer being presented", timeout: 3) { alert.viewIfLoaded?.window != nil && !alert.isBeingPresented }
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
            setup(false, "the leak alert came up in a window of its own, apart from the coordinator's navigation controller "
                  + "(DEBUG build). Presented on top of the navigation controller: "
                  + "\(String(describing: type(of: topmostPresented(from: navigation))))")
            return
        }
        guard setup(alert.presentingViewController != nil, "the alert is presented") else { return }

        let next = RecordingScreen("next", log: log)
        shell.route(.push, to: next, id: "next", onDismiss: { log.add("next.onDismiss") })
        log.add("route.returned")
        awaitScreenArrival(next, on: shell.host, "the next route is on the navigation stack", timeout: 3)
        awaitHostIdle(of: [shell.host], "the push is over", until: { navigation.transitionCoordinator == nil }, timeout: 3)
        // A push sent after it and awaited: whatever was going to remove it again, or report a failure, has.
        awaitSentinel(shell, .push, "a push sent after the next route")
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
            setup(false, "the leak alert came up in a window of its own, apart from the coordinator's navigation controller "
                  + "(DEBUG build). Presented on top of the navigation controller: "
                  + "\(String(describing: type(of: topmostPresented(from: navigation))))")
            return
        }

        let next = RecordingScreen("next", log: log)
        shell.route(.modal, to: next, id: "next", onDismiss: { log.add("next.onDismiss") })
        log.add("route.returned")
        awaitScreenArrival(next, on: shell.host, "the next route is presented", timeout: 3)
        // A modal sent now would be presented over `next` and take its view out of the window the contract reads,
        // so what is watched for is `next` changing presenter or leaving the window, over a window of time.
        let presentedBy = next.presentingViewController
        awaitNothingMoreObserved("the next route's screen changed presenter or left the window", happened: {
            next.presentingViewController !== presentedBy || next.viewIfLoaded?.window == nil || !self.misuse.isEmpty
        })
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

// MARK: - Q4. The DEBUG leak check on every way a coordinator is closed
//
//  Whichever way a coordinator leaves Stinsen's hands — `dismissCoordinator`, `popLast`, `popToRoot`, the
//  back button, the back swipe, a modal taken down from UIKit, a root switch, a root switched inside a tab —
//  one that is still in memory two seconds later is reported once, and one that is gone is not.
//
//  Every test closes two coordinators by the same path: `Q4HeldChild`, which the test keeps a strong
//  reference to (or, for a root, the coordinator that owns it does), and `Q4FreedChild`, which nothing but
//  Stinsen holds. The detector's own record of what it found (`reports`) is what is read: one report for the
//  held one, with the reason, the parent and the route as the console line says them, and none for the
//  freed one. The wait is the detector's own signal that a check has run to its end (`checkDidFinish`), not
//  a time: the two seconds are the detector's, and a test that closes two coordinators pays them once.
//
//  What cannot be done from a test, and what is done instead
//  - The back swipe is a touch on the screen edge, and a sheet is dragged down by one. Neither can be made
//    from code. The swipe is an interactive pop made with UIKit's own machinery (`UIPercentDrivenInteractiveTransition`
//    handed back by the navigation delegate, as `R1InteractiveTransitionTests` does), which gives UIKit the same
//    interactive `transitionCoordinator` the gesture would. The sheet is taken down from UIKit's side through the
//    screen's `presentationController`, not through anything Stinsen offers; what Stinsen hears of it is the
//    screen's disappearance, as it would of a drag.
//  - A tab coordinator has no call that replaces the coordinator a tab shows (tabs are only ever added), so the
//    "tab" test is the one replacement that exists in a tab: the tab's own coordinator switches its root.

#if DEBUG

/// A coordinator the tests keep alive after it was closed.
@MainActor
private final class Q4HeldChild: NavigationCoordinatable {
    let stack = CoordinatorStack<Q4HeldChild>(initial: \.main)

    @Root var main = makeMain

    func makeMain() -> some View { Text("held") }
}

/// A coordinator nothing keeps: it is gone once it is closed.
@MainActor
private final class Q4FreedChild: NavigationCoordinatable {
    let stack = CoordinatorStack<Q4FreedChild>(initial: \.main)

    @Root var main = makeMain

    func makeMain() -> some View { Text("freed") }
}

/// The coordinator that opens the two children.
@MainActor
private final class Q4Parent: NavigationCoordinatable {
    let stack = CoordinatorStack<Q4Parent>(initial: \.main)

    @Root var main = makeMain

    func makeMain() -> some View { Text("parent") }
}

/// A coordinator whose root is switched: from a coordinator nothing keeps, to one it keeps itself (as an app does
/// that stores its flows in properties), to a view.
@MainActor
private final class Q4RootShell: NavigationCoordinatable {
    let stack = CoordinatorStack<Q4RootShell>(initial: \.freed)

    @Root var freed = makeFreed
    @Root var held = makeHeld
    @Root var incoming = makeIncoming

    private(set) var keptRoot: Q4HeldChild?

    func makeFreed() -> Q4FreedChild { Q4FreedChild() }

    func makeHeld() -> Q4HeldChild {
        let child = Q4HeldChild()
        keptRoot = child
        return child
    }

    func makeIncoming() -> some View { Text("incoming") }
}

/// A flow that has screens of its own open when its root is switched away.
@MainActor
private final class Q4Flow: NavigationCoordinatable {
    let stack = CoordinatorStack<Q4Flow>(initial: \.main)

    @Root var main = makeMain

    func makeMain() -> some View { Text("flow") }
}

/// Its root is a `Q4Flow`, held weakly so that the shell does not keep it alive.
@MainActor
private final class Q4ChainShell: NavigationCoordinatable {
    let stack = CoordinatorStack<Q4ChainShell>(initial: \.flow)

    @Root var flow = makeFlow
    @Root var incoming = makeIncoming

    private(set) weak var flowChild: Q4Flow?

    func makeFlow() -> Q4Flow {
        let child = Q4Flow()
        flowChild = child
        return child
    }

    func makeIncoming() -> some View { Text("incoming") }
}

/// A tab coordinator with nothing declared: its tabs are added.
@MainActor
private final class Q4Tabs: TabCoordinatable {
    let child = TabChild(activeTab: 0)
}

/// A coordinator whose root is a tab coordinator with two coordinator tabs: one the shell keeps, one nothing keeps.
@MainActor
private final class Q4TabbedShell: NavigationCoordinatable {
    let stack = CoordinatorStack<Q4TabbedShell>(initial: \.tabs)

    @Root var tabs = makeTabs
    @Root var incoming = makeIncoming

    private(set) var keptTab: Q4HeldChild?

    func makeTabs() -> Q4Tabs {
        let tabs = Q4Tabs()
        let kept = Q4HeldChild()
        keptTab = kept
        tabs.addTab(kept, tabItem: { _ in Text("held") }, tabBarItem: { UITabBarItem(title: "held", image: nil, tag: 0) })
        tabs.addTab(Q4FreedChild(), tabItem: { _ in Text("freed") }, tabBarItem: { UITabBarItem(title: "freed", image: nil, tag: 1) })
        return tabs
    }

    func makeIncoming() -> some View { Text("incoming") }
}

/// What a back swipe asks of UIKit: an interactive pop that the test drives to its end.
@MainActor
private final class Q4InteractivePop: NSObject, UINavigationControllerDelegate, UIViewControllerAnimatedTransitioning {
    let interaction = UIPercentDrivenInteractiveTransition()

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0.3 }

    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        guard let from = transitionContext.view(forKey: .from) else {
            transitionContext.completeTransition(false)
            return
        }
        if let to = transitionContext.view(forKey: .to), to.superview !== container {
            container.insertSubview(to, belowSubview: from)
        }
        let start = from.frame
        UIView.animate(withDuration: transitionDuration(using: transitionContext), animations: {
            from.frame.origin.x = start.width
        }, completion: { _ in
            let cancelled = transitionContext.transitionWasCancelled
            if cancelled { from.frame = start }
            transitionContext.completeTransition(!cancelled)
        })
    }

    func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        operation == .pop ? self : nil
    }

    func navigationController(
        _ navigationController: UINavigationController,
        interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning
    ) -> (any UIViewControllerInteractiveTransitioning)? {
        animationController === self ? interaction : nil
    }
}

/// The parent in a window, with the two children open under it. `freed` is the one nothing keeps.
@MainActor
private final class Q4Scene {
    let parent: Q4Parent
    let rig: Rig<Q4Parent>
    let held: Q4HeldChild
    weak var freed: Q4FreedChild?

    init(parent: Q4Parent, rig: Rig<Q4Parent>, held: Q4HeldChild) {
        self.parent = parent
        self.rig = rig
        self.held = held
    }

    var navigation: UINavigationController { rig.navigation }

    /// The screen the parent's record for `child` put on screen.
    func screen(of child: AnyObject) -> UIViewController? {
        parent.host.records.last { $0.childObject === child }?.viewController
    }
}

@MainActor
final class Q4LeakCheckTests: XCTestCase {

    private let detector = CoordinatorMemoryLeakDetector.shared
    private var closers: [() -> Void] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?

    private let held = "Q4HeldChild"
    private let freed = "Q4FreedChild"

    override func setUp() {
        super.setUp()
        // Other tests' coordinators do not count here, and no alert comes up unless the test asks for it.
        detector.resetForTesting()
        CoordinatorMemoryLeakDetector.showsAlert = false
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        PresentationMisuse.assertHandler = { _ in }
        PresentationMisuse.observer = { _ in }
    }

    override func tearDown() {
        closers.reversed().forEach { $0() }
        closers = []
        // Takes the alert window with it, so no alert is left over for the next test.
        detector.resetForTesting()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // MARK: - The eight ways to close

    func testDismissCoordinator_isChecked() {
        guard let scene = makeScene(.push, order: [.freed, .held]) else { return }
        awaitChecks("both coordinators closed by dismissCoordinator are checked", of: [held, freed], count: 2) {
            scene.held.dismissCoordinator()
            awaitAtRest(scene, depth: 1, "the held coordinator's screen is gone")
            scene.freed?.dismissCoordinator()
        }
        assertOnlyHeldReported(reason: "popped", route: "named(held)")
    }

    func testPopLast_isChecked() {
        guard let scene = makeScene(.push, order: [.freed, .held]) else { return }
        awaitChecks("both coordinators closed by popLast are checked", of: [held, freed], count: 2) {
            scene.parent.popLast()
            awaitAtRest(scene, depth: 1, "the held coordinator's screen is gone")
            scene.parent.popLast()
        }
        assertOnlyHeldReported(reason: "popped", route: "named(held)")
    }

    /// The held one is under the freed one, so it was already covered when it was closed: UIKit has nothing more to
    /// say of it, which is `.detached` everywhere else in Stinsen too.
    func testPopToRoot_isChecked() {
        guard let scene = makeScene(.push, order: [.held, .freed]) else { return }
        awaitChecks("both coordinators closed by popToRoot are checked", of: [held, freed], count: 2) {
            scene.parent.popToRoot()
        }
        assertOnlyHeldReported(reason: "detached", route: "named(held)")
    }

    func testBackButton_isChecked() {
        guard let scene = makeScene(.push, order: [.freed, .held]) else { return }
        // The back button is `popViewController` called by UIKit, with nothing of Stinsen's in the call.
        awaitChecks("both coordinators closed by the back button are checked", of: [held, freed], count: 2) {
            scene.navigation.popViewController(animated: true)
            awaitAtRest(scene, depth: 1, "the held coordinator's screen is gone")
            scene.navigation.popViewController(animated: true)
        }
        assertOnlyHeldReported(reason: "popped", route: "named(held)")
    }

    func testBackSwipe_isChecked() {
        guard let scene = makeScene(.push, order: [.freed, .held]) else { return }
        awaitChecks("both coordinators closed by a back swipe are checked", of: [held, freed], count: 2) {
            swipeBack(scene, toDepth: 1)
            swipeBack(scene, toDepth: 0)
        }
        assertOnlyHeldReported(reason: "popped", route: "named(held)")
    }

    func testModalDismissedFromUIKit_isChecked() {
        guard let scene = makeScene(.modal, order: [.freed, .held]) else { return }
        awaitChecks("both coordinators whose modals UIKit took down are checked", of: [held, freed], count: 2) {
            dismissFromUIKit(scene.screen(of: scene.held))
            awaitAtRest(scene, depth: 1, "the held coordinator's modal is gone")
            dismissFromUIKit(scene.freed.flatMap { scene.screen(of: $0) })
        }
        assertOnlyHeldReported(reason: "dismissed", route: "named(held)")
    }

    func testRootSwitch_isChecked() {
        let shell = Q4RootShell()
        guard makeRig(shell) != nil else { return }
        awaitChecks("the roots that were switched away from are checked", of: [held, freed], count: 2) {
            shell.root(\.held)
            shell.root(\.incoming)
        }
        assertOnlyHeldReported(reason: "replaced", parent: "Q4RootShell", route: "held")
    }

    func testRootSwitchInATab_isChecked() {
        let shell = Q4RootShell()
        let tabs = Q4Tabs()
        // In a pool of its own, as `makeRig` is: building the tab bar shows the first root, and what that
        // autoreleases would otherwise hold it to the end of the test method.
        let isUp: Bool = autoreleasepool {
            tabs.addTab(shell, tabItem: { _ in Text("shell") }, tabBarItem: { UITabBarItem(title: "shell", image: nil, tag: 0) })
            guard let bar = tabs.viewController() as? UITabBarController else {
                XCTFail("[setup] the tab coordinator hosts a UITabBarController")
                return false
            }
            let window = AppHostWindow.make()
            window.rootViewController = bar
            window.makeKeyAndVisible()
            bar.loadViewIfNeeded()
            window.layoutIfNeeded()
            closers.append { window.isHidden = true; window.rootViewController = nil }
            return awaitObserved("the tab bar controller is in the window", timeout: 3) { bar.viewIfLoaded?.window != nil }
        }
        guard isUp else { return }

        awaitChecks("the roots a tab's coordinator switched away from are checked", of: [held, freed], count: 2) {
            shell.root(\.held)
            shell.root(\.incoming)
        }
        assertOnlyHeldReported(reason: "replaced", parent: "Q4RootShell", route: "held")
        XCTAssertNotNil(shell.keptRoot, "[setup] the shell kept the root the test expected to be reported")
    }

    /// The root being switched away from is a tab coordinator. Its tabs have no screen record to be reached from, so
    /// they are checked as the root goes: each tab coordinator on its own, for the reason the root was closed (`replaced`),
    /// with the tab coordinator as its parent and the tab's place as its route. The tab coordinator itself is checked too.
    func testRootSwitchAwayFromTabs_checksEveryTab() {
        let shell = Q4TabbedShell()
        guard makeRig(shell) != nil else { return }
        awaitChecks("the tab coordinator and both of its tabs are checked", of: [held, freed, "Q4Tabs"], count: 3) {
            shell.root(\.incoming)
        }
        XCTAssertNotNil(shell.keptTab, "[setup] the shell built the tabs")
        assertOnlyHeldReported(reason: "replaced", parent: "Q4Tabs", route: "tab 0")
        withExtendedLifetime(shell) {}
    }

    /// A tab coordinator shown as a modal, closed by its parent. A tab coordinator has no `dismissCoordinator()` of its
    /// own (only a navigation coordinator does, and a tab's inner coordinator asking its tab coordinator to close it is
    /// reported as misuse and closes nothing), so the close is the call `dismissCoordinator()` makes on a navigation
    /// coordinator: the parent's `dismissChild(coordinator:)`. The tab coordinator is the record's child, so it is
    /// checked by `release`, and its tabs, which have no record, by the rule for what hangs beneath it: the reason
    /// is the modal's (`dismissed`), the parent is the tab coordinator, the route is the tab's place.
    func testModalTabsDismissed_checksEveryTab() {
        let parent = Q4Parent()
        guard let rig = makeRig(parent) else { return }
        let keptTab = Q4HeldChild()
        // Only the record's id is kept, not the record: a record holds its screen, and with it the tab coordinator.
        var recordID: UUID?
        autoreleasepool {
            openModalTabs(on: parent, keeping: keptTab)
            recordID = parent.host.records.last?.id
        }
        guard let recordID,
              awaitArrival(of: recordID, on: parent.host, "the tab coordinator's modal is up", timeout: 3) else {
            XCTFail("[setup] the tab coordinator's modal is up")
            return
        }
        awaitHostIdle(of: [parent.host], "the modal is at rest", until: {
            var top: UIViewController = rig.navigation
            while let presented = top.presentedViewController { top = presented }
            return top.transitionCoordinator == nil
        }, timeout: 3)

        awaitChecks("the tab coordinator and both of its tabs are checked", of: [held, freed, "Q4Tabs"], count: 3) {
            if let tabs = parent.host.records.last?.childObject as? Q4Tabs {
                tabs.parent?.dismissChild(coordinator: tabs, action: nil)
            } else {
                XCTFail("[setup] the parent's last screen is the tab coordinator")
            }
        }
        assertOnlyHeldReported(reason: "dismissed", parent: "Q4Tabs", route: "tab 0")
        withExtendedLifetime(keptTab) {}
    }

    // MARK: - A root switch checks the whole flow that was open under the old root

    /// The old root has two screens of its own open, each a coordinator the test keeps. Each is checked on its own, by
    /// the unwind that closes them, and each reports the flow that opened it. The old root itself is gone, so it is
    /// checked and not reported. Alerts are on, so the two are two alerts: one window, two alerts in its presented chain.
    func testRootSwitch_checksEveryScreenOfTheOldRoot_andTheAlertsStack() {
        CoordinatorMemoryLeakDetector.showsAlert = true
        let shell = Q4ChainShell()
        guard makeRig(shell) != nil, shell.flowChild != nil else {
            XCTFail("[setup] the shell is in a window and has built its root flow")
            return
        }
        let first = Q4HeldChild()
        let second = Q4HeldChild()
        // The flow is the thing under test: no local may hold it, which would be to the end of the test.
        var lastID: UUID?
        autoreleasepool {
            shell.flowChild?.route(.push, to: first, id: "first")
            shell.flowChild?.route(.push, to: second, id: "second")
            lastID = shell.flowChild?.host.records.last?.id
        }
        // The second one's arrival is after the first one's: the host shows them in the order they were asked for.
        guard let lastID, let flowHost = shell.flowChild?.host,
              awaitArrival(of: lastID, on: flowHost, "both screens of the flow are up", timeout: 3) else {
            XCTFail("[setup] both screens of the flow are up")
            return
        }

        let settled = XCTestExpectation(description: "both alerts are presented")
        detector.alertsDidSettle = { settled.fulfill() }
        awaitChecks("the two screens and the flow itself are checked", of: [held, "Q4Flow"], count: 3) {
            shell.root(\.incoming)
        }
        XCTAssertEqual(XCTWaiter().wait(for: [settled], timeout: 5), .completed, "gave up waiting for the alerts to be presented")

        XCTAssertEqual(detector.reports.map(\.coordinatorType), [held, held], "each screen is reported once, and the flow is not")
        XCTAssertEqual(Set(detector.reports.map(\.route)), ["named(first)", "named(second)"])
        XCTAssertEqual(Set(detector.reports.map(\.parentType)), ["Q4Flow"])
        // The one on top is `popped`; the one under it was already covered when the flow was emptied, which is `detached`.
        XCTAssertTrue(Set(detector.reports.map(\.reason)).isSubset(of: ["popped", "detached"]), "\(detector.reports)")
        XCTAssertEqual(detector.alertsOnScreen.count, 2, "one alert for each coordinator still in memory, stacked")
        XCTAssertTrue(detector.alertsOnScreen.allSatisfy { $0.message?.contains(held) == true })

        // The alerts are taken down before the next test.
        detector.resetForTesting()
        XCTAssertTrue(detector.alertsOnScreen.isEmpty, "the alert window is closed")
        withExtendedLifetime((first, second)) {}
    }

    // MARK: - The setting, the line

    func testTheAlertIsOnByDefault() {
        detector.resetForTesting()
        XCTAssertTrue(CoordinatorMemoryLeakDetector.showsAlert)
    }

    /// Off: no alert at all, and the report (what the console line is made of) is the same.
    func testTurningTheAlertOff_leavesTheReportAndRaisesNoAlert() {
        CoordinatorMemoryLeakDetector.showsAlert = false
        XCTAssertFalse(CoordinatorMemoryLeakDetector.showsAlert)
        guard let scene = makeScene(.push, order: [.held]) else { return }
        awaitChecks("the held coordinator is checked", of: [held], count: 1) {
            scene.parent.popLast()
        }
        XCTAssertEqual(detector.reports.count, 1)
        XCTAssertEqual(
            detector.reports.first?.line,
            "Stinsen: Q4HeldChild is still in memory 2s after it was closed (popped), opened by Q4Parent as named(held)"
        )
        XCTAssertTrue(detector.alertsOnScreen.isEmpty, "no alert is raised when the setting is off")
    }

    // MARK: - Helpers

    private enum Child { case held, freed }

    /// Waits for the checks of `count` closed coordinators of `types` to run to their end. `start` closes them.
    private func awaitChecks(
        _ what: String, of types: [String], count: Int,
        file: StaticString = #filePath, line: UInt = #line,
        start: () -> Void
    ) {
        let expectation = XCTestExpectation(description: what)
        expectation.expectedFulfillmentCount = count
        expectation.assertForOverFulfill = false
        detector.checkDidFinish = { type, _ in
            if types.contains(type) { expectation.fulfill() }
        }
        // What UIKit hands back from the calls that close the screens (a popped view controller, the array of them) is
        // autoreleased, and a test method drains its pool only when it returns, which is after the two seconds. An app
        // drains one on every run loop turn. The close runs in a pool of its own so that the release is the app's.
        autoreleasepool { start() }
        let result = XCTWaiter().wait(for: [expectation], timeout: 8)
        detector.checkDidFinish = nil
        if result != .completed {
            XCTFail("gave up after the 8 s ceiling waiting for: \(what)", file: file, line: line)
        }
    }

    private func reports(of type: String) -> [CoordinatorMemoryLeakDetector.Report] {
        detector.reports.filter { $0.coordinatorType == type }
    }

    /// The held coordinator is reported once, in the words of the console line; the one that was freed is not.
    private func assertOnlyHeldReported(
        reason: String, parent: String = "Q4Parent", route: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let found = reports(of: held)
        XCTAssertEqual(found.count, 1, "the coordinator that stayed in memory is reported once: \(detector.reports)", file: file, line: line)
        if let report = found.first {
            XCTAssertEqual(report.reason, reason, file: file, line: line)
            XCTAssertEqual(report.parentType, parent, file: file, line: line)
            if route.hasPrefix("named(") || route.hasPrefix("tab ") || route == "root" {
                XCTAssertEqual(report.route, route, file: file, line: line)
            } else {
                // A declared route is printed as its key path.
                XCTAssertTrue(report.route.hasPrefix("declared(") && report.route.contains(route), "route: \(report.route)", file: file, line: line)
            }
            XCTAssertEqual(
                report.line,
                "Stinsen: \(held) is still in memory 2s after it was closed (\(reason)), opened by \(parent) as \(report.route)",
                file: file, line: line
            )
        }
        XCTAssertEqual(reports(of: freed).count, 0, "a coordinator that was released is not reported: \(detector.reports)", file: file, line: line)
        XCTAssertEqual(detector.reports.count, found.count, "nothing else is reported: \(detector.reports)", file: file, line: line)
    }

    /// In a pool of its own, for the reason given in `awaitChecks`: what the setup autoreleases is let go before the check.
    private func makeRig<Root: NavigationCoordinatable>(_ coordinator: Root) -> Rig<Root>? {
        autoreleasepool {
            let rig = Rig(coordinator)
            closers.append { rig.close() }
            guard awaitHostIdle(of: [coordinator.host], "the root screen is in the window",
                                until: { rig.navigation.viewControllers.first?.viewIfLoaded?.window != nil }, timeout: 3) else { return nil }
            return rig
        }
    }

    /// The parent in a window with the two children open, in `order`, the first one first. `.held` is the one the test
    /// keeps; `.freed` is the one nothing but Stinsen holds.
    private func makeScene(_ presentation: AnyPresentationType, order: [Child]) -> Q4Scene? {
        autoreleasepool { makeSceneInPool(presentation, order: order) }
    }

    private func makeSceneInPool(_ presentation: AnyPresentationType, order: [Child]) -> Q4Scene? {
        let parent = Q4Parent()
        guard let rig = makeRig(parent) else { return nil }
        let scene = Q4Scene(parent: parent, rig: rig, held: Q4HeldChild())
        for (index, child) in order.enumerated() {
            switch child {
            case .held:
                parent.route(presentation, to: scene.held, id: "held")
            case .freed:
                let freed = Q4FreedChild()
                scene.freed = freed
                parent.route(presentation, to: freed, id: "freed")
            }
            guard let record = parent.host.records.last else {
                XCTFail("[setup] the route is on the host's books")
                return nil
            }
            guard awaitArrival(of: record.id, on: parent.host, "the \(child) coordinator's screen is up", timeout: 3) else { return nil }
            awaitAtRest(scene, depth: index + 1, "the \(child) coordinator's screen is at rest")
        }
        return scene
    }

    /// Opens a tab coordinator over `parent`'s screen as a modal. Nothing here keeps it: it is held by its record only.
    private func openModalTabs(on parent: Q4Parent, keeping kept: Q4HeldChild) {
        let tabs = Q4Tabs()
        tabs.addTab(kept, tabItem: { _ in Text("held") }, tabBarItem: { UITabBarItem(title: "held", image: nil, tag: 0) })
        tabs.addTab(Q4FreedChild(), tabItem: { _ in Text("freed") }, tabBarItem: { UITabBarItem(title: "freed", image: nil, tag: 1) })
        parent.route(.modal, to: tabs, id: "tabs")
    }

    /// `depth` screens are open under the parent and UIKit is not in the middle of showing or removing one.
    @discardableResult
    private func awaitAtRest(_ scene: Q4Scene, depth: Int, _ what: String) -> Bool {
        awaitHostIdle(of: [scene.parent.host], what, until: {
            var top: UIViewController = scene.navigation
            while let presented = top.presentedViewController { top = presented }
            return scene.parent.host.records.count == depth
                && scene.navigation.transitionCoordinator == nil
                && top.transitionCoordinator == nil
        }, timeout: 3)
    }

    /// A pop UIKit makes interactively, as a swipe from the screen edge does, driven by the test to its end.
    private func swipeBack(_ scene: Q4Scene, toDepth depth: Int) {
        let navigation = scene.navigation
        let saved = navigation.delegate
        let swipe = Q4InteractivePop()
        navigation.delegate = swipe
        defer { navigation.delegate = saved }
        navigation.popViewController(animated: true)
        awaitObserved("the pop's interactive transition has begun", timeout: 3) { navigation.transitionCoordinator?.isInteractive == true }
        swipe.interaction.update(0.3)
        swipe.interaction.finish()
        awaitAtRest(scene, depth: depth, "the swipe has popped the screen")
    }

    /// The sheet taken down by UIKit, from the screen's own `presentationController`.
    private func dismissFromUIKit(_ screen: UIViewController?) {
        guard let screen else {
            XCTFail("[setup] the coordinator has a screen to take down")
            return
        }
        screen.presentationController?.presentingViewController.dismiss(animated: true)
    }
}

#endif
