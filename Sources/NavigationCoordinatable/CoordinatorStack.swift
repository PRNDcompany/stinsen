import Foundation
import SwiftUI
import UIKit

/// A coordinator's navigation state: which route it started from, and the screens it has
/// opened since.
///
/// It no longer *is* the stack. The screens are owned by `NavigationHost`, which reads
/// their order and their liveness back from UIKit; this type holds the two things UIKit
/// cannot know — where the flow started, and who to hand a dismissal up to.
@preconcurrency
@MainActor
public class CoordinatorStack<T: NavigationCoordinatable> {

    weak var parent: ChildDismissable? {
        didSet {
            if let parent, parent !== oldValue {
                hasHadParent = true
                dismissalRequested = false
            }
        }
    }

    /// Whether this coordinator was ever presented by another one.
    ///
    /// Distinguishes "already dismissed" from "never attached", which `parent == nil`
    /// alone cannot. Not weak, and deliberately never reset: the question is about the
    /// coordinator's history, not its current state.
    private(set) var hasHadParent = false

    /// A successful request to close this coordinator has already been forwarded.
    /// Kept on the coordinator's stack so it survives a disappearing parent or view.
    var dismissalRequested = false

    /// Owned here rather than by a view controller: the coordinator outlives any
    /// particular rendering of itself, and screens routed to before the first render
    /// have to survive until there is somewhere to put them.
    let host = NavigationHost()

    let initial: PartialKeyPath<T>
    let initialInput: Any?

    /// The root route's output, read off the coordinator through the key path the
    /// initialisers were given. Kept as a closure over the typed key path so that
    /// `setupRoot()` never has to cast what `self[keyPath: initial]` returns.
    let initialOutput: (T) -> NavigationRootOutputable
    var root: NavigationRoot!

    /// This coordinator's flow, in the order UIKit holds it: every screen it has opened, and a
    /// stand-in with no route for each screen it did not open (an app's own push, another
    /// coordinator's screen) that sits among them.
    ///
    /// Includes screens that have been recorded but not yet presented — routing before
    /// the first render is legitimate, and pretending those do not exist would make
    /// `route(...)` followed by `popLast()` behave differently depending on render
    /// timing.
    var value: [RouteRecord] { host.records }

    /// A coordinator that starts from a `@Root` route that takes no input.
    ///
    /// `initial` has to be a root route: a `@Route` key path, or a key path to anything
    /// that is not a route, does not compile.
    public init<Output: ViewPresentable>(initial: KeyPath<T, Transition<T, RootSwitch, Void, Output>>) {
        self.initial = initial
        self.initialInput = nil
        self.initialOutput = { $0[keyPath: initial] }
        self.root = nil
    }

    /// A coordinator that starts from a `@Root` route that takes an input.
    ///
    /// `input` has to be the type the route declares.
    public init<Input, Output: ViewPresentable>(initial: KeyPath<T, Transition<T, RootSwitch, Input, Output>>, _ input: Input) {
        self.initial = initial
        self.initialInput = input
        self.initialOutput = { $0[keyPath: initial] }
        self.root = nil
    }
}

/// Convenience checks against what is currently on screen.
public extension CoordinatorStack {

    /// The route at the top of the stack, or `nil` when the coordinator is showing only
    /// its root — or when the top screen is one this coordinator did not open, because
    /// that screen has no route to report.
    ///
    /// Derived from UIKit on every read, so it cannot report a screen the user has
    /// already closed — including one closed by something other than this coordinator —
    /// and it follows the order UIKit holds the screens in, not the order they were
    /// routed to.
    var currentRouteKey: RouteKey? {
        host.currentRecord()?.route
    }

    /// Whether a declared route is currently on screen.
    func isInStack(_ keyPath: AnyKeyPath) -> Bool {
        let key = RouteKey.declared(keyPath)
        return host.liveRecords().contains { $0.route == key }
    }

    /**
        The Hash of the route at the top of the stack
        - Returns: the hash of the route at the top of the stack or -1
     */
    @available(*, deprecated, renamed: "currentRouteKey")
    var currentRoute: Int {
        host.currentRecord()?.keyPath ?? -1
    }
}

/// What a route produced, carried through the stack without being erased.
///
/// Renamed to `Screen` — it says what the value is rather than where it is stored, and
/// the same type now answers for a stack entry, a root, and a tab. See
/// `Sources/Core/Screen.swift`.
///
/// - Note: `Screen` gained a `.viewController` case so that a `UIViewController` can be
///   a screen. Code that switches over this exhaustively needs a branch for it.
public typealias StackItemContent = Screen

// MARK: - Deprecated

@available(*, deprecated, renamed: "CoordinatorStack")
public typealias NavigationStack = CoordinatorStack
