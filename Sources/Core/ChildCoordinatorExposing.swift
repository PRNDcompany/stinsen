import Foundation

/// A coordinator that can say which coordinators it is holding.
///
/// Ownership in Stinsen runs one way — container, then coordinator, then child — and every
/// reference back up is weak. So anything that has to follow a coordinator *down* (a
/// teardown cascade, a leak check, a debug dump) cannot ask the child who its parent is; it
/// has to ask the parent who its children are. This is how it asks.
///
/// It is a protocol, and not a list of the coordinator types the library happens to ship,
/// so that a coordinator the library has never heard of can take part. A custom coordinator
/// that holds others — a replacement shell, a hidden-navigation wrapper — adopts this and is
/// followed like any built-in one. One that does not adopt it is a dead end for whatever
/// walks the tree: its children are not wrong, they are simply not found.
///
/// ```swift
/// extension ReplaceCoordinator: ChildCoordinatorExposing {
///     var childCoordinators: [AnyObject] { [current] }
/// }
/// ```
///
/// Adopted by `NavigationCoordinatable`, `TabCoordinatable` and `ViewWrapperCoordinator`
/// already, with a default implementation for the first two. `AnyCoordinator` is not
/// adopted on purpose: a box hides its contents from `as?`, so ask the instance inside it
/// (`AnyCoordinator.baseObject`) instead.
@preconcurrency
@MainActor
public protocol ChildCoordinatorExposing: AnyObject {

    /// The coordinators this one currently holds, as the objects themselves.
    ///
    /// - **Unwrapped.** Never an `AnyCoordinator`: a box is a different object from the
    ///   coordinator inside it, so `===` against a box silently never matches. Return the
    ///   coordinator, and compare with `===`.
    /// - **Children, not the parent.** One level down only; a walker recurses by asking each
    ///   child in turn.
    /// - **Held, not necessarily shown.** A child whose screen is covered, or not yet
    ///   presented, is still a child. Leaving it out would leave its `onDismiss` closures
    ///   waiting for a teardown that never reaches them.
    /// - **Read-only.** Asking must not build coordinators, bind hosts, or fire callbacks.
    ///
    /// A screen that is a plain view or view controller rather than a coordinator is not
    /// listed — there is nothing underneath it to follow.
    ///
    /// Typed `[AnyObject]` rather than `[any Coordinatable]` so the result compares by
    /// identity without an existential in between, and so the cascade, which already works
    /// in terms of objects, can use it directly. A literal of coordinators converts on its
    /// own: `[first, second]` is a valid return.
    var childCoordinators: [AnyObject] { get }
}

// MARK: - Built-in adoption

/// The coordinators this one has pushed or presented, which the host still has on its books,
/// and the ones it shows as its root.
///
/// The same list the teardown cascade and the host lookup read (`ownedChildren`), so that
/// what a walk through this protocol finds is what the cascade reaches. It is read without
/// binding the host to its owner, which asking a question must not do. Includes records that
/// are pending or not yet attached to anything, since the teardown cascade has to reach
/// those as well.
public extension NavigationCoordinatable {
    var childCoordinators: [AnyObject] {
        ownedChildren
    }
}

/// The tabs that are themselves coordinators; a tab that is only a view has nothing to follow.
///
/// Empty until the tabs have been set up, because before that there are no children yet —
/// asking does not build them.
public extension TabCoordinatable {
    var childCoordinators: [AnyObject] {
        tabbedCoordinators.map { coordinatorInstance(object: $0) }
    }
}
