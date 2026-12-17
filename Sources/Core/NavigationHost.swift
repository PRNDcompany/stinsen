import SwiftUI
import UIKit

/// Owns one coordinator's screens and keeps them in step with UIKit.
///
/// One per coordinator, not one per screen. The trio it replaces — `PresentationHelper`,
/// `NavigationStackObserver` and `PresentationController` — existed once *per stack
/// level*, each holding a depth index, each re-deriving what the level above was doing.
/// The recursion was inherited from the SwiftUI implementation, where every level really
/// was a separate `View` value. Over UIKit there is nothing to recurse: view controllers
/// have identity, and `UINavigationController` already keeps them in order.
///
/// The division of labour is deliberate:
///
/// - Reads (`currentRoute`, `isInStack`) **derive** and never mutate, so they cannot go
///   stale and cannot have side effects. `currentRoute` reads `currentRecord()`, the top of
///   `records` (UIKit's order), and `isInStack` reads `liveRecords()`.
/// - `reconcile()` **commits** that derivation and fires callbacks, and is only called
///   from mutating operations and lifecycle signals.
@MainActor
final class NavigationHost {

    /// The view controller this coordinator's screens hang off.
    ///
    /// Weak: UIKit owns it, and the host is owned by the coordinator. Not cached beyond
    /// this — `navigationController`, the presentation context and the screen chain are
    /// all re-read from it, because each of them can change without anyone telling us.
    private(set) weak var base: UIViewController? { didSet { resolveWaitersSoon() } }

    /// The coordinator these screens belong to. Used for lifecycle reporting only.
    weak var owner: AnyObject?

    /// Which route produced the coordinator's own root screen, so `base` can report
    /// lifecycle like any other screen.
    var rootRoute: RouteKey = .anonymous()

    /// Which route produced which screen, and nothing about where that screen stands.
    ///
    /// Written in the order screens were asked for, which is the order they go up in
    /// (`presentPendingRecords`) and no more than that: UIKit decides what order the screens
    /// are in, and anything outside this coordinator can change it. Every question about
    /// order goes through `records`.
    private var routeRecords: [RouteRecord] = [] { didSet { resolveWaitersSoon() } }

    /// Set only while a saved route's factory runs. The record keeps the resulting context.
    var restorationContext: PresentationContext?

    /// A line holds its turn across arrival waits, so another line on this host cannot
    /// insert screens between its steps.
    private(set) var routeLineOpenInProgress = false
    private var routeLineOpenWaiters: [CheckedContinuation<Void, Never>] = []

    func beginRouteLineOpen() async {
        if !routeLineOpenInProgress {
            routeLineOpenInProgress = true
            return
        }
        await withCheckedContinuation { routeLineOpenWaiters.append($0) }
    }

    func endRouteLineOpen() {
        if routeLineOpenWaiters.isEmpty {
            routeLineOpenInProgress = false
        } else {
            routeLineOpenWaiters.removeFirst().resume()
        }
    }

    /// This coordinator's screens in the order UIKit holds them, back-most first.
    ///
    /// The order is read from the view controller hierarchy (`ScreenChain`) on every call,
    /// and `routeRecords` only says which route each screen came from. So a screen pushed
    /// or popped by something other than this coordinator is where it really is, and
    /// `popLast`, `popTo` and `popToRoot` — which count positions in this array — close
    /// what the user sees rather than what was recorded.
    ///
    /// A screen this coordinator did not open (an app's own push, a `.sheet` from inside a
    /// screen, another coordinator's screen the app put up itself) gets a position and no
    /// route: its record is a stand-in that is `.live`, has an anonymous route and no
    /// callbacks. Nothing can navigate *to* it, because no route names it, but closing any
    /// screen beneath it closes it. Stand-ins are made fresh on every read and never stored.
    /// What a child coordinator's flow shows is not a stranger: it belongs to the route that
    /// opened the flow.
    ///
    /// Screens that are not on screen yet (`.pending`, `.presenting`) have no place in the
    /// hierarchy and go last, in the order they were asked for.
    var records: [RouteRecord] {
        guard let base else { return routeRecords }

        let slots = ScreenChain.slots(
            for: ScreenChain.walk(from: base),
            above: base,
            owners: routeRecords.map(\.viewController),
            flows: routeRecords.map { record in
                record.childObject.map { Self.hosts(under: $0) } ?? []
            },
            contentHosts: rootHosts
        )

        var ordered: [RouteRecord] = []
        var placed = Set<Int>()
        for slot in slots {
            switch slot {
            case .owner(let index):
                ordered.append(routeRecords[index])
                placed.insert(index)
            case .foreign(let viewController):
                ordered.append(Self.standIn(for: viewController))
            }
        }

        // Not in the chain. Anything not yet on screen is owed a place at the end; a live
        // record that is attached but outside the chain (a custom presentation that put
        // its screen in another window, say) keeps its place relative to the record that
        // was asked for just before it.
        for index in routeRecords.indices where !placed.contains(index) {
            let record = routeRecords[index]
            guard record.state == .live else {
                ordered.append(record)
                continue
            }
            let previous = routeRecords[..<index].reversed().first { earlier in
                ordered.contains { $0.id == earlier.id }
            }
            let position = previous.flatMap { earlier in
                ordered.firstIndex { $0.id == earlier.id }
            }.map { $0 + 1 } ?? 0
            ordered.insert(record, at: position)
        }
        return ordered
    }

    /// A record for a screen this coordinator did not open.
    private static func standIn(for viewController: UIViewController) -> RouteRecord {
        var record = RouteRecord(
            route: .anonymous(),
            keyPath: -1,
            input: nil,
            content: .viewController(viewController),
            // Closed through UIKit, like every screen the library's own presentations
            // put up: there is no app closure to run for a screen nobody here opened.
            presentation: .push
        )
        record.viewController = viewController
        record.state = .live
        return record
    }

    private var isReconciling = false

    /// Identifies the transition currently in flight, if any.
    ///
    /// Asking UIKit is not enough on its own: right after `pushViewController` returns,
    /// `transitionCoordinator` is still nil — the transition has been requested but not
    /// spun up — and a second push issued in that window is silently discarded. So the
    /// host tracks what it started rather than inferring it.
    ///
    /// A token rather than a flag, so a completion that arrives after its transition has
    /// already been superseded cannot release someone else's.
    private var transitionToken: UUID?

    var hasActiveTransition: Bool { transitionToken != nil }

    /// The screens a `popLast` / `popToRoot` asked UIKit to close and whose close is not over,
    /// weakly (UIKit still lists them until it is done). Only those two record here: a close that
    /// `dismissCoordinator`, `popTo(id:)` or a child's dismissal began is not a repeated tap, so it
    /// is not what `closeIsAlreadyUnderWay` looks for. Taken out just before the close's
    /// completion runs.
    private let closingScreens = NSHashTable<UIViewController>.weakObjects()

    /// The screen whose arrival ends the current transition.
    private weak var transitionScreen: UIViewController?

    /// The record whose arrival the current transition is waiting for, if it is waiting for
    /// one. By identity rather than through `transitionScreen`, because the screen is the
    /// one thing that may no longer exist: a presentation that dropped it leaves a record
    /// behind and nothing to find it by.
    private var transitionRecordID: UUID? { didSet { resolveWaitersSoon() } }

    /// What to run when the current transition finishes.
    ///
    /// Held here rather than threaded through the teardown because the teardown is not
    /// what knows when it is over — the screen going away is.
    private var transitionCompletion: (() -> Void)?

    /// Work that asked to run once this host has no transition in flight. See `whenIdle`.
    private var idleWaiters: [() -> Void] = []

    /// How long to wait for a transition to report completion before assuming it never
    /// will. A jammed queue is worse than a rough transition: nothing would ever be
    /// presented again, silently.
    ///
    /// It is also how long an app's presentation has to put its screen on screen, counted
    /// from the moment it is started (the clock runs while its closure does), before that
    /// counts as a failure. The README states this number; change them together.
    static let transitionTimeout: TimeInterval = 3

    /// `transitionTimeout`, shortened by tests that wait for it to run out. Nothing else
    /// writes it.
    var transitionTimeoutForTesting: TimeInterval = NavigationHost.transitionTimeout

    /// When a route held up by a busy context is given up on. Set by `armBusyDeadline()`, cleared
    /// by anything that progresses the queue.
    private var retryDeadline: Date?

    #if DEBUG
    /// How many records `present(at:)` has handed to a presentation, ever. A wake progressed
    /// when this moved across its pending pass.
    private var presentedRecordCount = 0

    /// What `resolveContext()` says now, as a word a test can read.
    var debugContextState: String {
        switch resolveContext() {
        case .ready: return "ready"
        case .busy: return "busy"
        case .unavailable: return "unavailable"
        }
    }

    var debugPendingRecordCount: Int { routeRecords.filter { $0.state == .pending }.count }
    #endif

    init() {}

    // MARK: - Binding

    /// Points the host at the view controller its screens hang off.
    ///
    /// Idempotent: records live here, not on the view controller, so rebinding only
    /// swaps the anchor. Rebinding also drains anything recorded before there was
    /// anywhere to put it — routing during a deep link, before the first render, is a
    /// normal thing to do and discarding it would break exactly that case.
    func bind(base newBase: UIViewController) {
        guard base !== newBase else {
            wake(.rebound)
            return
        }
        base = newBase
        // The coordinator's own root screen gets a probe like any other. Without one
        // it is the single screen whose lifecycle is invisible, and it is also the one
        // whose appearance tells a host with nowhere to present that it now has
        // somewhere.
        ScreenLifecycleAttachment.attach(to: newBase, route: rootRoute, receiver: self)
        wake(.bound)
    }

    // MARK: - Reading

    /// The records still backed by something on screen. Pure: no mutation, no callbacks.
    ///
    /// Uniform across presentation kinds on purpose. An earlier draft had built-in kinds
    /// checked by chain membership and custom ones by attachment, but "is this view
    /// controller still attached to anything" is correct for all of them — a popped one
    /// is attached to nothing, a covered one is still attached.
    func liveRecords() -> [RouteRecord] {
        guard base != nil else {
            // Nothing to ask. Records that never reached UIKit are still owed a
            // presentation; records that did have lost their anchor and are gone.
            return routeRecords.filter { $0.state != .live }
        }
        return routeRecords.filter { record in
            guard record.state == .live else { return true }
            guard let viewController = record.viewController else { return false }
            return viewController.isAttachedToHierarchy
        }
    }

    /// The record of the top screen, or `nil` when there is none or when the top screen is
    /// one this coordinator did not open.
    ///
    /// "Unknown" rather than "the last one we know": a stranger on top means the screen the
    /// user is looking at has no route, and answering with the route underneath it would
    /// say something that is not true.
    func currentRecord() -> RouteRecord? {
        let alive = Set(liveRecords().map(\.id))
        let known = Set(routeRecords.map(\.id))
        // A stand-in is not in `routeRecords`, so it is not in `alive` either; it still
        // counts as a place, which is the point.
        guard let top = records.last(where: { alive.contains($0.id) || !known.contains($0.id) }),
              known.contains(top.id) else { return nil }
        return top
    }

    // MARK: - Reconciling

    /// Commits `liveRecords()` and reports what went away.
    ///
    /// Callbacks run **after** the records have been replaced, and deepest-first, so an
    /// `onDismiss` that navigates sees the stack it is navigating from rather than the
    /// one it is being removed from.
    func reconcile() {
        guard !isReconciling else { return }
        isReconciling = true
        defer { isReconciling = false }

        settlePresentingRecords()
        reattachLostProbes()

        let survivors = liveRecords()
        let survivorIDs = Set(survivors.map(\.id))
        let removed = routeRecords.filter { !survivorIDs.contains($0.id) }
        guard !removed.isEmpty else {
            wake(.reconciledNothingRemoved)
            return
        }

        routeRecords = survivors
        // A screen that vanished without us asking left by some path we did not observe
        // — that is what `.detached` means.
        release(removed)
        // Something going away frees the context, so this is also a wake-up: a screen
        // recorded while a transition was in flight gets its turn here.
        wake(.reconciledRemoved)
    }

    /// Hands a custom presentation over to UIKit's authority once it has actually attached.
    ///
    /// `.presenting` is the state that says "we cannot see this screen yet, so do not
    /// judge it", and something has to end it. A probe reports the arrival for most
    /// screens, but a probe is silent inside a container that does not forward appearance
    /// callbacks — which is an ordinary thing for a custom presentation to attach into. So
    /// attachment is checked here as well, and a screen that is up is promoted whether or
    /// not anything announced it.
    ///
    /// Without this the exemption never expires: a custom screen closed by any path stays
    /// in `records` for good, because only `.live` records are subject to UIKit's verdict.
    private func settlePresentingRecords() {
        for index in routeRecords.indices where routeRecords[index].state == .presenting {
            guard routeRecords[index].viewController?.isAttachedToHierarchy == true else { continue }
            routeRecords[index].state = .live
        }
    }

    /// Puts back any probe that has gone missing from a screen still on the stack.
    ///
    /// A probe is a child view controller, and `children` belongs to the screen, not to
    /// us. Assigning `viewControllers` on a container replaces the children it manages
    /// and takes the probe with it; so does any app that rebuilds its own containment.
    /// Nothing announces that, and the failure is silent in the worst way — navigation
    /// keeps working, because liveness is derived from UIKit rather than from the probe,
    /// while lifecycle reporting quietly stops for that screen.
    ///
    /// This was not hypothetical: setting up the coordinator's own tab bar controller in
    /// `viewDidLoad` removed the probe that had been attached moments earlier. That one
    /// was fixed by reordering, which protects exactly one caller.
    private func reattachLostProbes() {
        for record in routeRecords where record.state == .live {
            // A screen on its way out is not a screen that lost its probe. A host that sheds
            // its descendants as it is dismissed (see `reportDismissalWhenOver`) is
            // *expected* to have none, and a probe put back there would report the same
            // departure a second time.
            guard let viewController = record.viewController,
                  viewController.isAttachedToHierarchy,
                  !viewController.isBeingDismissed,
                  !ScreenLifecycleAttachment.isAppContainer(viewController),
                  ScreenLifecycleAttachment.attached(to: viewController, receiver: self) == nil else { continue }

            #if DEBUG
            print("""
                Stinsen: the lifecycle probe for \(record.route) was removed from \
                \(type(of: viewController)) — something reassigned its children. \
                Reattaching.
                """)
            #endif
            ScreenLifecycleAttachment.attach(to: viewController, route: record.route, receiver: self)?
                .adoptCurrentState(of: viewController)
        }
    }

    /// Drops every record without touching UIKit.
    ///
    /// Called on the child when a parent removes the screen that held this coordinator.
    /// Without the cascade the child never learns its screens are gone: UIKit removed
    /// them, but it removed them from a hierarchy this host was not watching, so the
    /// per-screen `onDismiss` closures would simply never run.
    func teardown() {
        retryDeadline = nil
        guard !routeRecords.isEmpty else { return }
        let removed = routeRecords
        routeRecords = []
        release(removed, tornDown: true)
    }

    /// Reports and clears removed records, deepest first.
    ///
    /// `screenDidDisappear` fires exactly once per screen, and which of the two paths
    /// fires it depends on whether UIKit is still going to say something:
    ///
    /// - A screen that is **visible** is about to animate away, and its probe will
    ///   report the real reason — `.popped`, `.dismissed`, or whatever the app's own
    ///   custom teardown produced. Leave it to say so.
    /// - A screen that is **already hidden** had its `viewDidDisappear` when it was
    ///   covered, and UIKit sends no second one when it is finally removed. Nobody else
    ///   will speak for it, so report `.detached` here.
    ///
    /// That is the documented non-uniformity: the same logical event reads as `.popped`
    /// for the top screen and `.detached` for the ones underneath it. Anything doing
    /// "the screen closed" work has to handle both.
    ///
    /// Note this is decided on visibility rather than on who got here first. Removals
    /// arrive synchronously (containment teardown) *and* a third of a second later (an
    /// animated pop), so a race would resolve differently for the two and report the
    /// wrong reason for one of them.
    ///
    /// `onDismiss` is unconditional and synchronous either way — it says a screen was
    /// removed, which we already know.
    ///
    /// Each record's coordinator is handed to the DEBUG leak check (`trackClosed`), here and nowhere
    /// else on this path, so every way a screen's coordinator can leave goes through the one place:
    /// `popLast`, `popToRoot`, `popTo`, `dismissCoordinator` and a root switch arrive by `unwind`;
    /// the back button, the back swipe and a dragged-down modal arrive by `reconcile`; a parent's
    /// close arrives by `teardown`, which is `tornDown`.
    private func release(_ removed: [RouteRecord], tornDown: Bool = false) {
        for record in removed.reversed() {
            cascadeTeardown(record)
            #if DEBUG
            var leakCheckReason = tornDown ? ScreenDisappearReason.detached : Self.closeReason(of: record)
            #endif
            if let viewController = record.viewController,
               let observation = ScreenLifecycleAttachment.attached(to: viewController, receiver: self),
               !observation.isHostVisible,
               observation.claimDisappearanceReport() {
                #if DEBUG
                leakCheckReason = .detached
                #endif
                lifecycleAware?.screenDidDisappear(record.route, viewController: viewController, reason: .detached)
                // A screen that was already off-screen gets no `viewDidDisappear` when it
                // is finally removed, so the queue would otherwise sit here until the
                // watchdog. Nothing animated, so the transition is over.
                //
                // Unless the transition is this screen's own arrival: a screen that is not
                // visible *yet* is on its way in, and taking its record off the books does
                // not stop UIKit animating it. Its arrival ends the transition.
                if transitionRecordID != record.id {
                    endTransitionOnDeparture(of: viewController)
                }
            }
            record.onDismiss?()
            record.child?.parent = nil
            #if DEBUG
            trackClosed(record, reason: String(describing: leakCheckReason))
            #endif
        }
    }

    #if DEBUG
    /// The reason a record that was removed without UIKit having said why is reported under: the one
    /// its kind of presentation closes with. A screen that was already covered is `.detached`, decided
    /// where `release` reports it.
    private static func closeReason(of record: RouteRecord) -> ScreenDisappearReason {
        record.kind == .push ? .popped : .dismissed
    }

    /// Hands the coordinator a closed record held to the DEBUG leak check, under the parent and the
    /// route it was opened as. A record that held a view or a view controller has nothing to check.
    private func trackClosed(_ record: RouteRecord, reason: String) {
        guard let child = record.childObject else { return }
        CoordinatorMemoryLeakDetector.shared.trackClosed(
            child, reason: reason, parent: owner, route: record.route.description
        )
    }
    #endif

    private func cascadeTeardown(_ record: RouteRecord) {
        guard let child = record.childObject else { return }
        Self.teardownHost(of: child)
    }

    /// Passes the cascade on to whatever coordinators this one is holding.
    ///
    /// The cascade is the only thing that reaches a coordinator whose screens were removed
    /// from a hierarchy it was not watching. A coordinator it does not reach does not fail
    /// loudly — it simply keeps its screens on the books, never runs their `onDismiss`, and
    /// is then left with nothing alive to ever reconcile them away.
    ///
    /// So the cascade follows the public protocol `ChildCoordinatorExposing`, not a list of
    /// coordinator types: a custom coordinator in an app or a library joins it by adopting
    /// that protocol and nothing else.
    ///
    /// A navigation coordinator comes first and is not asked for its children. It is also
    /// a `ChildCoordinatorExposing`, but answering it that way would skip emptying its own
    /// host and running its screens' `onDismiss`; `teardownHost()` does that and walks its
    /// `ownedChildren` itself: the coordinators its screens hold and the ones it shows as
    /// its root.
    static func teardownHost(of object: AnyObject) {
        let instance = coordinatorInstance(object: object)
        if let navigation = instance as? any NavigationCoordinatable {
            navigation.teardownHost()
        } else if let exposing = instance as? ChildCoordinatorExposing {
            for child in exposing.childCoordinators {
                teardownHost(of: child)
            }
        }
    }

    /// The hosts of the coordinators this coordinator shows as its root. Their screens are its
    /// own content, not strangers on its stack.
    private var rootHosts: [NavigationHost] {
        guard let navigation = owner as? any NavigationCoordinatable else { return [] }
        return navigation.rootCoordinators.flatMap { Self.hosts(under: $0) }
    }

    /// Whether `screen` is one this host put up: its base, or a screen its records name, or a
    /// screen holding one of those (a wrapper carries the screen inside it).
    ///
    /// Answered from the books alone, never from whether a lifecycle probe is attached, so a
    /// screen whose probe an app removed still has an owner. Both references are weak, and
    /// `teardown()` and the reconcile that drops a record clear the entry.
    func shows(_ screen: UIViewController) -> Bool {
        let kept: [UIViewController?] = [base] + routeRecords.map(\.viewController)
        return kept.contains { candidate in
            guard let candidate else { return false }
            return candidate === screen || candidate.isContained(in: screen)
        }
    }

    /// The coordinators this host's routes hold, as objects. Read without side effects.
    var childObjects: [AnyObject] {
        routeRecords.compactMap(\.childObject)
    }

    /// The hosts that watch the screens of the flow `object` opened: its own, and those of
    /// every coordinator beneath it. Read without side effects, so asking does not bind
    /// anything.
    ///
    /// Follows the same two branches as `teardownHost(of:)` and for the same reason: a
    /// navigation coordinator has a host and says who it holds through its `ownedChildren`,
    /// anything else that holds coordinators says so through `ChildCoordinatorExposing`.
    static func hosts(under object: AnyObject) -> [NavigationHost] {
        let instance = coordinatorInstance(object: object)
        if let navigation = instance as? any NavigationCoordinatable {
            return [navigation.unboundHost] + navigation.ownedChildren.flatMap { hosts(under: $0) }
        }
        if let exposing = instance as? ChildCoordinatorExposing {
            return exposing.childCoordinators.flatMap { hosts(under: $0) }
        }
        return []
    }

    // MARK: - Presenting

    /// Records a screen and puts it on screen if there is anywhere to put it.
    ///
    /// The record is added **before** the presentation is attempted, so the synchronous
    /// meaning of `route(...)` is preserved: a `popLast()` or a `currentRoute` read on
    /// the very next line sees the screen that was just asked for.
    func append(_ record: RouteRecord) {
        routeRecords.append(record)
        wake(.recordAdded)
    }

    /// Ids of the records this host stores, in no order. Unlike `records` this never
    /// builds stand-ins (their ids change on every read) and never walks UIKit.
    var storedRecordIDs: Set<UUID> {
        Set(routeRecords.map(\.id))
    }

    /// Notes which function call opened a stored record. `records` hands out copies, so the
    /// mark has to be written here.
    func markRouteLineCall(_ call: RouteLineCall, onRecordWith id: UUID) {
        guard let index = routeRecords.firstIndex(where: { $0.id == id }) else { return }
        routeRecords[index].routeLineCall = call
    }

    func record(with id: UUID) -> RouteRecord? {
        routeRecords.first { $0.id == id }
    }

    func discardPendingRecord(with id: UUID) {
        guard let index = routeRecords.firstIndex(where: { $0.id == id }),
              routeRecords[index].state == .pending else { return }
        release([routeRecords.remove(at: index)])
    }

    func waitForBase() async -> Bool {
        // A push removes the covered root's view from the window while its
        // navigation container remains visible and can present the next route.
        await wait(path: "base", until: { [weak self] in
            guard let base = self?.base else { return nil }
            return base.viewIfLoaded?.window != nil ||
                base.navigationController?.viewIfLoaded?.window != nil ||
                base.parent?.viewIfLoaded?.window != nil ? true : nil
        })
    }

    func waitForArrival(of id: UUID) async -> Bool {
        await wait(path: "arrival \(record(with: id).map { "\($0.route)" } ?? "?")", until: { [weak self] in
            guard let record = self?.record(with: id) else { return false }
            return record.state == .live && record.viewController?.isAttachedToHierarchy == true &&
                self?.transitionRecordID != id ? true : nil
        })
    }

    private var waiters: [UUID: (check: () -> Bool?, k: CheckedContinuation<Bool, Never>)] = [:]

    /// Suspends until `check` answers (nil: not yet). It is asked once up front, again at the end of
    /// every `wake`, again after the records, the base or the transition's record change (what the
    /// conditions read, so no write of theirs can go unseen), and once more when the wait has lasted
    /// twice the transition timeout, where a condition that has come true without a signal still
    /// counts as success.
    private func wait(path: String, until check: @escaping () -> Bool?) async -> Bool {
        if let answer = check() { return ended("immediate", answer) }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { k in
                guard !Task.isCancelled else { return k.resume(returning: ended("cancelled", false)) }
                waiters[id] = (check, k)
                DispatchQueue.main.asyncAfter(deadline: .now() + transitionTimeoutForTesting * 2) { [weak self] in
                    guard let waiter = self?.waiters.removeValue(forKey: id) else { return }
                    let answer = waiter.check() ?? false
                    waiter.k.resume(returning: self?.ended(answer ? "deadlineSucceeded.\(path)" : "deadline", answer) ?? answer)
                }
            }
        } onCancel: {
            DispatchQueue.main.async { [weak self] in
                self?.waiters.removeValue(forKey: id)?.k.resume(returning: self?.ended("cancelled", false) ?? false)
            }
        }
    }

    private var resolveScheduled = false

    /// What the waits read has changed. Looked at once the call that changed it is over, not in the
    /// middle of it, where a record can be live a line before its transition is recorded.
    private func resolveWaitersSoon() {
        guard !waiters.isEmpty, !resolveScheduled else { return }
        resolveScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.resolveScheduled = false
            self?.resolveWaiters("state")
        }
    }

    private func resolveWaiters(_ cause: String) {
        for (id, waiter) in waiters {
            if let answer = waiter.check(), waiters.removeValue(forKey: id) != nil {
                waiter.k.resume(returning: ended(cause, answer))
            }
        }
    }

    /// Counts how a wait ended, in DEBUG; passes the answer through.
    private func ended(_ how: String, _ answer: Bool) -> Bool {
        #if DEBUG
        Self.waitStats[how, default: 0] += 1
        #endif
        return answer
    }

    /// What asked the queue to be looked at again. Every caller that used to run the pending
    /// pass directly says why through `wake(_:)`.
    enum WakeReason: String, CaseIterable {
        /// `bind(base:)` with the anchor it already has.
        case rebound
        /// `bind(base:)` with a new anchor.
        case bound
        /// `reconcile()` found nothing to remove.
        case reconciledNothingRemoved
        /// `reconcile()` removed records, which frees the context.
        case reconciledRemoved
        /// `append(_:)` recorded a screen.
        case recordAdded
        /// The UIKit transition a close of screens this host does not observe started has ended.
        case closeSettled
        /// `endTransition(_:)` closed the transition in flight.
        case transitionEnded
        /// `unwind` finished tearing down screens this host does not observe.
        case unwindFinished
        /// A screen of this host (the anchor included) finished appearing.
        case screenAppeared
        /// The UIKit transition `present(at:)` found busy reported its end.
        case transitionCoordinatorEnded
        /// A turn after `present(at:)` found the context busy with no transition coordinator to ride.
        case busyContextRechecked
    }

    #if DEBUG
    /// Per reason: how many times `wake` ran, and how many of those brought at least one record
    /// up (`progressed`). Counted and read only; nothing in the host looks at it.
    static var wakeStats: [WakeReason: (wakes: Int, progressed: Int)] = [:]

    static func resetWakeStats() { wakeStats = [:] }

    /// How a `wait(until:)` ended, by count: `immediate`, `wake.<reason>`, `state` (the records, the base
    /// or the transition's record changed), `cancelled`, `deadline` (false), and
    /// `deadlineSucceeded.<base | arrival <route>>` (true with no signal). Counted and read only.
    static var waitStats: [String: Int] = [:]

    static func resetWaitStats() { waitStats = [:] }

    /// Times the transition watchdog fired on a live token: `failedAbsent` (the screen never arrived) or
    /// `released` (the queue was freed by time, not by a signal). Counted and read only.
    static var watchdogStats: [String: Int] = [:]

    static func resetWatchdogStats() { watchdogStats = [:] }

    /// What `present(at:)` did about a busy context, by outcome. Counted and read only.
    enum BusySignal: String, CaseIterable {
        /// A completion was put on the coordinator that made the context busy.
        case hooked
        /// The context was busy under a coordinator that already carries one.
        case alreadyHooked
        /// Busy, but no `transitionCoordinator` to ride (`isBeingPresented`, `isBeingDismissed`, ...):
        /// one look a turn later and the give-up check are all that wait.
        case noCoordinator
        /// The coordinator would not take a completion; the give-up check is the only thing waiting.
        case animateRefused
        /// A hooked completion ran and woke the queue.
        case fired
    }

    static var busySignalStats: [BusySignal: Int] = [:]

    static func resetBusySignalStats() { busySignalStats = [:] }
    #endif

    /// The one place the pending pass is asked to run again. Runs it right away, in the
    /// caller's turn, exactly as the direct calls did.
    private func wake(_ reason: WakeReason) {
        #if DEBUG
        let presentedBefore = presentedRecordCount
        defer {
            var entry = Self.wakeStats[reason, default: (wakes: 0, progressed: 0)]
            entry.wakes += 1
            if presentedRecordCount > presentedBefore { entry.progressed += 1 }
            Self.wakeStats[reason] = entry
        }
        #endif
        defer { resolveWaiters("wake.\(reason.rawValue)") }
        presentPendingRecords()
    }

    private func presentPendingRecords() {
        guard base != nil else { return }
        // Index-based because presenting mutates the record in place, and because a
        // presentation can append further records re-entrantly.
        var index = 0
        while index < routeRecords.count {
            // Re-checked every iteration, not once on the way in. Presenting one screen
            // starts a transition and the rest of the queue has to wait for it; reading
            // the flag only on the way in meant a single drain could hand UIKit several
            // transitions in one run loop turn, which is what it discards.
            guard transitionToken == nil else {
                retryDeadline = nil
                return
            }
            if routeRecords[index].state == .pending {
                let id = routeRecords[index].id
                // Stop at the first one that cannot go up yet. Skipping ahead would put
                // a later screen on before an earlier one, and the earlier one's context
                // is the later one's parent.
                guard present(at: index) else { return }
                // A screen that failed to arrive was removed from here, and the one behind
                // it has slid into its place: it is next, not skipped.
                if let current = routeRecords.firstIndex(where: { $0.id == id }) {
                    index = current + 1
                }
                continue
            }
            index += 1
        }
        if !routeRecords.contains(where: { $0.state == .pending }) {
            retryDeadline = nil
        }
    }

    /// A transition that has not finished in this long is not going to. Fails the pending
    /// records as `.timedOut` — removing them, reporting the failure, and running their
    /// `onDismiss` once — rather than leaving them stranded in `.pending`.
    private func failPendingAsTimedOut() {
        retryDeadline = nil
        let pendingIDs = routeRecords.filter { $0.state == .pending }.map(\.id)
        for id in pendingIDs {
            // An earlier `fail`'s `onDismiss` can re-enter `presentPendingRecords()` and
            // promote or remove later records before the loop reaches them.
            guard routeRecords.first(where: { $0.id == id })?.state == .pending else { continue }
            fail(
                id,
                reason: .timedOut,
                cause: "the previous transition did not finish within \(transitionTimeoutForTesting)s"
            )
        }
    }

    /// Puts the give-up time on the clock once, when a route is first held up by a busy
    /// context (`retryDeadline` is nil). Not repeated: when it comes and the same deadline is
    /// still standing, the records still pending are failed with `.timedOut`. Anything that
    /// progresses the queue clears `retryDeadline`, which turns this into a no-op.
    private func armBusyDeadline() {
        let deadline = retryDeadline ?? Date().addingTimeInterval(transitionTimeoutForTesting)
        retryDeadline = deadline
        guard busyDeadlineArmed != deadline else { return }
        busyDeadlineArmed = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow)) { [weak self] in
            guard let self, self.retryDeadline == deadline else { return }
            self.failPendingAsTimedOut()
        }
    }

    /// The deadline `armBusyDeadline()` has a check on, so each deadline gets one check.
    private var busyDeadlineArmed: Date?

    /// The deadline a no-coordinator busy has already been given its one wake for.
    private var noCoordinatorWakeEpisode: Date?

    /// The coordinator the busy context was found busy under, already carrying our completion.
    /// Weak and by identity: a new transition has a new coordinator and gets its own hook.
    private weak var hookedCoordinator: AnyObject?

    /// Asks the transition that made the context busy to wake the queue when it ends, so the
    /// route goes up at that moment. There is no retry clock behind it: a busy with no
    /// coordinator to ride gets one look a turn later, and a coordinator that refuses is left to
    /// `armBusyDeadline()`.
    private func wakeWhenBusyContextSettles() {
        guard let base else { return }
        // The same context `resolveContext()` judged busy, read the same way `isTransitioning`
        // reads it: through `transitionCoordinator`, which reaches up to the ancestor running it.
        let context = ScreenChain.walk(from: base).last ?? base
        guard let coordinator = context.transitionCoordinator else {
            // Busy with no coordinator: a screen mid presentation or dismissal that UIKit gave no
            // coordinator for. When it ends UIKit sends that screen its appearance callbacks, and
            // for a screen this host observes (its base, its own records) the host hears them and
            // wakes the queue (`screenLifecycleDidObserve(.didAppear)` -> `wake(.screenAppeared)`).
            // A screen the host does not observe (one the app pushed itself into a navigation
            // controller this host does not own) has no such wake. For that one, the queue is looked
            // at once, a turn later, and the give-up check in `armBusyDeadline()` covers the rest.
            // Approximation: one look a turn later catches a busy that is over by then; one that lasts
            // longer (a real presentation's `isBeingPresented` was measured at ~0.2s) is left to the
            // give-up check. Not seen in measurement (busySignalStats[.noCoordinator] = 0 across the
            // hosted suites, R1.3). Remove when the appearance of such a screen can be heard directly.
            // Once per busy episode, not per turn (the episode is the standing deadline), so this is
            // no poll: the wake that finds the context still busy comes back here and stops.
            #if DEBUG
            Self.busySignalStats[.noCoordinator, default: 0] += 1
            #endif
            guard noCoordinatorWakeEpisode != retryDeadline else { return }
            noCoordinatorWakeEpisode = retryDeadline
            DispatchQueue.main.async { [weak self] in self?.wake(.busyContextRechecked) }
            return
        }
        if let hooked = hookedCoordinator, hooked === coordinator {
            #if DEBUG
            Self.busySignalStats[.alreadyHooked, default: 0] += 1
            #endif
            return
        }
        let queued = coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            // A turn later, for the reason `afterUIKitSettles` gives: the completion runs inside
            // UIKit's own callback, where the coordinator still reads as running and a screen
            // must not be put up. By the next turn `resolveContext()` sees the settled state.
            DispatchQueue.main.async {
                guard let self else { return }
                #if DEBUG
                Self.busySignalStats[.fired, default: 0] += 1
                #endif
                self.wake(.transitionCoordinatorEnded)
            }
        }
        if queued {
            hookedCoordinator = coordinator
            #if DEBUG
            Self.busySignalStats[.hooked, default: 0] += 1
            #endif
        } else {
            // Same as `.noCoordinator` above: left to `armBusyDeadline()`, no polling.
            #if DEBUG
            Self.busySignalStats[.animateRefused, default: 0] += 1
            #endif
        }
    }

    @discardableResult
    private func present(at index: Int) -> Bool {
        let context: UIViewController
        switch resolveContext() {
        case .ready(let resolved):
            retryDeadline = nil
            context = resolved
        case .busy:
            // The deadline first: `wakeWhenBusyContextSettles()` reads it to tell one busy from the next.
            armBusyDeadline()
            wakeWhenBusyContextSettles()
            return false
        case .unavailable:
            // Nothing on screen to present from. The anchor appearing is the wake-up —
            // that is how a route issued during a deep link, or into a tab that is not
            // selected, eventually goes up.
            retryDeadline = nil
            return false
        }

        let record = routeRecords[index]

        // Where this screen goes is decided here, before anything is built or shown, so a
        // screen that has nowhere to go costs nothing and never reaches the app's closure.
        //
        // A push-shaped presentation is not asked to find a navigation controller: the core
        // picks it and hands it over, and if there is none the closure is not called at all.
        // There is no second place to look. A modal that is not inside a navigation
        // controller covers the one underneath, and a push onto that one would be on
        // screen to nobody and out of order with what UIKit shows.
        let push: ((UIViewController) -> Bool)?
        switch record.presentation.target {
        case .frontmostScreen:
            push = nil
        case .navigationContainer(let pushOntoContainer):
            guard let navigationContainer = ScreenChain.navigationContainer(for: context) else {
                failNextTurn(
                    record.id,
                    reason: .noNavigationContainer,
                    hint: """
                        \(type(of: context)) is not inside a UINavigationController and does not \
                        hold one, so there is nothing to push onto. Wrap the coordinator in a \
                        NavigationViewCoordinator, or present it modally instead.
                        """,
                    cause: """
                        its presentation (kind: \(record.kind)) pushes onto the navigation \
                        container the core finds for the frontmost screen, and there is none; \
                        the presentation was not called
                        """
                )
                // Handled: the verdict is in, and the queue waits for it to be carried out.
                return true
            }
            push = { viewController in
                if let contextualPush = record.presentation.contextualPush {
                    return contextualPush(navigationContainer, viewController, record.presentationContext)
                }
                return pushOntoContainer(navigationContainer, viewController)
            }
        }

        // A view controller the app supplied is presented as it is; only SwiftUI content
        // is built into one.
        let viewController = record.content.makeViewController(using: record.presentation)
        ScreenLifecycleAttachment.attach(to: viewController, route: record.route, receiver: self)

        routeRecords[index].viewController = viewController
        // The library's own presentations attach synchronously, so by the time `presented`
        // returns the screen is really there. An app's may not have — it can defer,
        // animate, or attach from a completion handler — so it stays `.presenting` until
        // something observes it arrive. Without that distinction the next reconcile would
        // find it attached to nothing and delete it mid-presentation.
        //
        // Asked as "did we build this", not as "what does it call itself": a presentation
        // that declares `.push` and then defers is exactly the case that would be marked
        // live while nothing was on screen.
        routeRecords[index].state = record.isBuiltIn ? .live : .presenting

        // Marked busy *before* control goes to the presentation, not after.
        //
        // A presentation is app code, and app code is allowed to navigate. Marking busy
        // afterwards left a window where anything the presentation did synchronously —
        // including routing again — ran while the queue still believed it was idle.
        //
        // Nothing user-visible was found to break through that window: `resolveContext()`
        // happened to refuse the second screen anyway, because a just-pushed view
        // controller is not in a window yet within the same call stack. That is the
        // accidental protection this whole refactor keeps replacing with a deliberate
        // one, so the ordering is fixed rather than relied upon.
        let id = record.id
        // The pending pass only gets here with the queue free, and a transition begun since
        // is not this screen's to replace.
        guard let token = beginTransition(endingWhen: viewController, recordID: id) else {
            routeRecords[index].state = .pending
            routeRecords[index].viewController = nil
            return false
        }
        #if DEBUG
        presentedRecordCount += 1
        #endif

        if let push {
            guard push(viewController) else {
                // The presentation could not push this screen and has said why in its own
                // report. Nothing was handed to UIKit and nothing will be: waiting out the
                // timeout would only hold the queue and report the same thing twice.
                failNextTurn(
                    id,
                    reason: .notOnScreenAfterPresent,
                    cause: """
                        its push-shaped presentation (kind: \(record.kind)) did not push it \
                        (see the report just before this one)
                        """
                )
                return true
            }
            // What `presented` does for the other target: a run loop hop, then a prompt to
            // look. Not an answer — `markLive` checks the screen is attached.
            DispatchQueue.main.async { [weak self] in self?.markLive(id) }
        } else {
            record.presentation.presented(
                parent: context,
                content: viewController,
                context: record.presentationContext,
                onAppeared: { [weak self] in self?.markLive(id) },
                // The built-in presentations no longer call this, and a custom one is not
                // required to. Disappearance is observed by the probe and re-derived by
                // `reconcile()`; a callback that may never arrive is not something to build
                // on. Wired to a reconcile anyway so a presentation that *does* call it is
                // not simply ignored.
                onDismissed: { [weak self] in self?.reconcile() }
            )
        }
        judgeArrival(of: id, screen: viewController, context: context, token: token)
        return true
    }

    // MARK: - Arrival

    /// Reads UIKit now that the presentation has returned, and decides what the queue is
    /// still waiting for.
    ///
    /// The question is asked of UIKit, not of the presentation: an app's closure cannot say
    /// whether it worked, and one that was never going to would otherwise hold the queue
    /// until the watchdog and then leave its record `.presenting` for good.
    ///
    /// - A screen that is in the hierarchy has arrived. Whether the animation is over is a
    ///   separate question, answered by `awaitEndOfAnimation`.
    /// - A screen of the library's own presentations is in the hierarchy by the time its
    ///   closure returns, because the closure is ours and does nothing else. If it is not,
    ///   it will not be: fail, one run loop turn from now (`failNextTurn`).
    /// - A screen of an app's presentation that is not there yet may be late — the closure
    ///   is allowed to take its time — and from the outside "late" and "never" look the same
    ///   until the wait runs out. The one exception is a screen nobody holds any more: it
    ///   cannot arrive, and `releasedScreenCheck` says so a run loop turn later.
    private func judgeArrival(of id: UUID, screen: UIViewController, context: UIViewController, token: UUID) {
        // The presentation may have navigated, or its screen may have announced itself
        // before it returned. Either already settled this transition, and a screen that
        // announced itself is a screen that arrived.
        guard transitionToken == token,
              let index = routeRecords.firstIndex(where: { $0.id == id }) else { return }

        if screen.isAttachedToHierarchy {
            routeRecords[index].state = .live
            awaitEndOfAnimation(of: screen, context: context, token: token)
            return
        }

        if routeRecords[index].isBuiltIn {
            // No hint about a missing navigation controller: the built-in push has the one
            // the core found before it was called, and says so in `present(at:)` when there
            // is none. Reaching here means something else kept the screen from attaching.
            failNextTurn(id, reason: .notOnScreenAfterPresent)
            return
        }

        releasedScreenCheck(of: id, token: token)
    }

    /// A run loop turn after an app's presentation returned: is anything still holding the
    /// screen it was handed?
    ///
    /// The record's reference is weak, and for SwiftUI content nothing else of ours holds
    /// the view controller the presentation was given. So a presentation that means to
    /// show it later has to keep it, and one that kept nothing has dropped it — which no
    /// amount of waiting can undo. A turn later rather than at the return, because the
    /// caller's own references and the autorelease pool are still alive at the return.
    ///
    /// A screen the app supplied is held by its record, so it never reads as released and
    /// waits out the timeout like any other late one.
    private func releasedScreenCheck(of id: UUID, token: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.transitionToken == token,
                  let index = self.routeRecords.firstIndex(where: { $0.id == id }),
                  self.routeRecords[index].state == .presenting,
                  self.routeRecords[index].viewController == nil else { return }
            self.fail(id, reason: .notOnScreenAfterPresent, hint: """
                Nothing holds the view controller the presentation was given, so it can no \
                longer be shown.
                """)
        }
    }

    /// Asks UIKit to say when the animation is over, if it is running one.
    ///
    /// Only a coordinator that exists counts. Right after a push returns UIKit has often not
    /// started the transition, and `nil` there means "not yet", not "finished" — treating it
    /// as finished is how the next push gets discarded. So with no coordinator the screen's
    /// own appearance, reported by its probe, is still what ends the transition.
    private func awaitEndOfAnimation(of screen: UIViewController, context: UIViewController, token: UUID) {
        guard let coordinator = screen.transitionCoordinator ?? context.transitionCoordinator else { return }
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.endTransition(token)
        }
    }

    /// Takes a screen that never arrived off the books, and says so.
    ///
    /// The record goes, its `onDismiss` runs exactly once — the record is no longer anywhere
    /// a reconcile or a teardown could run it a second time — and the queue moves on. Not
    /// `release(_:)`: that reports a screen *disappearing*, and this one never appeared.
    ///
    /// Reported in release builds too. A route that silently does nothing is the failure
    /// nobody can find.
    ///
    /// The report and the coordinator's callback come first, before anything the app can run
    /// (the cascade into child coordinators, the route's `onDismiss`). For programmer-misuse
    /// failures (`.noNavigationContainer`, `.notOnScreenAfterPresent`) the report asserts in
    /// DEBUG and ends the process, so an `onDismiss` that routes again — and fails again —
    /// cannot get ahead of it and loop before anyone has been told. `.timedOut` logs without
    /// asserting in DEBUG, so a slow or stuck external transition does not kill the process
    /// while developing. The queue is released last, after the app's closures: what they
    /// route goes up through the pass that follows.
    ///
    /// Idempotent: a record that is no longer on the books (a teardown or an unwind took it
    /// first) is not failed, so it is never reported or dismissed twice.
    ///
    /// A screen that arrives after its route failed is no longer watched. Without that it
    /// went on reporting its appearance as the route that had been taken back, and (before it
    /// was a stranger in `records`) could not be closed by `popLast` or `popToRoot`.
    private func fail(_ id: UUID, reason: ScreenPresentationFailure, hint: String = "", cause: String? = nil) {
        guard let index = routeRecords.firstIndex(where: { $0.id == id }) else { return }
        let record = routeRecords.remove(at: index)
        let token = transitionRecordID == id ? transitionToken : nil

        // The screen is no longer ours. One that gets on screen later anyway (a presentation
        // that took longer than the wait) must not go on reporting itself as this route.
        if let viewController = record.viewController {
            detachProbe(from: viewController)
        }

        let what: String
        switch (cause, reason) {
        case (let cause?, _):
            what = cause
        case (nil, .notOnScreenAfterPresent):
            what = "its presentation (kind: \(record.kind)) returned and the screen is not on screen"
        case (nil, .noNavigationContainer):
            what = "there is no navigation container to push it onto"
        case (nil, .timedOut):
            what = "its screen was not on screen \(transitionTimeoutForTesting)s after its presentation was started"
        }
        PresentationMisuse.report("""
            Stinsen: route \(record.route) failed to appear: \(what). It was removed and its \
            onDismiss ran; nothing was shown. \(hint)
            """, assertInDebug: reason != .timedOut)
        lifecycleAware?.screenDidFailToAppear(record.route, reason: reason)

        cascadeTeardown(record)
        record.onDismiss?()
        record.child?.parent = nil
        #if DEBUG
        trackClosed(record, reason: String(describing: reason))
        #endif

        if let token { endTransition(token) }
    }

    /// Takes this host's probe off a screen it has stopped watching.
    ///
    /// Only a probe: a library container reports for itself and cannot be told to stop, but
    /// a container is not what an app's presentation hands over late.
    private func detachProbe(from viewController: UIViewController) {
        guard let probe = ScreenProbe.attached(to: viewController, receiver: self) else { return }
        // Taking the probe off is not the screen going away: spend its report so the
        // probe's `didMove(toParent: nil)` does not announce a departure that never was.
        _ = probe.claimDisappearanceReport()
        probe.willMove(toParent: nil)
        probe.view.removeFromSuperview()
        probe.removeFromParent()
    }

    /// `fail`, one run loop turn from now.
    ///
    /// For a verdict reached on the same call stack as the `route(...)` that asked for the
    /// screen. Carrying it out there ran the teardown cascade and the route's `onDismiss`
    /// *inside* `route(...)`, before it returned: a child coordinator it handed back had not
    /// been given its parent yet, and a route the caller chained onto that child afterwards
    /// landed on a host the cascade had already emptied, so its `onDismiss` never ran. A turn
    /// later the caller has finished, and the cascade takes the chained routes with it.
    ///
    /// The record stays on the books until then, held as `.presenting` so that a read or a
    /// reconcile in between neither presents it again nor takes it for a screen that went
    /// away. The queue waits for it: whatever was recorded behind it is not shown ahead of a
    /// route that is about to be taken back.
    ///
    /// If the record has been taken off the books another way by then, there is nothing left
    /// to fail; the queue is released and that is all.
    private func failNextTurn(_ id: UUID, reason: ScreenPresentationFailure, hint: String = "", cause: String? = nil) {
        guard let index = routeRecords.firstIndex(where: { $0.id == id }) else { return }
        routeRecords[index].state = .presenting

        // Another transition's token is left alone: the queue is held either way, and that
        // one's own end releases it.
        let token: UUID?
        if transitionRecordID == id, let current = transitionToken {
            token = current
        } else {
            token = beginTransition(endingWhen: nil, recordID: id)
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let index = self.routeRecords.firstIndex(where: { $0.id == id }) {
                if self.routeRecords[index].viewController?.isAttachedToHierarchy == true {
                    // It got there after all, so there is nothing to fail. Its own
                    // appearance (or the watchdog) ends the transition.
                    self.routeRecords[index].state = .live
                    return
                }
                self.fail(id, reason: reason, hint: hint, cause: cause)
            }
            if let token { self.endTransition(token) }
        }
    }

    // MARK: - Serialising transitions

    /// Takes the queue for a transition, or returns `nil` when someone else already has it.
    ///
    /// An existing token is never replaced: that dropped the completion of the transition it
    /// stood for, and the screen it was waiting to see arrive no longer ended anything.
    @discardableResult
    private func beginTransition(
        endingWhen screen: UIViewController?,
        recordID: UUID? = nil,
        completion: (() -> Void)? = nil
    ) -> UUID? {
        guard transitionToken == nil else { return nil }
        let token = UUID()
        transitionToken = token
        transitionScreen = screen
        transitionRecordID = recordID
        transitionCompletion = completion
        DispatchQueue.main.asyncAfter(deadline: .now() + transitionTimeoutForTesting) { [weak self] in
            guard let self, self.transitionToken == token else { return }
            // The safety net, and not by itself a verdict: a screen that is on screen
            // arrived, whoever failed to say so, and only one that is not is a failure.
            if self.failIfStillAbsent() {
                #if DEBUG
                Self.watchdogStats["failedAbsent", default: 0] += 1
                #endif
                return
            }
            #if DEBUG
            Self.watchdogStats["released", default: 0] += 1
            print("""
                Stinsen: a transition never reported completion within \
                \(self.transitionTimeoutForTesting)s; releasing the queue so navigation can \
                continue. This is not a failed route: a screen that did not arrive is reported \
                as one. A container that does not forward appearance callbacks is the \
                usual cause.
                """)
            #endif
            self.endTransition(token)
        }
        return token
    }

    /// For the watchdog: the screen the transition was waiting for, if it never got there.
    ///
    /// Returns whether it failed the screen — which also ends the transition, so the caller
    /// has nothing left to do. A screen that is up by now is promoted instead; that is the
    /// presentation that attached late, and into a container that said nothing.
    private func failIfStillAbsent() -> Bool {
        guard let id = transitionRecordID,
              let index = routeRecords.firstIndex(where: { $0.id == id }),
              routeRecords[index].state == .presenting else { return false }
        if routeRecords[index].viewController?.isAttachedToHierarchy == true {
            routeRecords[index].state = .live
            return false
        }
        fail(id, reason: .timedOut)
        return true
    }

    private func endTransition(_ token: UUID) {
        guard transitionToken == token else { return }
        transitionToken = nil
        transitionScreen = nil
        transitionRecordID = nil

        // Before `presentPendingRecords`, not after: a completion that routes — "close
        // this, then open that" — records its screen here, and the pending pass that
        // follows is what puts it up. Running it afterwards would leave that screen
        // waiting for an unrelated event to come along and flush the queue.
        let completion = transitionCompletion
        transitionCompletion = nil
        completion?()

        let waiters = idleWaiters
        idleWaiters = []
        waiters.forEach { $0() }

        wake(.transitionEnded)
    }

    /// Runs `action` when this host has no transition in flight: now if it has none, from
    /// the end of the current one otherwise.
    private func whenIdle(_ action: @escaping () -> Void) {
        guard transitionToken != nil else {
            action()
            return
        }
        idleWaiters.append(action)
    }

    /// The UIKit transition that is still running under this host's screens, if any.
    ///
    /// Not the same question as `hasActiveTransition`: the host counts a transition as over
    /// when the screen it waited for has arrived, and UIKit goes on reporting the
    /// navigation container as transitioning for a moment after that.
    private var runningUIKitTransition: UIViewControllerTransitionCoordinator? {
        base?.transitionCoordinator ?? base?.navigationController?.transitionCoordinator
    }

    /// Runs `action` once none of `hosts` has a transition in flight, and UIKit has finished
    /// the ones it was running under them.
    ///
    /// The wait is in two halves, the host's own transition and then UIKit's
    /// (`afterUIKitSettles`), and a host may have taken a token again by the time the second is
    /// over, so the first is checked again after it.
    static func afterTransitions(of hosts: [NavigationHost], then action: @escaping () -> Void) {
        if let busy = hosts.first(where: \.hasActiveTransition) {
            busy.whenIdle { afterTransitions(of: hosts, then: action) }
            return
        }
        afterUIKitSettles(of: hosts) {
            if hosts.contains(where: \.hasActiveTransition) {
                afterTransitions(of: hosts, then: action)
            } else {
                action()
            }
        }
    }

    /// Promotes a record once there is something on screen for it to be live *as*.
    ///
    /// A presentation's `onAppeared` is not evidence of that. The built-in ones hop a run
    /// loop turn and call it unconditionally, and a custom one may call it whenever it
    /// likes — so taking it at face value marked a screen live while it was attached to
    /// nothing, and the next reconcile duly deleted the record and ran its `onDismiss`
    /// while the presentation was still on its way. That defeated `.presenting` one run
    /// loop turn after it was set, which is the whole reason the state exists.
    ///
    /// The callback is therefore treated as a prompt to look, not as an answer. A
    /// presentation that attaches later is promoted by `settlePresentingRecords()` instead.
    private func markLive(_ id: UUID) {
        guard let index = routeRecords.firstIndex(where: { $0.id == id }) else { return }
        guard routeRecords[index].state != .live else { return }
        guard routeRecords[index].viewController?.isAttachedToHierarchy == true else { return }
        routeRecords[index].state = .live
    }

    /// The view controller a new screen should be presented from: the frontmost screen
    /// this coordinator can see, or `nil` if now is not the moment.
    ///
    /// Re-derived per presentation rather than remembered. The remembered version was
    /// the reason a coordinator could present onto a view controller that had already
    /// gone away.
    ///
    /// **Returning `nil` defers rather than drops.** Two navigation calls in the same
    /// run loop tick — "dismiss this, then open that" — used to work by accident: each
    /// stack level had its own presentation controller that could not act until its view
    /// controller had been introspected, which happened to be after the previous
    /// transition. With one host that accident is gone, and UIKit simply discards a
    /// `pushViewController` issued mid-transition. So the wait is explicit now, and the
    /// screen that finishes arriving wakes the queue through its own probe.
    func presentationContext() -> UIViewController? {
        guard case .ready(let context) = resolveContext() else { return nil }
        return context
    }

    private enum ContextResult {
        /// Ready to present from.
        case ready(UIViewController)
        /// A transition is in flight. Try again in a moment.
        case busy
        /// Nothing is on screen. Wait to be told, rather than polling.
        case unavailable
    }

    private func resolveContext() -> ContextResult {
        guard let base else { return .unavailable }
        // The *frontmost* screen is the one that matters, not the anchor. Asking the
        // anchor goes wrong the moment anything is pushed over it: UIKit takes a covered
        // screen's view out of the window, so an anchor-based check would read "nowhere
        // to present" from the second navigation onwards — permanently.
        let context = ScreenChain.walk(from: base).last ?? base
        // Busy before on-screen, in that order: a screen in the middle of being
        // presented has no window *yet*, and calling that "unavailable" would drop the
        // wake (`wakeWhenBusyContextSettles()`) that is the only thing waiting for it.
        if isTransitioning(context) { return .busy }
        // A screen arriving that we did not start — the app's own push, or another
        // coordinator's onto the same navigation controller — was expected to land here
        // and strand: `.unavailable` means "wait to be told", and the wake-ups are our own
        // screens' probes, which that screen does not have. It does not strand, because
        // `isTransitioning` above sees the transition through the shared navigation
        // controller and waits for its end instead. Tried to construct a case where the
        // window check is reached with a foreign screen still on its way and could not, so
        // there is no extra branch here for one.
        guard context.viewIfLoaded?.window != nil else { return .unavailable }
        return .ready(context)
    }

    private func isTransitioning(_ context: UIViewController) -> Bool {
        // `transitionCoordinator` reads through to the nearest ancestor that is running
        // a transition, so this one question covers a push in flight, a presentation in
        // flight, and an interactive gesture that has not resolved.
        context.transitionCoordinator != nil
            || context.isBeingPresented
            || context.isBeingDismissed
            || context.presentedViewController?.isBeingDismissed == true
    }

    // MARK: - Unwinding

    /// Rewinds to the screen at `keepingFirst - 1`, or to `base` when that is 0.
    ///
    /// Positions appear here and nowhere else: they are resolved from identity by the
    /// caller, used inside this one operation, and discarded. That is the distinction
    /// the whole refactor turns on — an index computed and spent immediately is fine, an
    /// index stored and reused is what goes stale.
    ///
    /// **Push and presentation mix freely, and depth does not matter.** A stack is
    /// always "navigation run → presentation boundary → navigation run → …", and
    /// everything above a presentation boundary lives inside that modal's world. So
    /// dismissing the *lowest* boundary in range takes everything above it with it, and
    /// with no custom presentations involved the whole unwind is two UIKit calls
    /// regardless of depth:
    ///
    ///     base(nav1) → push A → push B → present C(nav2) → push D → present E
    ///     popToRoot: ① dismiss from C's presenter (C, D, E)  ② pop nav1 to base (A, B)
    ///
    /// The order is not a preference:
    ///
    /// 1. **Dismiss first, pop second.** A presented C whose presenter is B cannot
    ///    survive B being pulled out of the hierarchy first — that is the
    ///    "presenting view controller is not in the window hierarchy" family of breakage.
    /// 2. **Dismiss from the boundary's `presentingViewController`, not from `base`.**
    ///    If `base` is not the actual presenter, where `dismiss()` gets forwarded is
    ///    ambiguous.
    /// 3. **Ride the dismiss transition to pop.** Animating both overlaps them;
    ///    popping after the dismiss completes flashes the intermediate screen for a
    ///    frame. Popping *underneath* the outgoing modal shows one transition.
    /// - Note: assumes the caller has already reconciled — every entry point does,
    ///   because `count` has to be resolved against the same array this operates on.
    func unwind(keepingFirst count: Int, animated: Bool, recordsClose: Bool = false, completion: (() -> Void)? = nil) {
        let current = records
        guard count < current.count else {
            // Nothing left on the books to close, but a close of this host's own may still be
            // coming off UIKit (a child's `dismissCoordinator` this host is carrying out). The
            // books being empty is not the screens being gone, so the completion waits for that
            // transition and for UIKit to finish it.
            if let completion, transitionToken != nil {
                Self.afterTransitions(of: [self], then: completion)
            } else if let completion {
                // Not before the call returns, whatever there is or is not to wait for.
                DispatchQueue.main.async { completion() }
            }
            return
        }
        let keep = max(0, count)
        let removed = Array(current[keep...])

        // A close `popLast` / `popToRoot` began is under way until its completion is called, and
        // its screens are taken out of `closingScreens` before the caller's own closure runs, so a
        // close asked for from inside it is after the end. Wrapped here once, whichever path
        // below ends up calling it.
        var finish = completion
        let taken = recordsClose ? removed.compactMap(\.viewController) : []
        if !taken.isEmpty {
            taken.forEach(closingScreens.add)
            let caller = completion
            var ended = false
            finish = { [weak self] in
                guard !ended else { return }
                ended = true
                taken.forEach { self?.closingScreens.remove($0) }
                caller?()
            }
        }

        // Only what was recorded is dropped from the books and reported: a screen this
        // coordinator did not open has no `onDismiss` and no child to tell.
        let removedIDs = Set(removed.map(\.id))
        let recorded = removed.filter { record in routeRecords.contains { $0.id == record.id } }
        routeRecords.removeAll { removedIDs.contains($0.id) }

        let target = keep > 0 ? current[keep - 1].viewController : base

        // A transition of this host is in flight: the screens come off UIKit when it ends
        // (`closeWhenIdle`). Closing them now is what used to overwrite the transition's
        // token, and with it the completion of the route that was still arriving.
        if transitionToken != nil {
            release(recorded)
            closeWhenIdle(removed: removed, downTo: target, animated: animated, completion: finish)
            return
        }

        // Closing animates too, so it holds the queue like any other transition. That is
        // what makes "pop, then open that" work: the second call records its screen
        // immediately and it goes up when the pop is done.
        //
        // The bottom-most screen is what the queue waits for. It is the one whose
        // dismissal drives the animation the user sees — the ones above it are inside it
        // and go with it — so its disappearance is when this is over.
        //
        // Only if it is on screen to begin with. A screen that is not in a window sends no
        // `viewDidDisappear` when it goes, so waiting for one holds the queue until the
        // watchdog and delivers the completion three seconds late — which is not "after it
        // closed", it is just late. Nothing is animating in that case, so there is nothing
        // to wait for.
        //
        // And only if this host is the one who will hear about it. A screen nobody here
        // opened has no probe, so its departure is never announced to us and the wait
        // would run to the watchdog just the same.
        let departing = removed.first?.viewController
        let isObserved = departing.map {
            ScreenLifecycleAttachment.attached(to: $0, receiver: self) != nil
        } ?? false
        guard departing?.viewIfLoaded?.window != nil, isObserved else {
            // Read before the teardown: a transition already running under these screens (a
            // child's pop on the same navigation controller) is still running when the books
            // are cleared, and "closed" is when UIKit has finished it, not when it was asked.
            let uikitBusy = runningUIKitTransition != nil
            performTeardown(of: removed, downTo: target, animated: animated)
            release(recorded)
            // And after it: an animated close of a screen in the window starts a UIKit transition
            // of its own, which is what "closed" is waiting for just the same. A screen that is not
            // in a window starts none, so that one still runs the completion at once.
            let running: () -> UIViewControllerTransitionCoordinator? = { [self] in
                runningCloseTransition(departing: departing, target: target)
            }
            if let finish, uikitBusy || running() != nil {
                Self.afterSettles(watching: running, then: finish)
            } else if let finish {
                // A turn later, not before the call returns.
                DispatchQueue.main.async { finish() }
            }
            wake(.unwindFinished)
            // A route the completion records is waiting for the screens that are left to settle,
            // and right after a pop the one it goes onto is often not in a window yet. A screen
            // this host observes says when it arrives (`wake(.screenAppeared)`); one it does not
            // is looked at once, after the completion and the UIKit transition above (queued
            // behind them, so the route the completion recorded is there to be seen).
            if !isObserved { wakeWhenClosedScreensSettle(departing: departing, target: target) }
            return
        }

        beginTransition(endingWhen: departing, completion: finish)
        performTeardown(of: removed, downTo: target, animated: animated)

        // A UIKit transition under the close (the push of a screen of a child, say) already used up the
        // container's one `.covered` disappear, so no `viewDidDisappear` is left to end the queue. When
        // UIKit is done, end it if the screen is really gone; a coordinator that was only the push's
        // is waited out again by `afterSettles`. A screen still up when no UIKit transition is left has not
        // left at all, so there is no later signal to wait for: that case is the watchdog's.
        if let departing, runningCloseTransition(departing: departing, target: target) != nil {
            Self.afterSettles(
                watching: { [weak self] in self?.runningCloseTransition(departing: departing, target: target) },
                then: { [weak self] in
                    guard departing.parent == nil, departing.presentingViewController == nil else { return }
                    self?.endTransitionOnDeparture(of: departing)
                }
            )
        }

        release(recorded)
    }

    /// Whether `popLast` / `popToRoot` asked to keep `count` screens would close nothing but what
    /// an earlier `popLast` / `popToRoot` that is not over yet already took. Then the call is a
    /// repeat of that close and its action is let go; with nothing to close from the start it is
    /// not, and `unwind` runs the action once. Call after `reconcile()`, with the same `count`
    /// as `unwind`.
    func closeIsAlreadyUnderWay(keepingFirst count: Int) -> Bool {
        guard closingScreens.count > 0 else { return false }
        let current = records
        return current[min(max(0, count), current.count)...].allSatisfy { record in
            record.viewController.map(closingScreens.contains) ?? false
        }
    }

    /// The transition a close of `departing` down to `target` started, if one is still running.
    private func runningCloseTransition(
        departing: UIViewController?,
        target: UIViewController?
    ) -> UIViewControllerTransitionCoordinator? {
        if let hosted = runningUIKitTransition { return hosted }
        for screen in [departing, target] {
            if let transition = screen?.transitionCoordinator ?? screen?.navigationController?.transitionCoordinator {
                return transition
            }
        }
        return nil
    }

    /// Looks at the queue once, when the transition a close of screens this host does not hear
    /// started has ended. A screen of the app's own with no probe says nothing when it arrives:
    /// it waits for its next event (`didAppear`, `didShow`) after this one look, as the 50ms
    /// timer this replaced did (it looked once and stopped; measured progressed 0). No new deadline.
    private func wakeWhenClosedScreensSettle(departing: UIViewController?, target: UIViewController?) {
        Self.afterSettles(
            watching: { [weak self] in self?.runningCloseTransition(departing: departing, target: target) },
            then: { [weak self] in self?.wake(.closeSettled) }
        )
    }

    /// Takes `removed` off UIKit once this host's transition is over, and runs `completion`
    /// when they are gone.
    ///
    /// The half of `unwind` that waits: the books and the `onDismiss` calls have already been
    /// done inside the call. The queue is taken the moment the transition ends
    /// (`queueBehindTransition` runs inside `endTransition`, ahead of the pending pass), so a
    /// route recorded after the close does not go up before the screens it was meant to follow
    /// have come down; the take is then kept across `afterUIKitSettles`.
    ///
    /// Waits for this host's own transition only, not for those of hosts below it: a child's
    /// transition is that child's to finish, and the close is the parent's.
    private func closeWhenIdle(
        removed: [RouteRecord],
        downTo target: UIViewController?,
        animated: Bool,
        completion: (() -> Void)?
    ) {
        // Held strongly until then: the records keep their screens weakly, and a screen
        // nothing else holds would be gone before there was anything to take off.
        let screens = removed.compactMap(\.viewController)
        queueBehindTransition { [weak self] in
            guard let self else { return }
            let hold = self.beginTransition(endingWhen: nil)
            Self.afterUIKitSettles(of: [self]) { [weak self] in
                guard let self else { return }
                _ = screens
                let departing = removed.first?.viewController
                let isObserved = departing.map {
                    ScreenLifecycleAttachment.attached(to: $0, receiver: self) != nil
                } ?? false
                // The hold can be gone if the watchdog ran out first; then there is no
                // transition to hang the completion on, and it runs as soon as the screens
                // have been asked to go.
                if let hold, self.transitionToken == hold,
                   departing?.viewIfLoaded?.window != nil, isObserved {
                    self.transitionScreen = departing
                    self.transitionCompletion = completion
                    self.performTeardown(of: removed, downTo: target, animated: animated)
                    return
                }
                self.performTeardown(of: removed, downTo: target, animated: animated)
                completion?()
                if let hold { self.endTransition(hold) }
                if !isObserved, self.routeRecords.contains(where: { $0.state == .pending }) {
                    self.wakeWhenClosedScreensSettle(departing: departing, target: target)
                }
            }
        }
    }

    /// Runs `work` once this host has no transition in flight, with the host still free at that
    /// point: a waiter ahead in the same drain may have taken it again, and then this one goes
    /// back to waiting.
    private func queueBehindTransition(_ work: @escaping () -> Void) {
        whenIdle { [weak self] in
            guard let self else { return }
            guard self.transitionToken == nil else {
                self.queueBehindTransition(work)
                return
            }
            work()
        }
    }

    /// Runs `action` a run loop turn from now, and once UIKit has finished whatever it is
    /// running under the screens of `hosts`.
    ///
    /// The turn is not a preference. The end of a host's transition is announced from inside
    /// the very appearance callback that completes it, and a screen cannot be removed from
    /// inside the callback that says it arrived.
    private static func afterUIKitSettles(of hosts: [NavigationHost], then action: @escaping () -> Void) {
        afterSettles(watching: { hosts.lazy.compactMap(\.runningUIKitTransition).first }, then: action)
    }

    /// `afterUIKitSettles` for a transition the caller finds itself rather than through a host:
    /// runs `action` a run loop turn from now, and once `running` has nothing left to report.
    ///
    /// `running` is read again after each transition it names has ended, because UIKit can
    /// still report the container as transitioning from inside that transition's completion.
    static func afterSettles(
        watching running: @escaping () -> UIViewControllerTransitionCoordinator?,
        then action: @escaping () -> Void
    ) {
        DispatchQueue.main.async {
            guard let current = running() else {
                action()
                return
            }
            // A coordinator that cannot take a completion has nothing to wait on.
            let queued = current.animate(alongsideTransition: nil) { _ in
                afterSettles(watching: running, then: action)
            }
            if !queued { action() }
        }
    }

    /// Takes the screens down, newest first, collapsing runs of built-in presentations
    /// into a single UIKit call.
    ///
    /// An app's own presentations are stepped through one at a time because their teardown
    /// is the app's own code — a reverse hero animation, its own cleanup — and skipping it
    /// is not an optimisation, it is a bug. With none of them in range the whole thing is
    /// one run, which is the common case.
    ///
    /// "Ours" is decided by `isBuiltIn`, never by the declared `kind`. Reading the
    /// declaration meant an app presentation that called itself `.push` was collapsed into
    /// a `popToViewController` and never saw its own `dismiss` closure at all.
    private func performTeardown(
        of removed: [RouteRecord],
        downTo target: UIViewController?,
        animated: Bool
    ) {
        guard base != nil else { return }

        var index = removed.count - 1
        while index >= 0 {
            if !removed[index].isBuiltIn {
                if let viewController = removed[index].viewController {
                    removed[index].presentation.dismissed(
                        viewController: viewController,
                        context: PresentationContext(animated: animated, isRestoring: false)
                    )
                }
                index -= 1
                continue
            }

            var runStart = index
            while runStart >= 0 && removed[runStart].isBuiltIn {
                runStart -= 1
            }
            let anchor = runStart >= 0 ? removed[runStart].viewController : target
            collapseBuiltInRun(
                Array(removed[(runStart + 1)...index]),
                downTo: anchor,
                animated: animated
            )
            index = runStart
        }
    }

    /// One presentation dismiss plus one navigation pop, in that order, for a run of
    /// built-in screens.
    private func collapseBuiltInRun(
        _ run: [RouteRecord],
        downTo target: UIViewController?,
        animated: Bool
    ) {
        guard let anchor = target ?? base else { return }
        let anchorContainer = outermostContainer(of: anchor)

        // The lowest screen in range that lives outside the anchor's presentation world
        // is the boundary: everything above it is inside the same modal and goes with it.
        let boundary = run
            .compactMap(\.viewController)
            .map(outermostContainer(of:))
            .first { $0 !== anchorContainer }

        let pop = navigationPop(downTo: anchor)

        guard let boundary, let presenter = boundary.presentingViewController else {
            pop?(animated)
            return
        }

        presenter.dismiss(animated: animated)
        if let coordinator = presenter.transitionCoordinator {
            coordinator.animate(alongsideTransition: { _ in pop?(false) })
        } else {
            pop?(false)
        }
    }

    /// A closure that pops `anchor`'s navigation controller back to it, or `nil` when
    /// there is nothing above it to remove.
    ///
    /// Checks the navigation controller `anchor` sits in first, then one it holds
    /// (`containedNavigationController`) — matching `ScreenChain.navigationContainer(for:)`:
    /// a `CoordinatorNavigationViewController` whose `customize(_:)` wraps its root in a
    /// navigation container, or a modal holding one, puts its pushes into that inner stack
    /// and rewinds it to its root here.
    private func navigationPop(downTo anchor: UIViewController) -> ((Bool) -> Void)? {
        if let navigation = anchor.navigationController,
           let entry = anchor.navigationStackEntry,
           let index = navigation.viewControllers.firstIndex(of: entry),
           index < navigation.viewControllers.count - 1 {
            return { animated in
                navigation.popToViewController(entry, animated: animated)
            }
        }
        if let navigation = anchor.containedNavigationController,
           navigation.viewControllers.count > 1 {
            return { animated in
                navigation.popToRootViewController(animated: animated)
            }
        }
        return nil
    }

    /// The outermost container a view controller sits in — the thing that would have
    /// been presented, rather than the screen inside it.
    ///
    /// Comparing these is how a push is told from a presentation without asking the
    /// presentation what it is: two screens in the same container are in the same
    /// navigation world, and one in a different container got there across a
    /// presentation boundary.
    private func outermostContainer(of viewController: UIViewController) -> UIViewController {
        var current = viewController
        while let parent = current.parent {
            current = parent
        }
        return current
    }
}

// MARK: - Lifecycle

extension NavigationHost: ScreenLifecycleReceiver {

    private var lifecycleAware: (any CoordinatorLifecycleAware)? {
        owner as? any CoordinatorLifecycleAware
    }

    func screenLifecycleDidObserve(
        _ event: ScreenLifecycleEvent,
        observation: any ScreenLifecycleObservation,
        route: RouteKey,
        host viewController: UIViewController,
        animated: Bool
    ) {
        switch event {
        case .willAppear:
            lifecycleAware?.screenWillAppear(route, viewController: viewController, animated: animated)
        case .didAppear:
            markLive(viewController)
            // A screen arriving is the wake-up for anything recorded while it was on its
            // way — including the anchor itself, which is how routing before the first
            // render eventually renders.
            endTransitionOnArrival(of: viewController)
            wake(.screenAppeared)
            lifecycleAware?.screenDidAppear(route, viewController: viewController, animated: animated)
        case .willDisappear:
            lifecycleAware?.screenWillDisappear(route, viewController: viewController, animated: animated)
            reportDismissalWhenOver(observation: observation, of: viewController, route: route)
        case .didDisappear(let reason):
            if reason == .dismissed, !animated, viewController.isBeingDismissed {
                if let coordinator = viewController.transitionCoordinator {
                    // UIKit may remove the screens above this one without sending their
                    // didDisappear callbacks. Keep this host alive through the transition
                    // so the finished hierarchy can release their route records as well.
                    coordinator.animate(alongsideTransition: nil) { [self] context in
                        guard !context.isCancelled else { return }
                        DispatchQueue.main.async { [self] in reconcile() }
                    }
                } else {
                    // Fallback assumes a nonanimated dismissal detaches on the next turn;
                    // a nil-coordinator fixture is needed to verify that timing.
                    DispatchQueue.main.async { [self] in reconcile() }
                }
            }
            noteDisappearance(
                observation: observation,
                of: viewController,
                route: route,
                reason: reason
            )
        }
    }

    private func markLive(_ viewController: UIViewController) {
        guard let index = routeRecords.firstIndex(where: { $0.viewController === viewController }) else { return }
        routeRecords[index].state = .live
    }

    /// Releases the queue now that the screen it was waiting for has arrived.
    ///
    /// Deliberately not tied to `transitionCoordinator`. Riding it works for a push but
    /// not for a presentation — a completion registered from `viewDidAppear` there is
    /// simply never called (measured), and the queue then sat until the watchdog. So the
    /// arrival itself is the signal. UIKit still reports the screen as `isBeingPresented`
    /// for a moment afterwards (about 0.2 s after a non-animated present, measured); a route
    /// asked for in that moment finds the context busy with a `transitionCoordinator`, and
    /// `wakeWhenBusyContextSettles()` rides its completion (measured: hooked, never the
    /// coordinator-less branch; R16SignalSourceTests.testModalThenNextRoute_*). There is no
    /// retry behind it.
    private func endTransitionOnArrival(of viewController: UIViewController) {
        guard viewController === transitionScreen, let token = transitionToken else { return }
        endTransition(token)
    }

    /// Releases the queue now that the screen it was waiting to see go has gone.
    ///
    /// The mirror of `endTransitionOnArrival`, and for the same reason. Closing was the
    /// one side of this that had no signal: `beginTransition(endingWhen: nil)` gave the
    /// queue nothing to wait for, so it fell back on the teardown reporting itself.
    /// The teardown cannot report itself — `performTeardown` hands the dismissal to a
    /// closure the app wrote and has no way to know what it did, let alone when it
    /// finished. It duly returned as soon as it had *asked* for the screen to go, which
    /// for an animated dismissal is the beginning of the transition rather than its end.
    ///
    /// So the disappearance is the signal, exactly as the arrival is on the other side.
    private func endTransitionOnDeparture(of viewController: UIViewController) {
        guard viewController === transitionScreen, let token = transitionToken else { return }
        endTransition(token)
    }

    /// Hears a presented screen being closed from outside, without waiting for the probe's
    /// `viewDidDisappear`.
    ///
    /// UIKit runs a host's own `viewDidDisappear` *before* it forwards the callback to the
    /// host's children, so a host that sheds its descendants there (the library's
    /// `PrndHostingController` does, when it is dismissed) takes the probe away before the
    /// probe can hear it. The probe's `viewWillDisappear` does arrive, and the transition
    /// coordinator's completion is the one signal UIKit gives that the closing is over —
    /// neither needs a presentation controller delegate, which is the app's and the
    /// library's to own.
    ///
    /// Only the host's own `isBeingDismissed`: a screen that merely sits under something
    /// being dismissed is not shedding anything, and still reports through its probe.
    ///
    /// Reported once: this goes through `noteDisappearance`, whose `claimDisappearanceReport`
    /// refuses a second report for the same observation (a probe that did hear it claims
    /// first), and `onDismiss` is only ever run by `release`, `fail` and `unwind`, each of
    /// which has taken the record off `routeRecords` before calling it.
    private func reportDismissalWhenOver(
        observation: any ScreenLifecycleObservation,
        of viewController: UIViewController,
        route: RouteKey
    ) {
        guard viewController.isBeingDismissed else { return }
        guard let coordinator = viewController.transitionCoordinator else {
            // No hop here instead: on `willDisappear` an animated dismissal still reads as
            // attached, so a check made now would find nothing to report and only look
            // like it had covered the case. The screen is reconciled on the next
            // navigation or lifecycle event, as before.
            #if DEBUG
            print("""
                Stinsen: \(route) is being dismissed with no transition coordinator, so its \
                closing is noticed on the next navigation rather than when it ends.
                """)
            #endif
            return
        }
        // `observation` is held strongly: the probe may already have been shed by the time
        // this runs, and all it is needed for is the claim.
        coordinator.animate(alongsideTransition: nil) { [weak self, weak viewController] context in
            // Cancelled is a drag let go of halfway: the screen is staying. UIKit sends
            // `viewWillAppear` again, and the probe is still there for the next attempt.
            guard !context.isCancelled, let viewController else { return }
            // One turn later, and only if nothing holds the screen any more. The completion
            // can come while a screen under a chain of dismissed ones still reads as
            // attached; reporting then would reconcile nothing and put a probe back on a
            // screen that is leaving. If it still reads as attached the report is simply not
            // made, and the next navigation settles it as it did before.
            //
            // `viewController` is held strongly across the hop. Nothing of ours holds a
            // SwiftUI screen (see `releasedScreenCheck`), so a weak reference here could be
            // gone by the time the turn comes and the report would go with it.
            DispatchQueue.main.async { [weak self] in
                guard let self, !viewController.isAttachedToHierarchy else { return }
                self.noteDisappearance(
                    observation: observation,
                    of: viewController,
                    route: route,
                    reason: .dismissed
                )
            }
        }
    }

    private func noteDisappearance(
        observation: any ScreenLifecycleObservation,
        of viewController: UIViewController,
        route: RouteKey,
        reason: ScreenDisappearReason
    ) {
        // `.covered` means the screen is still on the stack — something is merely on top
        // of it — so it is not a disappearance to be claimed, and reconciling on it
        // would be pure churn.
        guard reason != .covered else {
            lifecycleAware?.screenDidDisappear(route, viewController: viewController, reason: reason)
            return
        }
        if observation.claimDisappearanceReport() {
            lifecycleAware?.screenDidDisappear(route, viewController: viewController, reason: reason)
        }
        endTransitionOnDeparture(of: viewController)
        reconcile()
    }
}
