import Foundation
import SwiftUI
import Combine
import UIKit

@preconcurrency
@MainActor
public protocol NavigationCoordinatable: Coordinatable, ChildCoordinatorExposing {
    typealias Route = NavigationRoute
    typealias Root = NavigationRoute
    associatedtype CustomizeViewType: View

    var stack: CoordinatorStack<Self> { get }

    /**
     Implement this function if you wish to customize the view on all views and child coordinators, for instance, if you wish to change the `tintColor` or inject an `EnvironmentObject`.
     - Note: Implementations must always render the passed `view` once; on the SwiftUI `view()` path the coordinator's navigation anchor is attached inside it.
     - Parameter view: The input view.
     - Returns: The modified view.
     */
    func customize(_ view: AnyView) -> CustomizeViewType
    
    /// Closes this coordinator, through whoever presented it.
    ///
    /// This is where the completion contract of every close is written down: `action` here, and
    /// on `popLast(_:)`, `popTo(id:_:)`, `popToRoot(_:)` and `ChildDismissable.dismissChild`.
    ///
    /// **Guaranteed**
    /// - `action` runs on the main actor, at most once per call.
    /// - `action` runs after the call has returned.
    /// - A close that was accepted runs `action` once, after the closing transition has ended,
    ///   even if the transition is cancelled. `action` says the request is over, not that the
    ///   screen is gone.
    /// - The `onDismiss` closures of the screens that were closed run before `action`.
    /// - `action` is not run when `popTo(id:_:)` returns `false`, nor on a second call to a
    ///   coordinator that is already closed or already closing. Only the first call's `action`
    ///   runs. Nor on `popLast(_:)` / `popToRoot(_:)` asked again while an earlier
    ///   `popLast(_:)` / `popToRoot(_:)` is still under way and has taken everything this call
    ///   would close. A close that `dismissCoordinator(_:)` or `popTo(id:_:)` began is not
    ///   counted: those are not repeated by this rule.
    ///
    /// **Approximate (may change)**
    /// - When "ended" is: on the SwiftUI dismiss path, `action` runs a run loop turn after the
    ///   dismissal was asked for, and after the UIKit transition under this coordinator, if one
    ///   is running; and a transition that takes longer than the library's time limit is cut off
    ///   and `action` runs then.
    ///
    /// **Unspecified (do not rely on it)**
    /// - Misuse: closing a coordinator that is not one of its parent's screens, or one that has
    ///   neither a screen to close nor a parent. DEBUG stops and release logs; whether `action`
    ///   runs is whatever the code does today.
    /// - Closing a child of a `TabCoordinatable`: nothing is closed and `action` does not run
    ///   today, and that may change. A tab does not make itself its children's `parent` (it did
    ///   not in 2.x either), so a tab child that closes itself takes the "no parent" path above
    ///   unless the app set that parent.
    /// - A coordinator or host that is released before the transition ends: `action` does not
    ///   run today.
    ///
    /// How many times `action` runs, by call:
    ///
    /// | call                               | something to close | nothing to close                                             | called again, already closed                                 |
    /// |------------------------------------|--------------------|--------------------------------------------------------------|--------------------------------------------------------------|
    /// | `popLast`, `popToRoot`             | once               | once, from the start (also after an earlier close has ended) | never, while an earlier `popLast` / `popToRoot` is under way |
    /// | `popTo(id:)`                       | once               | never (`false`)                                              | never (`false`)                                              |
    /// | `dismissCoordinator`, has a parent | once               | unspecified                                                  | never                                                        |
    /// | `dismissCoordinator`, no parent    | once               | never, unspecified                                           | never                                                        |
    ///
    /// - Note: The end of a transition is the completion of UIKit's `transitionCoordinator`, which
    ///   UIKit also calls when the transition is cancelled, for example when the app's navigation
    ///   delegate returns an interaction controller for a programmatic pop. The library's time
    ///   limit for a transition that reports nothing is 3 seconds.
    func dismissCoordinator(_ action: (() -> ())?)
    
    /**
     Clears the stack.

     `action` follows the completion contract written on `dismissCoordinator(_:)`.
     */
    @discardableResult func popToRoot(_ action: (() -> ())?) -> Self

    /**
     Appends a view to the navigation stack.

     - Parameter route: The route to append.
     - Parameter input: The parameters that are used to create the coordinator.
     */
    @discardableResult func route<Input, Output: View>(
        to route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input
    ) -> Self
    
    /**
     Appends a coordinator to the navigation stack.

     - Parameter route: The route to append.
     - Parameter input: The parameters that are used to create the coordinator.
     */
    @discardableResult func route<Input, Output: Coordinatable>(
        to route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input
    ) -> Output
    
    /**
     Appends a coordinator to the navigation stack.

     - Parameter route: The route to append.
     */
    @discardableResult func route<Output: Coordinatable>(
        to route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>
    ) -> Output
    
    /**
     Appends a view to the navigation stack.

     - Parameter route: The route to append.
     */
    @discardableResult func route<Output: View>(
        to route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>
    ) -> Self
    
    /**
     Searches the stack for the first route that matches the route. If found, will remove
     everything after that route.

     - Parameter route: The route that will be focused.
     
     - Throws: `FocusError.routeNotFound`
               if the route was not found in the stack.
     */
    @discardableResult func focusFirst<Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>
    ) throws -> Output
    
    /**
     Searches the stack for the first route that matches the route. If found, will remove
     everything after that route.

     - Parameter route: The route that will be focused.
     
     - Throws: `FocusError.routeNotFound`
               if the route was not found in the stack.
     */
    @discardableResult func focusFirst<Output: View>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>
    ) throws -> Self
    
    /**
     Searches the stack for the first route that matches the route. If found, will remove
     everything after that route.

     - Parameter route: The route that will be focused.
     - Parameter input: The input that will be considered.
     - Parameter comparator: The function to use to determine if the inputs are equal
     
     - Throws: `FocusError.routeNotFound`
               if the route was not found in the stack.
     */
    @discardableResult func focusFirst<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input,
        comparator: @escaping (Input, Input) -> Bool
    ) throws -> Output
    
    /**
     Searches the stack for the first route that matches the closure. If found, will remove
     everything after that route.

     - Parameter route: The route that will be focused.
     - Parameter input: The input that will be considered.
     - Parameter comparator: The function to use to determine if the inputs are equal
     
     - Throws: `FocusError.routeNotFound`
               if the route was not found in the stack.
     */
    @discardableResult func focusFirst<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input,
        comparator: @escaping (Input, Input) -> Bool
    ) throws -> Self
    
    /**
     Searches the stack for the first route that matches the route. If found, will remove
     everything after that route.

     - Parameter route: The route that will be focused.
     - Parameter input: The input that will be considered. Since this function assumes input is Equatable, it will use the `==` function to determine equality.
     
     - Throws: `FocusError.routeNotFound`
               if the route was not found in the stack.
     */
    @discardableResult func focusFirst<Input: Equatable, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input
    ) throws -> Output
    
    /**
     Searches the stack for the first route that matches the closure. If found, will remove
     everything after that route.

     - Parameter route: The route that will be focused.
     - Parameter input: The input that will be considered. Since this function assumes input is Equatable, it will use the `==` function to determine equality.
     
     - Throws: `FocusError.routeNotFound`
               if the route was not found in the stack.
     */
    @discardableResult func focusFirst<Input: Equatable, Output: View>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input
    ) throws -> Self
    
    /**
     Searches the stack for the first route that matches the route. If found, will remove
     everything after that route.

     - Parameter route: The route that will be focused.
     
     - Throws: `FocusError.routeNotFound`
               if the route was not found in the stack.
     */
    @discardableResult func focusFirst<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>
    ) throws -> Output
    
    /**
     Searches the stack for the first route that matches the closure. If found, will remove
     everything after that route.

     - Parameter route: The route that will be focused.
     
     - Throws: `FocusError.routeNotFound`
               if the route was not found in the stack.
     */
    @discardableResult func focusFirst<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>
    ) throws -> Self
    
    @discardableResult func root<Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Void, Output>>
    ) -> Output
    
    @discardableResult func root<Output: View>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Void, Output>>
    ) -> Self
    
    @discardableResult func root<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>
    ) -> Output
    
    @discardableResult func root<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>
    ) -> Self
    
    @discardableResult func root<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>,
        _ input: Input
    ) -> Output

    @discardableResult func root<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>,
        _ input: Input
    ) -> Self
}

public extension NavigationCoordinatable {
    weak var parent: ChildDismissable? {
        get {
            return stack.parent
        } set {
            stack.parent = newValue
        }
    }
    
    /// This coordinator's screens, and the view controller they hang off.
    ///
    /// Bound to `self` on first use rather than at construction: `stack` is initialised
    /// in a property declaration, before there is a `self` to hand it.
    internal var host: NavigationHost {
        let host = stack.host
        if host.owner == nil {
            host.owner = self
            host.rootRoute = .declared(stack.initial)
        }
        return host
    }

    /// Drops this coordinator's screens, and everything beneath them, without touching UIKit.
    ///
    /// For when the screens are already gone or are about to be: a parent removed the screen
    /// that held this coordinator, or a root switch is closing what the outgoing root opened.
    internal func teardownHost() {
        // Read before the records go: they are where most of the children are found.
        let owned = ownedChildren
        // The records' own children are cascaded to from inside, between their screens'
        // `onDismiss` calls; the root's children have no record to be reached from.
        stack.host.teardown()
        for child in owned {
            NavigationHost.teardownHost(of: child)
        }
    }

    /// The host, without binding it to this coordinator. For asking who watches which
    /// screen, which must not have the side effect `host` has.
    internal var unboundHost: NavigationHost {
        stack.host
    }

    /// The coordinators this one owns, as objects: the ones its screens hold, then the ones
    /// it shows as its root. Read-only: nothing is set up, and the host is not bound.
    ///
    /// The one list of what hangs beneath a navigation coordinator. The teardown cascade
    /// (`teardownHost()`), the host lookup (`NavigationHost.hosts(under:)`) and the public
    /// `childCoordinators` all read it, so none of them can know about a kind of child the
    /// others do not.
    internal var ownedChildren: [AnyObject] {
        stack.host.childObjects + rootCoordinators
    }

    /// The coordinators this one shows as its root, as objects. Read-only: nothing is set up.
    internal var rootCoordinators: [AnyObject] {
        guard let root = stack.root else { return [] }
        return root.slots.compactMap { slot -> AnyObject? in
            if let screen = slot.item.child as? Screen {
                return screen.coordinatorValue.map { coordinatorInstance($0) }
            }
            if let coordinator = slot.item.child as? any Coordinatable {
                return coordinatorInstance(coordinator)
            }
            return nil
        }
    }

    func customize(_ view: AnyView) -> some View {
        return view
    }

    func dismissChild<T: Coordinatable>(coordinator: T, action: (() -> Void)? = nil) {

        // Track for memory leak in debug mode
        #if DEBUG
        coordinator.trackForMemoryLeak()
        #endif

        host.reconcile()

        guard !stack.value.isEmpty else {
            // Still call the action if provided, but not before this call returns.
            if let action { DispatchQueue.main.async { action() } }
            return
        }

        // Identity, not `id` strings. Declared coordinator routes are stored wrapped in
        // `AnyCoordinator`, and the object calling `dismissCoordinator()` is the
        // coordinator inside the box — so both sides are unwrapped before comparing.
        let target = coordinatorInstance(coordinator)
        guard let index = stack.value.firstIndex(where: { $0.childObject === target }) else {
            // Not ours. This used to close the topmost screen instead — a guess, and one
            // that closed something unrelated: a callback arriving late for a coordinator
            // that had already gone took down whatever the user had opened since.
            //
            // Doing nothing is the honest answer to "close this thing I am not showing".
            // The action still runs, because the caller asked for something to happen
            // afterwards and the thing they wanted closed is closed.
            assertionFailure("""
                Stinsen: \(type(of: coordinator)) asked \(type(of: self)) to dismiss it, \
                but it is not one of its screens. Nothing was closed.
                """)
            action?()
            return
        }
        host.unwind(keepingFirst: index, animated: true, completion: action)
    }

    func dismissCoordinator(_ action: (() -> ())? = nil) {
        // A removed parent or a forwarded close both make another tap a no-op.
        guard !stack.dismissalRequested, !(stack.parent == nil && stack.hasHadParent) else {
            PresentationMisuse.report("Stinsen: \(type(of: self)) was asked to dismiss itself after it was already closed. Nothing was closed.", assertInDebug: false)
            return
        }

        // Set before handing off: the action can synchronously re-enter dismissal.
        guard let parent = stack.parent else {
            stack.dismissalRequested = true
            if DismissProxy.dismissFromBoundHost(host, action: action) {
                return
            }
            stack.dismissalRequested = false
            PresentationMisuse.report("""
                Stinsen: \(type(of: self)) was asked to dismiss itself, but its own screen \
                has no presenting view controller or navigation entry to close.
                """)
            return
        }
        stack.dismissalRequested = true
        parent.dismissChild(coordinator: self, action: action)
    }
    
    internal func setupRoot() {
        let initial = self[keyPath: self.stack.initial] as! NavigationOutputable
        let presentable = initial.using(coordinator: self, input: self.stack.initialInput as Any)

        let item = NavigationRootItem(
            route: .declared(self.stack.initial),
            input: self.stack.initialInput,
            child: presentable
        )
        
        let transition = (initial as? NavigationRootOutputable)?.routeTransition
        self.stack.root = NavigationRoot(item: item, transition: transition ?? .identity)
    }
    
    /// Closes the topmost screen. `action` follows the completion contract on `dismissCoordinator(_:)`.
    func popLast(_ action: (() -> ())? = nil) {
        host.reconcile()
        guard !host.closeIsAlreadyUnderWay(keepingFirst: stack.value.count - 1) else { return }
        host.unwind(keepingFirst: stack.value.count - 1, animated: true, recordsClose: true, completion: action)
    }

    /// Rewinds to a screen opened with `route(_:to:id:)`.
    ///
    /// UIKit's unwind segue, without the storyboard: `popLast()` goes back one and
    /// `popToRoot()` goes back all the way, and until now there was nothing in between.
    ///
    /// When a name appears more than once this rewinds to the **nearest** one, which is
    /// what "go back to the list" means when you have been through two of them. Note
    /// that `focusFirst` does the opposite by design — hence the different verb.
    ///
    /// `action` follows the completion contract on `dismissCoordinator(_:)`, and is not run when
    /// this returns `false`.
    ///
    /// - Returns: whether a screen with that name was found.
    @discardableResult func popTo(id: String, _ action: (() -> ())? = nil) -> Bool {
        host.reconcile()
        guard let index = stack.value.lastIndex(where: { $0.route.name == id }) else {
            return false
        }
        host.unwind(keepingFirst: index + 1, animated: true, completion: action)
        return true
    }

    func view() -> AnyView {
        return AnyView(NavigationCoordinatableView(coordinator: self))
    }

    /// The coordinator as a UIKit container with its active root as a direct child.
    ///
    /// Runtime conversion now happens at the root boundary rather than around the whole
    /// coordinator: a SwiftUI root gets one `UIHostingController`, while an app-supplied
    /// `UIViewController` is installed untouched. The container is also the navigation
    /// anchor, so UIKit entry does not wait for a SwiftUI introspection pass before pending
    /// routes have somewhere to go.
    ///
    /// A SwiftUI root is hosted as one persistent renderer, so `customize(_:)` and SwiftUI
    /// root transitions still apply to that subtree. A native UIKit root bypasses SwiftUI
    /// entirely. `configure(_:)` receives the returned container in both cases.
    func viewController() -> UIViewController {
        CoordinatorNavigationViewController(coordinator: self)
    }

    /// The coordinator wrapped in a navigation controller, ready to be a window's root.
    ///
    /// ```swift
    /// // SceneDelegate
    /// window.rootViewController = MainCoordinator().navigationController()
    /// ```
    ///
    /// Use this when the coordinator's routes include `.push` — a push needs a
    /// navigation controller in scope, and nothing else in a plain UIKit app is going to
    /// provide one. `viewController()` is the right entry point for a coordinator that
    /// only presents modally, or one that is being placed inside navigation the app
    /// already owns.
    ///
    /// - Note: `configure(_:)` receives the coordinator's own view controller, not the
    ///   `UINavigationController` built around it. Configure the navigation controller at
    ///   the call site, or reach it as `navigationController` from the root's own
    ///   `viewWillAppear` — by then it is there.
    ///
    /// - Note: The controller's `delegate` is a Stinsen proxy that forwards everything to
    ///   whatever delegate the app sets, and uses it to notice a push or a pop the moment
    ///   it happens, whoever made it. A navigation controller you build yourself around
    ///   `viewController()` gets no proxy; its coordinator catches up on the next
    ///   navigation call or lifecycle signal instead.
    func navigationController() -> UINavigationController {
        let navigation = CoordinatorOwnedNavigationController(rootViewController: viewController())
        // The host, not the coordinator: the proxy lives as long as the controller and
        // must not be what keeps the coordinator alive.
        NavigationDelegateProxy.install(on: navigation) { [weak host = host] in
            host?.reconcile()
        }
        return navigation
    }

    @discardableResult func popToRoot(_ action: (() -> ())? = nil) -> Self {
        host.reconcile()
        guard !host.closeIsAlreadyUnderWay(keepingFirst: 0) else { return self }
        host.unwind(keepingFirst: 0, animated: true, recordsClose: true, completion: action)
        return self
    }

    /// Records a screen and asks the host to put it up.
    ///
    /// `onDismiss` is attached to the screen being opened, not to the one below it. The
    /// old keying — "store the action at the current top index" — is why routing from
    /// inside a dismissal handler used to be truncated by the very pop that triggered it.
    private func appendRecord(
        presentation: PresentationType,
        content: StackItemContent,
        route: RouteKey,
        keyPath: Int,
        input: Any?,
        onDismiss: (() -> Void)? = nil
    ) {
        host.reconcile()
        host.append(
            RouteRecord(
                route: route,
                keyPath: keyPath,
                input: input,
                content: content,
                presentation: AnyPresentationType(presentation),
                presentationContext: host.restorationContext ?? PresentationContext(),
                onDismiss: onDismiss
            )
        )
    }

    @discardableResult func route<Input, Output: Coordinatable>(
        to route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input,
        onDismiss: @escaping () -> ()
    ) -> Output {
        _route(to: route, input, onDismiss: onDismiss)
    }

    @discardableResult func route<Input, Output: Coordinatable>(
        to route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input
    ) -> Output {
        _route(to: route, input, onDismiss: nil)
    }

    @discardableResult func route<Output: Coordinatable>(
        to route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>,
        onDismiss: @escaping () -> ()
    ) -> Output {
        _route(to: route, (), onDismiss: onDismiss)
    }

    @discardableResult func route<Output: Coordinatable>(
        to route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>
    ) -> Output {
        _route(to: route, (), onDismiss: nil)
    }

    @discardableResult func route<Input, Output: View>(
        to route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input,
        onDismiss: @escaping () -> ()
    ) -> Self {
        _route(to: route, input, onDismiss: onDismiss)
    }

    @discardableResult func route<Input, Output: View>(
        to route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input
    ) -> Self {
        _route(to: route, input, onDismiss: nil)
    }

    @discardableResult func route<Output: View>(
        to route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>,
        onDismiss: @escaping () -> ()
    ) -> Self {
        _route(to: route, (), onDismiss: onDismiss)
    }

    @discardableResult func route<Output: View>(
        to route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>
    ) -> Self {
        _route(to: route, (), onDismiss: nil)
    }

    @discardableResult private func _route<Input, Output: Coordinatable>(
        to route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input,
        onDismiss: (() -> Void)?
    ) -> Output {
        let transition = self[keyPath: route]
        let output = transition.closure(self)(input)
        appendRecord(
            presentation: transition.type.type,
            content: .coordinator(output),
            route: .declared(route),
            keyPath: route.hashValue,
            input: Input.self == Void.self ? nil : input,
            onDismiss: onDismiss
        )
        output.parent = self
        return output
    }

    @discardableResult private func _route<Input, Output: View>(
        to route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input,
        onDismiss: (() -> Void)?
    ) -> Self {
        let transition = self[keyPath: route]
        let output = transition.closure(self)(input)
        appendRecord(
            presentation: transition.type.type,
            content: .view(AnyView(output)),
            route: .declared(route),
            keyPath: route.hashValue,
            input: Input.self == Void.self ? nil : input,
            onDismiss: onDismiss
        )
        return self
    }

    // MARK: - Imperative Route API

    /**
     Presents a view with the given presentation type without requiring a pre-declared @Route.

     - Parameter presentationType: The presentation type (e.g. .push(), .modal(), .popupModal()).
     - Parameter view: The view to present.
     - Parameter id: Optional name for this screen, so it can be navigated back to later.
       Without one the screen is anonymous, which is the previous behaviour: reachable
       only by `popLast()` / `popToRoot()`, never by name.
     - Parameter onDismiss: Optional closure called when the presented view is dismissed.
     */
    @discardableResult func route<Content: View>(
        _ presentationType: AnyPresentationType,
        to view: Content,
        id: String? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> Self {
        appendRecord(
            presentation: presentationType,
            content: .view(AnyView(view)),
            route: id.map(RouteKey.named) ?? .anonymous(),
            keyPath: ImperativeRouteId.next(),
            input: nil,
            onDismiss: onDismiss
        )
        return self
    }

    /**
     Presents a view controller with the given presentation type.

     The view controller is presented as it is — it is not wrapped, subclassed or
     otherwise adapted, and nothing is attached to it. It gets exactly the same
     treatment as a SwiftUI screen from there on: the same lifecycle callbacks, the same
     place in `popLast()` / `popToRoot()` / `popTo(id:)`, and the same behaviour when
     something outside the coordinator closes it.

     ```swift
     coordinator.route(.push, to: ProductViewController(id: 42))
     coordinator.route(.modal, to: FilterViewController(), id: "filter")
     ```

     - Parameter presentationType: How to put it on screen. The built-in `.push`,
       `.modal` and `.fullScreen` accept any view controller; a presentation built with
       `AnyPresentationType(make:present:)` is typed to whatever its `make` closure
       returns and can only present that type.
     - Parameter viewController: The view controller to present.
     - Parameter id: Optional name for this screen, so it can be navigated back to later
       with `popTo(id:)`. Without one the screen is anonymous — reachable only by
       `popLast()` / `popToRoot()`, never by name.
     - Parameter onDismiss: Optional closure called when this screen goes away, whichever
       path removed it.
     */
    @discardableResult func route(
        _ presentationType: AnyPresentationType,
        to viewController: UIViewController,
        id: String? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> Self {
        appendRecord(
            presentation: presentationType,
            content: .viewController(viewController),
            route: id.map(RouteKey.named) ?? .anonymous(),
            keyPath: ImperativeRouteId.next(),
            input: nil,
            onDismiss: onDismiss
        )
        return self
    }

    /**
     Presents a coordinator with the given presentation type without requiring a pre-declared @Route.

     - Parameter presentationType: The presentation type (e.g. .push(), .modal(), .popupModal()).
     - Parameter coordinator: The coordinator to present.
     - Parameter id: Optional name for this screen, so it can be navigated back to later.
     - Parameter onDismiss: Optional closure called when the presented coordinator is dismissed.
     */
    @discardableResult func route<Output: Coordinatable>(
        _ presentationType: AnyPresentationType,
        to coordinator: Output,
        id: String? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> Output {
        appendRecord(
            presentation: presentationType,
            content: .coordinator(coordinator),
            route: id.map(RouteKey.named) ?? .anonymous(),
            keyPath: ImperativeRouteId.next(),
            input: nil,
            onDismiss: onDismiss
        )
        coordinator.parent = self
        return coordinator
    }

    /// Finds the first screen matching the given route and input, then rewinds to it.
    ///
    /// **First** match, not the nearest one — the opposite of `popTo(id:)`. Both are
    /// defensible ("go to where this flow started" vs. "go back one level") and only the
    /// names distinguish them, which is why the other one says `popTo` rather than
    /// `focusLast`.
    @discardableResult
    private func _popToFirstMatch<Input, Output: ViewPresentable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: (value: Input, comparator: ((Input, Input) -> Bool))?
    ) throws -> RouteRecord {
        host.reconcile()
        let key = RouteKey.declared(route)
        guard let value = stack.value.enumerated().first(where: { item in
            guard item.element.route == key else {
                return false
            }

            guard let input = input else {
                return true
            }

            guard let compareTo = item.element.input else {
                assertionFailure("_focusFirst: expected input but got nil")
                return false
            }

            return input.comparator(compareTo as! Input, input.value)
        }) else {
            throw FocusError.routeNotFound
        }

        host.unwind(keepingFirst: value.offset + 1, animated: true)
        return value.element
    }

    @discardableResult private func _focusFirst<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: (value: Input, comparator: ((Input, Input) -> Bool))?
    ) throws -> Output {
        let matched = try _popToFirstMatch(route, input)
        guard case .coordinator(let c) = matched.content else {
            assertionFailure("focusFirst: expected coordinator in stack")
            fatalError()
        }
        return c as! Output
    }

    @discardableResult private func _focusFirst<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: (value: Input, comparator: ((Input, Input) -> Bool))?
    ) throws -> Self {
        try _popToFirstMatch(route, input)
        return self
    }
    
    @discardableResult func focusFirst<Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>
    ) throws -> Output {
        try self._focusFirst(route, nil)
    }
    
    @discardableResult func focusFirst<Output: View>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Void, Output>>
    ) throws -> Self {
        try self._focusFirst(route, nil)
    }
    
    @discardableResult func focusFirst<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input,
        comparator: @escaping (Input, Input) -> Bool
    ) throws -> Output {
        try self._focusFirst(route, (value: input, comparator: comparator))
    }
    
    @discardableResult func focusFirst<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input,
        comparator: @escaping (Input, Input) -> Bool
    ) throws -> Self {
        try self._focusFirst(route, (value: input, comparator: comparator))
    }
    
    @discardableResult func focusFirst<Input: Equatable, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input
    ) throws -> Output {
        try self._focusFirst(route, (value: input, comparator: { $0 == $1 }))
    }
    
    @discardableResult func focusFirst<Input: Equatable, Output: View>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>,
        _ input: Input
    ) throws -> Self {
        try self._focusFirst(route, (value: input, comparator: { $0 == $1 }))
    }
    
    @discardableResult func focusFirst<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>
    ) throws -> Output {
        try self._focusFirst(route, nil)
    }
    
    @discardableResult func focusFirst<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, Presentation, Input, Output>>
    ) throws -> Self {
        try self._focusFirst(route, nil)
    }
    
    /// Closes everything the outgoing root had open, and puts the new root in.
    ///
    /// A root switch ends a flow — signing out, finishing onboarding — and the screens on
    /// top belonged to it. They used to be left exactly where they were: the root
    /// underneath changed while the user went on looking at screens from the flow that
    /// had just ended, and the coordinator's records went on describing them, so every
    /// later pop was computed against screens that should no longer have existed.
    ///
    /// "Everything" is every screen of every coordinator beneath this one (`ownedChildren`,
    /// all the way down), not only the screens this coordinator opened itself: the outgoing
    /// root's own screens are in the same navigation stack, and are no less the flow's.
    ///
    /// Not animated. The root change is the visual event; animating the screens away as
    /// well interleaves two transitions to say one thing.
    ///
    /// A screen cannot be removed while UIKit is still bringing it in, so when anything beneath
    /// is in the middle of a transition the call itself only empties the books and runs every
    /// `onDismiss`; closing the screens through UIKit, replacing the slot and finishing the
    /// switch wait for the transition to end.
    ///
    /// Once an animated switch is over the slot it left is emptied
    /// (`CoordinatorNavigationViewController`), so the outgoing root can be released.
    private func switchRoot(
        to newItem: NavigationRootItem,
        animation: Animation?,
        transition: AnyTransition,
        zOrder: RootLayer
    ) {
        // Binds the host to this coordinator, as asking for it always has.
        _ = host
        let hosts = NavigationHost.hosts(under: self)
        for host in hosts.reversed() { host.reconcile() }

        let closeAndReplace = { [self] in
            // Deepest first: a coordinator's screens are above the screen that opened it.
            for host in hosts.reversed() {
                host.unwind(keepingFirst: 0, animated: false)
            }
            ensureRoot()
            stack.root.updateItem(newItem, animation: animation, transition: transition, zOrder: zOrder)
        }

        guard hosts.contains(where: \.hasActiveTransition) else {
            closeAndReplace()
            return
        }
        teardownHost()
        NavigationHost.afterTransitions(of: hosts, then: closeAndReplace)
    }

    /// Builds the root storage if no render has done it yet.
    ///
    /// Choosing a root is a launch-time decision as often as a runtime one — check a token,
    /// pick the flow, then hand the coordinator to the window — and on that path nothing
    /// has rendered, so the storage the switch writes into does not exist. It trapped
    /// there, on an implicitly unwrapped nil, which is a crash at launch for the most
    /// ordinary use of `root(_:)` there is.
    ///
    /// The same lazy build the first render does, so neither path depends on the other
    /// having happened. `route(...)` before the first render is supported for the same
    /// reason and this is the missing half of it.
    private func ensureRoot() {
        if stack.root == nil { setupRoot() }
    }

    @discardableResult private func _root<Output: Coordinatable, Input>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>,
        input: Input? = nil,
        animation: Animation? = nil
    ) -> Output {
        // Returns `Output`, so there is nothing to hand back when the input is missing.
        guard let output: Output = _createRouteOutput(route, input: input) else {
            fatalError("Stinsen: \(type(of: self)) cannot root a route that needs an input without one")
        }
        let newItem = NavigationRootItem(route: .declared(route), input: input, child: output)
        let rootSwitch = self[keyPath: route].type
        switchRoot(to: newItem, animation: animation, transition: rootSwitch.transition, zOrder: rootSwitch.zOrder)
        return output
    }

    @discardableResult private func _root<Output: View, Input>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>,
        input: Input? = nil,
        animation: Animation? = nil
    ) -> Self {
        guard let output: Output = _createRouteOutput(route, input: input) else { return self }
        let newItem = NavigationRootItem(route: .declared(route), input: input, child: AnyView(output))
        let rootSwitch = self[keyPath: route].type
        switchRoot(to: newItem, animation: animation, transition: rootSwitch.transition, zOrder: rootSwitch.zOrder)
        return self
    }

    @discardableResult private func _root<Input>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Screen>>,
        input: Input? = nil,
        animation: Animation? = nil
    ) -> Self {
        guard let output: Screen = _createRouteOutput(route, input: input) else { return self }
        let newItem = NavigationRootItem(route: .declared(route), input: input, child: output)
        let rootSwitch = self[keyPath: route].type
        switchRoot(to: newItem, animation: animation, transition: rootSwitch.transition, zOrder: rootSwitch.zOrder)
        return self
    }

    /// Creates a route output by invoking the transition's closure with the given input.
    ///
    /// A route that needs an input, chosen without one, is a programmer error that compiles.
    /// It is reported and nothing is built, rather than trapping on the cast.
    private func _createRouteOutput<U: RouteType, Input, Output: ViewPresentable>(
        _ route: KeyPath<Self, Transition<Self, U, Input, Output>>,
        input: Input?
    ) -> Output? {
        if let input = input {
            return self[keyPath: route].closure(self)(input)
        } else if let none = () as? Input {
            return self[keyPath: route].closure(self)(none)
        }
        PresentationMisuse.report("Stinsen: \(type(of: self)) was asked to root \(route), which needs an input, without one. Nothing was changed.")
        return nil
    }
    
    /// Returns the active root's child if the given route is the one currently rooted.
    ///
    /// Use this to act on the root coordinator without assuming it is active — e.g. a
    /// deep link that only makes sense once the user is authenticated:
    ///
    ///     if let authenticated = hasRoot(\.authenticated)?.unwrap(AuthenticatedCoordinator.self) {
    ///         // ...
    ///     }
    ///
    /// Root coordinator routes are erased to `AnyCoordinator`, so call
    /// `unwrap(_:)` to get back to your own coordinator's API.
    ///
    /// - Returns: The active root's child, or `nil` if a different route is rooted.
    func hasRoot<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>
    ) -> Output? {
        guard let item = stack.root?.activeSlot?.item,
              item.route == .declared(route) else { return nil }
        return item.child as? Output
    }

    /// Whether the given view route is the one currently rooted.
    func hasRoot<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>
    ) -> Bool {
        stack.root?.activeSlot?.item.route == .declared(route)
    }

    @discardableResult func root<Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Void, Output>>
    ) -> Output {
        self._root(route)
    }

    @discardableResult func root<Output: View>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Void, Output>>
    ) -> Self {
        self._root(route)
    }

    @discardableResult func root<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>
    ) -> Output {
        self._root(route)
    }

    @discardableResult func root<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>
    ) -> Self {
        self._root(route)
    }

    @discardableResult func root<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>,
        _ input: Input
    ) -> Output {
        self._root(route, input: input)
    }

    @discardableResult func root<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>,
        _ input: Input
    ) -> Self {
        self._root(route, input: input)
    }

    // MARK: - View controller roots
    //
    // Declared in the extension rather than added to the protocol: a new requirement
    // would have to be satisfied by every existing conformer, and nothing here needs
    // dynamic dispatch.

    /// Switches to a root that is a plain `UIViewController`.
    @discardableResult func root(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Void, Screen>>
    ) -> Self {
        self._root(route)
    }

    @discardableResult func root<Input>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Screen>>,
        _ input: Input
    ) -> Self {
        self._root(route, input: input)
    }

    @discardableResult func root(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Void, Screen>>,
        animation: Animation?
    ) -> Self {
        self._root(route, animation: animation)
    }

    @discardableResult func root<Input>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Screen>>,
        _ input: Input,
        animation: Animation?
    ) -> Self {
        self._root(route, input: input, animation: animation)
    }

    /// Whether the given view controller route is the one currently rooted.
    func hasRoot<Input>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Screen>>
    ) -> Bool {
        stack.root?.activeSlot?.item.route == .declared(route)
    }

    // MARK: - Animation overloads (call-site animation, default params not allowed in protocol)

    @discardableResult func root<Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Void, Output>>,
        animation: Animation?
    ) -> Output {
        self._root(route, animation: animation)
    }

    @discardableResult func root<Output: View>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Void, Output>>,
        animation: Animation?
    ) -> Self {
        self._root(route, animation: animation)
    }

    @discardableResult func root<Input, Output: Coordinatable>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>,
        _ input: Input,
        animation: Animation?
    ) -> Output {
        self._root(route, input: input, animation: animation)
    }

    @discardableResult func root<Input, Output: View>(
        _ route: KeyPath<Self, Transition<Self, RootSwitch, Input, Output>>,
        _ input: Input,
        animation: Animation?
    ) -> Self {
        self._root(route, input: input, animation: animation)
    }
}

// MARK: - Imperative Route ID Generator

/// Generates unique IDs for imperative route calls to avoid keyPath collisions.
/// Uses negative values to avoid collision with KeyPath.hashValue (typically positive).
private enum ImperativeRouteId {
    nonisolated(unsafe) private static var _counter = Int.min
    static func next() -> Int {
        defer { _counter += 1 }
        return _counter
    }
}
