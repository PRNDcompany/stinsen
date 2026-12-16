//
//  R1CharacterizationTests.swift
//  StinsenHostedTests
//
//  R1.1. A measuring instrument, not a contract. For each way a screen comes or goes it records what
//  the host sees while UIKit is busy and what ends the busy: the table R1.2 (wake-ups instead of
//  polling) is judged against. No assertion says how UIKit or the host ought to behave; the only
//  assertion is that a record came out, so a surprise shows up as a number and never as a red test.
//
//  One line per row, printed as `R1CHAR {json}` (the shape of `REPLAY_EVENT`). Fields:
//    row, op, path, animated, window, origin  which row, and who started it
//      path    library:...   a public entry (route / popLast / popToRoot), or the host call under it
//                            where the public one has no `animated:` (named in the field)
//              uikit         UINavigationController / UIViewController called directly; the host is
//                            bound to the same screens and only observes (a transition nobody told it about)
//      origin  library | foreign   who opened the screens the row then closes (foreign = UIKit directly,
//                            no probe on them; `-` for rows that open something)
//    precondOK         the setup is the one the row names (window rows: host context ready; out-of-window rows: not ready)
//    col1  sameTurnCoordinator / sameTurnCoordinatorOwners
//                            a transitionCoordinator exists right after the call returns, and on which screen
//    col2  stateAtReturn / stateNextTurn
//                            `resolveContext()` right after the call, and one `main.async` later
//    col3  stateTimeline / firstReadyEvent / unlockedBySample / events
//                            changes of `resolveContext()` with their run loop turn (sampled at the end of each turn); every event carries the
//                            `resolveContext()` state it was written in, `firstReadyEvent` is the first one that read ready
//                            (coordinator.completion, present.completion, <screen>.viewDidAppear, window.attached, ...)
//    col4  ctxInCoordinatorCompletion / ctxInPresentCompletion / ctxInLibCompletion
//                            `resolveContext()` read inside those completions (null: there was none)
//
//  R1.7 이후 timeline은 런루프 턴 끝 표본이다(ms가 아님) — R1.1 표(.local/r1/characterization.md)와 직접 비교하지 못한다.
//  (The sample is taken at `.beforeWaiting`; event stamps `ms`, `elapsedMs` and `attachedAtMs` are still wall-clock.)
//
//  Waits are pumps with a deadline and a condition: an observer on the run loop asks at the end of each turn and
//  an `XCTWaiter` ends the wait on that turn or at the deadline; there is no fixed-time wait. An out-of-window row
//  is over when nothing is in flight (`hasActiveTransition`, no coordinator).
//  `transitionTimeoutForTesting` is 1 s, so a stuck record is failed by the host inside the deadline.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

// MARK: - Log

@MainActor
private final class R1Log {
    private var t0 = CACurrentMediaTime()
    private(set) var events: [(ms: Int, turn: Int, name: String, state: String)] = []
    /// Reads `resolveContext()` at the moment an event is written, so an event carries the state
    /// it was seen in and not the state the next turn-end sample happened to find.
    var stateProbe: (() -> String)?
    /// The run loop turn the rig has counted so far, read when an event is written.
    var turnProbe: (() -> Int)?

    func start() {
        t0 = CACurrentMediaTime()
        events = []
    }

    func now() -> Int { Int((CACurrentMediaTime() - t0) * 1000) }

    func add(_ name: String) { events.append((ms: now(), turn: turnProbe?() ?? 0, name: name, state: stateProbe?() ?? "?")) }
}

// MARK: - Fixtures

@MainActor
private final class R1Screen: UIViewController {
    let name: String
    private weak var log: R1Log?

    init(_ name: String, log: R1Log) {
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
        log?.add("\(name).viewDidAppear")
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        log?.add("\(name).viewDidDisappear")
    }
}

/// What the app's own presentation builds from SwiftUI content.
@MainActor
private final class R1Hosting: UIHostingController<AnyView> {
    var tag = "app"
    weak var log: R1Log?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        log?.add("\(tag).viewDidAppear")
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        log?.add("\(tag).viewDidDisappear")
    }
}

@MainActor
private final class R1Coordinator: NavigationCoordinatable {
    let stack = NavigationStack<R1Coordinator>(initial: \.main)
    @Root var main = makeMain

    func makeMain() -> some View { Text("r1") }
}

private struct R1Spec {
    let op: String          // push, pop, popToRoot, presentBuiltIn, presentApp, dismiss
    let path: String        // library | uikit
    let animated: Bool
    let inWindow: Bool
    let origin: String      // library | foreign | -

    var id: String { "\(op)|\(path)|animated=\(animated)|window=\(inWindow)|origin=\(origin)" }
}

@MainActor
private final class R1Rig {
    let log = R1Log()
    let coordinator = R1Coordinator()
    let window = AppHostWindow.make()
    let nav: UINavigationController
    let base: R1Screen

    var host: NavigationHost { coordinator.host }
    var events: [(ms: Int, turn: Int, name: String, state: String)] { log.events }

    var armed = false
    var target: UIViewController?
    var departing: [UIViewController] = []
    var follow: R1Screen?

    var hooked = Set<ObjectIdentifier>()
    var coordinatorOwners: [String] = []
    var timeline: [(turn: Int, state: String)] = []
    /// Run loop turn ends seen by `pump` so far; the unit of `timeline`.
    private(set) var turn = 0
    var nextTurnState: String?
    var ctxInCoordinatorCompletion: [String] = []
    var ctxInPresentCompletion: String?
    var ctxInLibCompletion: String?

    init(attached: Bool) {
        base = R1Screen("base", log: log)
        nav = UINavigationController(rootViewController: base)
        nav.loadViewIfNeeded()
        base.loadViewIfNeeded()
        if attached { attach() }
        log.stateProbe = { [weak self] in self?.host.debugContextState ?? "?" }
        log.turnProbe = { [weak self] in self?.turn ?? 0 }
        host.bind(base: base)
        DeferredMisuseReportLifetime.register(host)
        host.transitionTimeoutForTesting = 1
    }

    func attach() {
        window.rootViewController = nav
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
    }

    func detach() {
        window.rootViewController = nil
    }

    func finish() {
        host.teardown()
        window.rootViewController = nil
        window.isHidden = true
    }

    /// The topmost presented screen above the navigation controller, if any.
    var presentedTop: UIViewController? {
        var current: UIViewController = nav
        while let next = current.presentedViewController { current = next }
        return current === nav ? nil : current
    }

    var coordinatorHolders: [(String, UIViewController?)] {
        [("nav", nav), ("base", base), ("presented", nav.presentedViewController), ("top", nav.topViewController)]
    }

    var anyCoordinator: Bool {
        coordinatorHolders.contains { $0.1?.transitionCoordinator != nil }
    }

    /// Hooks a completion onto every transition coordinator not seen yet; returns who holds the new ones.
    @discardableResult
    func hook() -> [String] {
        var fresh: [String] = []
        for (label, holder) in coordinatorHolders {
            guard let viewController = holder, let transition = viewController.transitionCoordinator else { continue }
            let key = ObjectIdentifier(transition as AnyObject)
            if hooked.contains(key) { continue }
            hooked.insert(key)
            fresh.append(label)
            log.add("coordinator.seen(\(label))")
            _ = transition.animate(alongsideTransition: nil) { [weak self] _ in
                guard let self else { return }
                self.log.add("coordinator.completion(\(label))")
                self.ctxInCoordinatorCompletion.append("\(label):\(self.host.debugContextState)")
            }
        }
        coordinatorOwners.append(contentsOf: fresh)
        return fresh
    }

    func sample() {
        guard armed else { return }
        hook()
        let state = host.debugContextState
        if timeline.last?.state != state { timeline.append((turn: turn, state: state)) }
    }

    /// Waits until `condition` holds or `timeout` runs out (a measurement: running out is not a failure),
    /// sampling at the end of every run loop turn. `XCTWaiter` does the waiting and ends it on the turn the
    /// condition holds.
    func pump(until condition: @escaping () -> Bool, timeout: TimeInterval) {
        sample()
        if condition() { return }
        let expectation = XCTestExpectation(description: "pump")
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, 0
        ) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.turn += 1
                self.sample()
                if condition() { expectation.fulfill() }
            }
        }!
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        _ = XCTWaiter().wait(for: [expectation], timeout: timeout)
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        sample()
    }

    func animatedContext(_ animated: Bool, _ body: () -> Void) {
        host.restorationContext = PresentationContext(animated: animated)
        body()
        host.restorationContext = nil
    }
}

// MARK: - Tests

@MainActor
final class R1CharacterizationTests: XCTestCase {

    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?
    private var misuse: [String] = []

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        misuse = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        // `assertionFailure` ends the process; DEBUG's half of a report goes to a recorder.
        PresentationMisuse.assertHandler = { [unowned self] message in self.misuse.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.misuse.append(message) }
    }

    override func tearDown() {
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // Library paths

    func testR1Char_library_push() {
        runRows(specs(op: "push", path: "library", origins: ["-"]))
    }

    func testR1Char_library_presentBuiltIn() {
        runRows(specs(op: "presentBuiltIn", path: "library", origins: ["-"]))
    }

    func testR1Char_library_presentApp() {
        runRows(specs(op: "presentApp", path: "library", origins: ["-"]))
    }

    func testR1Char_library_pop() {
        runRows(specs(op: "pop", path: "library", origins: ["library", "foreign"]))
    }

    func testR1Char_library_popToRoot() {
        runRows(specs(op: "popToRoot", path: "library", origins: ["library", "foreign"]))
    }

    func testR1Char_library_dismiss() {
        runRows(specs(op: "dismiss", path: "library", origins: ["library", "foreign"]))
    }

    // UIKit called directly, host only watching

    func testR1Char_uikitPure() {
        var rows: [R1Spec] = []
        for op in ["push", "pop", "popToRoot", "presentBuiltIn", "dismiss"] {
            rows += specs(op: op, path: "uikit", origins: [op == "push" || op == "presentBuiltIn" ? "-" : "foreign"])
        }
        runRows(rows)
    }

    // Rows that cannot be measured here

    func testR1Char_notMeasurable() {
        let rows: [(String, String)] = [
            ("pop|interactive-back-swipe",
             "Hosted tests cannot synthesise a touch; the interactive pop (screen-edge pan) is only started by the user."),
            ("dismiss|interactive-sheet-drag",
             "Same: a sheet is dragged down by a touch, and the interactive dismissal cannot be started or cancelled from code."),
            ("any|transition-started-by-another-coordinator-or-SwiftUI",
             "Needs a second live coordinator or a SwiftUI-owned sheet/NavigationStack driven by state. The uikit rows with origin=foreign are the closest stand-in (a transition the host was not told about), not the same thing."),
        ]
        for (row, reason) in rows {
            emit(["row": row, "measurable": false, "reason": reason])
        }
        XCTAssertEqual(rows.count, 3)
    }

    // MARK: - Rows

    private func specs(op: String, path: String, origins: [String]) -> [R1Spec] {
        var result: [R1Spec] = []
        for origin in origins {
            for animated in [true, false] {
                for inWindow in [true, false] {
                    result.append(R1Spec(op: op, path: path, animated: animated, inWindow: inWindow, origin: origin))
                }
            }
        }
        return result
    }

    private func runRows(_ rows: [R1Spec]) {
        var produced = 0
        for spec in rows {
            let result = run(spec)
            emit(result)
            produced += 1
        }
        XCTAssertEqual(produced, rows.count, "a row did not produce a record")
    }

    private func emit(_ fields: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        print("R1CHAR " + String(decoding: data, as: UTF8.self))
        fflush(stdout)
    }

    private func orNull(_ value: Any?) -> Any { value ?? NSNull() }

    // MARK: - One row

    private func prepare(_ spec: R1Spec, _ rig: R1Rig) -> Bool {
        let settled: () -> Bool = { !rig.anyCoordinator && !rig.host.hasActiveTransition }
        switch spec.op {
        case "pop", "popToRoot":
            let count = spec.op == "pop" ? 1 : 2
            for index in 0..<count {
                let screen = R1Screen("s\(index + 1)", log: rig.log)
                if spec.origin == "library" {
                    rig.animatedContext(false) { rig.coordinator.route(.push, to: screen) }
                } else {
                    rig.nav.pushViewController(screen, animated: false)
                }
                rig.pump(until: {
                    rig.nav.topViewController === screen && screen.viewIfLoaded?.window != nil && settled()
                }, timeout: 3)
                guard rig.nav.topViewController === screen else { return false }
                rig.departing.append(screen)
            }
            return true
        case "dismiss":
            let screen = R1Screen("m1", log: rig.log)
            if spec.origin == "library" {
                rig.animatedContext(false) { rig.coordinator.route(.modal, to: screen) }
            } else {
                rig.nav.present(screen, animated: false)
            }
            rig.pump(until: {
                rig.presentedTop === screen && screen.viewIfLoaded?.window != nil && !screen.isBeingPresented && settled()
            }, timeout: 3)
            guard rig.presentedTop === screen else { return false }
            rig.departing = [screen]
            return true
        default:
            return true
        }
    }

    private func isDone(_ spec: R1Spec, _ rig: R1Rig) -> Bool {
        let quiet = !rig.anyCoordinator && !rig.host.hasActiveTransition
        switch spec.op {
        case "push":
            guard let target = rig.target else { return false }
            return rig.nav.topViewController === target && target.viewIfLoaded?.window != nil && quiet
        case "presentBuiltIn", "presentApp":
            guard let target = rig.target else { return false }
            return rig.presentedTop === target && target.viewIfLoaded?.window != nil && !target.isBeingPresented && quiet
        case "pop", "popToRoot", "dismiss":
            let gone: Bool
            if spec.op == "dismiss" {
                gone = rig.presentedTop == nil
            } else {
                gone = rig.departing.allSatisfy { !rig.nav.viewControllers.contains($0) }
            }
            let followUp: Bool
            if spec.path == "uikit" {
                followUp = true
            } else if let follow = rig.follow {
                followUp = rig.nav.topViewController === follow && follow.viewIfLoaded?.window != nil
            } else {
                followUp = false
            }
            return gone && followUp && quiet
        default:
            return false
        }
    }

    private func routeFollow(_ spec: R1Spec, _ rig: R1Rig) {
        let follow = R1Screen("follow", log: rig.log)
        rig.follow = follow
        rig.animatedContext(spec.animated) { rig.coordinator.route(.push, to: follow) }
    }

    private func run(_ spec: R1Spec) -> [String: Any] {
        let needsPrep = ["pop", "popToRoot", "dismiss"].contains(spec.op)
        let rig = R1Rig(attached: spec.inWindow || needsPrep)
        defer { rig.finish() }

        var prepOK = true
        if needsPrep {
            prepOK = prepare(spec, rig)
            if !spec.inWindow {
                rig.detach()
                rig.pump(until: { rig.host.debugContextState != "busy" && !rig.anyCoordinator }, timeout: 1)
            }
        }
        let precondState = rig.host.debugContextState
        let precondOK = prepOK && (spec.inWindow ? precondState == "ready" : precondState != "ready")

        // The call
        rig.log.start()
        rig.armed = true
        var pathName = spec.path
        let animated = spec.animated
        let libraryCompletion: () -> Void = { [weak rig] in
            guard let rig else { return }
            rig.log.add("lib.completion")
            rig.ctxInLibCompletion = rig.host.debugContextState
        }

        switch (spec.path, spec.op) {
        case ("library", "push"):
            pathName = "library:route(.push, to: viewController)"
            let screen = R1Screen("target", log: rig.log)
            rig.target = screen
            rig.animatedContext(animated) { rig.coordinator.route(.push, to: screen) }
        case ("library", "presentBuiltIn"):
            pathName = "library:route(.modal, to: viewController)"
            let screen = R1Screen("target", log: rig.log)
            rig.target = screen
            rig.animatedContext(animated) { rig.coordinator.route(.modal, to: screen) }
        case ("library", "presentApp"):
            pathName = "library:route(AnyPresentationType(make:present:), to: view); present closure uses parent.present(completion:)"
            let presentation = AnyPresentationType(
                make: { [weak rig] content, _ -> R1Hosting in
                    let screen = R1Hosting(rootView: content)
                    screen.log = rig?.log
                    rig?.target = screen
                    return screen
                },
                present: { [weak rig] parent, screen, context in
                    parent.present(screen, animated: context.animated, completion: {
                        guard let rig else { return }
                        rig.log.add("present.completion")
                        rig.ctxInPresentCompletion = rig.host.debugContextState
                    })
                }
            )
            rig.animatedContext(animated) { rig.coordinator.route(presentation, to: Text("app")) }
        case ("library", "pop"), ("library", "dismiss"):
            let completion: () -> Void = { [weak self, weak rig] in
                libraryCompletion()
                guard let self, let rig else { return }
                self.routeFollow(spec, rig)
            }
            if animated {
                pathName = "library:popLast(completion)"
                rig.coordinator.popLast(completion)
            } else {
                pathName = "library:host.unwind(keepingFirst:animated:false) — popLast has no animated parameter"
                rig.host.reconcile()
                rig.host.unwind(keepingFirst: rig.host.records.count - 1, animated: false, completion: completion)
            }
        case ("library", "popToRoot"):
            let completion: () -> Void = { [weak self, weak rig] in
                libraryCompletion()
                guard let self, let rig else { return }
                self.routeFollow(spec, rig)
            }
            if animated {
                pathName = "library:popToRoot(completion)"
                rig.coordinator.popToRoot(completion)
            } else {
                pathName = "library:host.unwind(keepingFirst: 0, animated:false) — popToRoot has no animated parameter"
                rig.host.reconcile()
                rig.host.unwind(keepingFirst: 0, animated: false, completion: completion)
            }
        case ("uikit", "push"):
            pathName = "uikit:UINavigationController.pushViewController"
            let screen = R1Screen("target", log: rig.log)
            rig.target = screen
            rig.nav.pushViewController(screen, animated: animated)
        case ("uikit", "pop"):
            pathName = "uikit:UINavigationController.popViewController"
            _ = rig.nav.popViewController(animated: animated)
        case ("uikit", "popToRoot"):
            pathName = "uikit:UINavigationController.popToRootViewController"
            _ = rig.nav.popToRootViewController(animated: animated)
        case ("uikit", "presentBuiltIn"):
            pathName = "uikit:UIViewController.present(completion:)"
            let screen = R1Screen("target", log: rig.log)
            rig.target = screen
            rig.nav.present(screen, animated: animated, completion: { [weak rig] in
                guard let rig else { return }
                rig.log.add("present.completion")
                rig.ctxInPresentCompletion = rig.host.debugContextState
            })
        case ("uikit", "dismiss"):
            pathName = "uikit:UIViewController.dismiss(completion:)"
            rig.nav.dismiss(animated: animated, completion: { [weak rig] in
                guard let rig else { return }
                rig.log.add("dismiss.completion")
                rig.ctxInPresentCompletion = rig.host.debugContextState
            })
        default:
            pathName = "unsupported"
        }

        // Column 1 and 2: the same turn, then the next one.
        let sameTurnOwners = rig.hook()
        let stateAtReturn = rig.host.debugContextState
        DispatchQueue.main.async { [weak rig] in
            rig?.hook()
            rig?.nextTurnState = rig?.host.debugContextState
        }

        // Column 3, in the window. An out-of-window row is over once nothing is in flight.
        let limit: TimeInterval = 1.8
        rig.pump(until: {
            rig.nextTurnState != nil
                && (self.isDone(spec, rig)
                    || (!spec.inWindow && !rig.anyCoordinator && !rig.host.hasActiveTransition))
        }, timeout: limit)
        let doneBeforeAttach = isDone(spec, rig)
        let pendingBeforeAttach = rig.host.debugPendingRecordCount

        // Then the window comes (or, in a window row, nothing more happens).
        var attachedAtMs: Any = NSNull()
        if !spec.inWindow {
            attachedAtMs = rig.log.now()
            rig.log.add("window.attached")
            rig.attach()
            rig.pump(until: { self.isDone(spec, rig) }, timeout: limit)
        }
        let done = isDone(spec, rig)
        let elapsed = rig.log.now()

        // What unlocked the context. `firstReadyEvent`: the first event written while `resolveContext()` read
        // ready, after one that did not. `unlockedBySample`: the last event at or before the turn-end sample that
        // first saw it turn ready (an event inside UIKit's own callback is written before UIKit lets go).
        var firstReadyEvent: Any = NSNull()
        if rig.events.first?.state != "ready", stateAtReturn != "ready" {
            if let event = rig.events.first(where: { $0.state == "ready" }) {
                firstReadyEvent = "\(event.ms) \(event.name)"
            }
        } else {
            firstReadyEvent = "ready_before_first_event"
        }
        var unlockedBySample = "never_ready"
        var unlockedAtTurn: Any = NSNull()
        if rig.timeline.first?.state == "ready" {
            unlockedBySample = "ready_from_start"
        } else if let turn = rig.timeline.enumerated().first(where: { $0.element.state == "ready" }) {
            let at = turn.element.turn
            unlockedAtTurn = at
            if let event = rig.events.last(where: { $0.turn <= at }) {
                unlockedBySample = "\(event.name) (\(at - event.turn) turns before)"
            } else {
                unlockedBySample = "no_event_before"
            }
        }

        var out: [String: Any] = [:]
        out["row"] = spec.id
        out["measurable"] = true
        out["op"] = spec.op
        out["path"] = pathName
        out["animated"] = spec.animated
        out["window"] = spec.inWindow
        out["origin"] = spec.origin
        out["prepOK"] = prepOK
        out["precondOK"] = precondOK
        out["sameTurnCoordinator"] = !sameTurnOwners.isEmpty
        out["sameTurnCoordinatorOwners"] = sameTurnOwners
        out["stateAtReturn"] = stateAtReturn
        out["stateNextTurn"] = orNull(rig.nextTurnState)
        out["stateTimeline"] = rig.timeline.map { "\($0.turn):\($0.state)" }
        out["firstReadyEvent"] = firstReadyEvent
        out["unlockedBySample"] = unlockedBySample
        out["unlockedAtTurn"] = unlockedAtTurn
        out["ctxInCoordinatorCompletion"] = rig.ctxInCoordinatorCompletion
        out["ctxInPresentCompletion"] = orNull(rig.ctxInPresentCompletion)
        out["ctxInLibCompletion"] = orNull(rig.ctxInLibCompletion)
        out["doneBeforeAttach"] = doneBeforeAttach
        out["pendingBeforeAttach"] = pendingBeforeAttach
        out["pendingAtEnd"] = rig.host.debugPendingRecordCount
        out["done"] = done
        out["attachedAtMs"] = attachedAtMs
        out["elapsedMs"] = elapsed
        out["events"] = rig.events.map { "\($0.ms) \($0.name) [\($0.state)]" }
        return out
    }
}
