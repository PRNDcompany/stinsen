import UIKit

/// Reads the screens currently stacked above a coordinator's base view controller,
/// in the order the user would go back through them.
///
/// The single place the hierarchy is walked, so that "what is on screen", "where do we
/// present from" and "what are we about to close" cannot disagree — if they could, the
/// coordinator would be back to holding a second opinion about a tree UIKit already owns.
///
/// One holdout remains: `CoordinatorMemoryLeakDetector` walks presentations of its own.
@MainActor
enum ScreenChain {

    /// Every screen above `base`, nearest first.
    ///
    /// Containers (`UINavigationController`, `UITabBarController`) are **not** included:
    /// they are not screens, they hold screens, and emitting them would make membership
    /// checks match things the coordinator never presented.
    static func walk(from base: UIViewController) -> [UIViewController] {
        var out: [UIViewController] = []
        var visited = Set<ObjectIdentifier>([ObjectIdentifier(base)])
        var cursor = base

        // Terminates because every iteration must emit at least one previously unseen
        // view controller, and `visited` only grows.
        while true {
            let countBefore = out.count

            // Screens pushed after the cursor inside the same navigation controller.
            if let nav = cursor.navigationController,
               let entry = cursor.navigationStackEntry,
               let index = nav.viewControllers.firstIndex(of: entry) {
                append(nav.viewControllers.dropFirst(index + 1), to: &out, visited: &visited)
                cursor = nav.viewControllers.last ?? cursor
            }

            // Checked after the branch above rather than instead of it: a screen can
            // both sit in a navigation controller and hold one, and after that branch
            // the cursor has moved to the topmost screen — which is the one that might
            // be holding it.
            if let nav = cursor.containedNavigationController {
                // A navigation controller the cursor *holds* rather than sits in.
                //
                // This is what a SwiftUI `NavigationView` looks like from UIKit: hosting
                // a `NavigationView` gives you a `UIHostingController` with the
                // `UINavigationController` as its child, so `cursor.navigationController`
                // is nil and the screens inside are invisible from above. Presenting a
                // coordinator wrapped in a `NavigationView` and then pushing is exactly
                // this shape, and without descending the push would target no navigation
                // controller at all and silently do nothing.
                append(nav.viewControllers, to: &out, visited: &visited)
                cursor = nav.viewControllers.last ?? cursor
            }

            // Then whatever is presented on top of it. `presentedViewController` reads
            // through ancestors, so asking the cursor is enough even when the
            // presentation was made by a container above it.
            if let presented = cursor.presentedViewController {
                if let nav = presented as? UINavigationController {
                    // Unwrap: the container is not a screen, its contents are.
                    append(nav.viewControllers, to: &out, visited: &visited)
                    cursor = nav.viewControllers.last ?? presented
                } else {
                    append([presented], to: &out, visited: &visited)
                    cursor = presented
                }
            }

            if out.count == countBefore { return out }
        }
    }

    /// The navigation controller a push belongs on, given the frontmost screen.
    ///
    /// The one place that rule is written. A presentation that pushes is handed the result
    /// instead of looking for a navigation controller itself, so "where does a push go" has
    /// one answer for the built-in `.push` and for every custom one.
    ///
    /// The rule is the navigation controller the frontmost screen **sits in**, or else the
    /// one it **holds**. The second is what a SwiftUI `NavigationView` looks like from UIKit
    /// (see `walk(from:)`): a hosting controller with the `UINavigationController` as its
    /// child, so the hosting controller itself has no `navigationController`. Sitting in one
    /// wins over holding one, for the same reason it does in `walk(from:)`.
    ///
    /// `nil` means the frontmost screen has no navigation controller — a modal that is not
    /// wrapped in one, say. There is deliberately no looking further: not at the anchor's,
    /// not at a screen underneath. A push onto a navigation controller the modal covers
    /// would arrive where nobody can see it, and would put the stack out of the order
    /// UIKit shows.
    static func navigationContainer(for frontmostScreen: UIViewController) -> UINavigationController? {
        frontmostScreen.navigationController ?? frontmostScreen.containedNavigationController
    }

    /// One place in the order the user would go back through.
    enum Slot: Equatable {
        /// The screen (or the flow it opened) that `owners[index]` produced.
        case owner(index: Int)
        /// A screen nothing here produced — an app's own push, a `.sheet` from inside a
        /// screen. It has a place in the order and no route.
        case foreign(UIViewController)
    }

    /// Lays `chain` out as slots: which of the caller's screens sit where, and what UIKit
    /// put between them.
    ///
    /// `owners` is the route ↔ screen correspondence, in any order — the caller's
    /// bookkeeping, not the order, which comes from `chain` alone. `nil` is a screen that
    /// does not exist yet.
    ///
    /// A chain entry takes its place one of three ways:
    ///
    /// - **An owner's.** The entry is an owner's screen, wraps one, or sits inside one
    ///   (a presented container with a navigation controller of its own). Everything
    ///   that belongs to one owner is one slot, however many entries it spans.
    /// - **Not a place at all.** The entry is the coordinator's own content (a
    ///   `NavigationView` root inside `base`), or a screen that the flow of an owner placed
    ///   before it is showing: a child coordinator's screens belong to the flow their
    ///   parent's route opened, so closing that route closes them, and counting them as
    ///   places would make `popLast` close half of a flow.
    /// - **Foreign.** Anything else. That includes a Stinsen screen that is no part of such a
    ///   flow — another coordinator's, put up by the app itself (a sheet around its
    ///   `viewController()`, say). It is not this coordinator's to close with a route
    ///   beneath it, so it is a place like any other stranger.
    ///
    /// `flows[index]` is the hosts that watch the screens of the flow `owners[index]` opened:
    /// the child coordinator's own and those of every coordinator beneath it. A screen is a
    /// flow's when one of those hosts is the one watching it, and only the flows of owners
    /// already placed count — a flow's screens come after the route that opened it.
    ///
    /// `contentHosts` is the same for what is the coordinator's own content rather than
    /// something it opened: a coordinator that is its root. Its screens are there from the
    /// start, so they count whatever has been placed.
    static func slots(
        for chain: [UIViewController],
        above base: UIViewController,
        owners: [UIViewController?],
        flows: [[NavigationHost]] = [],
        contentHosts: [NavigationHost] = []
    ) -> [Slot] {
        var out: [Slot] = []
        var placed = Set<Int>()
        var foreign: [UIViewController] = []
        var flowHosts = contentHosts

        for screen in chain {
            if let match = owner(of: screen, in: owners) {
                if placed.insert(match).inserted {
                    out.append(.owner(index: match))
                    if flows.indices.contains(match) { flowHosts.append(contentsOf: flows[match]) }
                }
                continue
            }
            if screen.isContained(in: base) || screen.isObserved(byAnyOf: flowHosts) { continue }
            // Inside a foreign screen that holds a navigation controller of its own (a
            // sheet around a `NavigationStack`): the walk reports the screen and what is
            // inside it, which is one place to go back through, not two.
            if foreign.contains(where: { screen.isContained(in: $0) }) { continue }
            foreign.append(screen)
            out.append(.foreign(screen))
        }
        return out
    }

    /// The owner `screen` belongs to. An owner whose screen *is* this entry wins over one
    /// that merely contains it, so a screen nested inside an earlier owner's container does
    /// not get attributed to that owner just because it comes first.
    private static func owner(of screen: UIViewController, in owners: [UIViewController?]) -> Int? {
        if let exact = owners.firstIndex(where: { $0 === screen }) { return exact }
        return owners.indices.first { index in
            guard let owner = owners[index] else { return false }
            return owner.isContained(in: screen) || screen.isContained(in: owner)
        }
    }

    private static func append<S: Sequence<UIViewController>>(
        _ screens: S,
        to out: inout [UIViewController],
        visited: inout Set<ObjectIdentifier>
    ) {
        for screen in screens where visited.insert(ObjectIdentifier(screen)).inserted {
            out.append(screen)
        }
    }
}

extension UIViewController {

    /// Whether `ancestor` is somewhere above this view controller in containment.
    ///
    /// Containment only: a presentation is not a parent, so a screen presented from
    /// another is not contained in it.
    func isContained(in ancestor: UIViewController) -> Bool {
        var current = parent
        while let candidate = current {
            if candidate === ancestor { return true }
            current = candidate.parent
        }
        return false
    }

    /// Whether one of `hosts` is watching this screen, or a screen inside it.
    ///
    /// Asked of who receives the screen's lifecycle, not of what kind of screen it is: a
    /// lifecycle probe is a child view controller of the screen it watches, and a
    /// library-owned container reports for itself, and either says *which* host it reports
    /// to. Searched through descendants because a wrapped screen carries its probe on the
    /// screen inside the wrapper.
    func isObserved(byAnyOf hosts: [NavigationHost]) -> Bool {
        guard !hosts.isEmpty else { return false }
        if hosts.contains(where: { ScreenLifecycleAttachment.attached(to: self, receiver: $0) != nil }) {
            return true
        }
        return children.contains { $0.isObserved(byAnyOf: hosts) }
    }

    /// The ancestor (or self) that sits directly in `navigationController.viewControllers`.
    ///
    /// A pushed screen is often wrapped — a hosting controller inside another container —
    /// so the view controller you hold is rarely the one the navigation controller knows
    /// about. This finds the one it does.
    var navigationStackEntry: UIViewController? {
        guard let nav = navigationController else { return nil }
        var candidate: UIViewController? = self
        while let current = candidate, current.parent !== nav {
            candidate = current.parent
        }
        return candidate
    }

    /// The nearest navigation controller held *inside* this view controller.
    ///
    /// Breadth-first, so the outermost one wins when a screen contains several — but
    /// never into a container's inactive children. "First" is not "on screen" for a tab
    /// bar controller or a split view controller, and the answer decides where the next
    /// screen is pushed: descending into tab 0 while the user is looking at tab 2 pushes
    /// onto a stack nobody can see, and the push is neither visible nor recoverable.
    var containedNavigationController: UINavigationController? {
        var queue = visibleChildren
        var index = 0
        while index < queue.count {
            let candidate = queue[index]
            index += 1
            if let nav = candidate as? UINavigationController { return nav }
            queue.append(contentsOf: candidate.visibleChildren)
        }
        return nil
    }

    /// The children worth descending into: a container's active child, or all of them.
    ///
    /// Asking the container rather than reading `children` in order, because only the
    /// container knows which of its children it is showing — and for everything else
    /// "all of them" is right, since a plain view controller's children are all on screen
    /// together.
    private var visibleChildren: [UIViewController] {
        if let tabs = self as? UITabBarController {
            return [tabs.selectedViewController].compactMap { $0 }
        }
        if let split = self as? UISplitViewController {
            // The trailing column is the one a push belongs in — the same one UIKit
            // shows on its own when the display mode collapses to a single column.
            return [split.viewControllers.last].compactMap { $0 }
        }
        return children
    }

    /// Whether this view controller is still attached to anything at all.
    ///
    /// Cause-agnostic and container-agnostic on purpose: it answers "is this screen
    /// still alive" for a push, a presentation, a child-containment overlay, or a
    /// separate window, without needing to know which it was.
    ///
    /// Uses `viewIfLoaded` rather than `view`: `view` is lazy, so touching it would
    /// load the view and run `viewDidLoad` — a liveness *check* that creates the thing
    /// it is checking.
    var isAttachedToHierarchy: Bool {
        isBeingPresented
            || presentingViewController != nil
            || presentedViewController != nil
            || parent != nil
            || navigationController != nil
            || tabBarController != nil
            || splitViewController != nil
            || viewIfLoaded?.window != nil
    }
}
