import Foundation
import SwiftUI

/// The TabCoordinatable is used to represent a coordinator with a TabView
@preconcurrency
@MainActor
public protocol TabCoordinatable: Coordinatable, ChildCoordinatorExposing {
    typealias Route = TabRoute
    var child: TabChild { get }

    associatedtype CustomizeViewType: View

    /**
     Implement this function if you wish to customize the view on all views and child coordinators, for instance, if you wish to change the `tintColor` or inject an `EnvironmentObject`.

     - Parameter view: The input view.

     - Returns: The modified view.
     */
    func customize(_ view: AnyView) -> CustomizeViewType

    /**
     Searches the tabbar for the first route that matches the route and makes it the active tab.

     - Parameter route: The route that will be focused.

     - Throws: `FocusError.routeNotFound`
               if the route is not one of this coordinator's tabs.
     */
    @discardableResult func focusFirst<Output: Coordinatable>(
        _ route: KeyPath<Self, Content<Self, Output>>
    ) throws -> Output

    /**
     Searches the tabbar for the first route that matches the route and makes it the active tab.

     - Parameter route: The route that will be focused.

     - Throws: `FocusError.routeNotFound`
               if the route is not one of this coordinator's tabs.
     */
    @discardableResult func focusFirst<Output: View>(
        _ route: KeyPath<Self, Content<Self, Output>>
    ) throws -> Self
}

extension TabCoordinatable {

    /// The tabs that are themselves coordinators, unwrapped from any erasure box.
    ///
    /// A teardown cascade needs these: closing the screen that holds a tab coordinator
    /// removes its tabs' screens too, and each tab that is a coordinator keeps its own
    /// records and its own `onDismiss` closures.
    ///
    /// Read from `allItems` rather than from `startingItems`, so a coordinator built with
    /// the imperative `addTab` is included — those have no key paths at all.
    var tabbedCoordinators: [any Coordinatable] {
        (child.allItems ?? []).compactMap { $0.presentable as? any Coordinatable }
    }
}

public extension TabCoordinatable {
    func dismissChild<T: Coordinatable>(coordinator: T, action: (() -> Void)?) {
        // A tab cannot be closed by what it shows: nothing is closed and `action` does not run.
        // `dismissCoordinator` marked the child as asked to close before handing it up, and
        // nothing will close it, so the mark is taken back or a second call would be reported
        // as "already closed".
        if let navigation = coordinator as? any NavigationCoordinatable {
            Self.clearDismissalRequest(of: navigation)
        }
        PresentationMisuse.report("""
            Stinsen: \(type(of: coordinator)) asked \(type(of: self)) to dismiss it, but a tab \
            coordinator cannot close the screens it shows. Nothing was closed.
            """)
    }

    private static func clearDismissalRequest<C: NavigationCoordinatable>(of coordinator: C) {
        coordinator.stack.dismissalRequested = false
    }

    var parent: ChildDismissable? {
        get {
            return child.parent
        } set {
            child.parent = newValue
        }
    }

    func setupAllTabs() {
        var all: [TabChildItem] = []

        for abs in self.child.startingItems {
            let ina = self[keyPath: abs]

            if let val = ina as? Outputable {
                all.append(
                    TabChildItem(
                        presentable: val.using(coordinator: self),
                        keyPathIsEqual: {
                            let lhs = abs as! PartialKeyPath<Self>
                            let rhs = $0 as! PartialKeyPath<Self>
                            return (lhs == rhs)
                        },
                        tabItem: { [unowned self] in
                            val.tabItem(active: $0, coordinator: self)
                        },
                        tabBarItem: { [unowned self] in
                            val.tabBarItem(coordinator: self)
                        },
                        onTapped: { [unowned self] isRepeat in
                            val.onTapped(isRepeat, coordinator: self)
                        }
                    )
                )
            }
        }

        self.child.allItems = all
    }

    func customize(_ view: AnyView) -> some View {
        return view
    }

    func view() -> AnyView {
        AnyView(
            TabCoordinatableView(
                paths: self.child.startingItems,
                coordinator: self,
                customize: customize
            )
        )
    }

    /// The tabs as a real `UITabBarController`.
    ///
    /// The same `TabChild` drives both this and the SwiftUI `TabView` from `view()`, so
    /// `focusFirst`, `selectTab` and the re-tap callback behave identically either way.
    ///
    /// - Note: `customize(_:)` does not apply here — it is a SwiftUI view modifier and there
    ///   is no SwiftUI view to modify. `configure(_:)` is the hook for this path, and it
    ///   receives the `UITabBarController` itself.
    ///
    ///   The two are counterparts, not equivalents. Anything `customize` does to the SwiftUI
    ///   *environment* has no expression here, because each tab is hosted individually — an
    ///   `.environmentObject` injected around a `TabView` reaches its tabs, while one
    ///   injected around a `UITabBarController` would reach nothing. Inject those in the tabs
    ///   themselves.
    func viewController() -> UIViewController {
        if child.allItems == nil {
            setupAllTabs()
        }
        let tabBarController = CoordinatorTabBarController(coordinator: self, child: child)
        configure(tabBarController)
        #if DEBUG
        if tabBarController.delegate !== tabBarController {
            print("""
                Stinsen: \(type(of: self)) replaced its UITabBarController's delegate in \
                configure(_:). Selection is kept in step through that delegate, so tapping \
                the tab you are already on is no longer observable and selectTab/focusFirst \
                no longer follow the user's taps. Forward to the previous delegate instead \
                of replacing it.
                """)
        }
        #endif
        return tabBarController
    }

    /// The index of the first tab declared with `route`.
    ///
    /// Only the tabs this coordinator has — `child.allItems` — are searched, so a route that
    /// is declared on the coordinator but was left out of `startingItems` is not found.
    private func indexOfTab(_ route: AnyKeyPath) throws -> Int {
        if child.allItems == nil {
            setupAllTabs()
        }

        guard let index = child.allItems.firstIndex(where: { $0.keyPathIsEqual(route) }) else {
            throw FocusError.routeNotFound
        }
        return index
    }

    @discardableResult func focusFirst<Output: Coordinatable>(
        _ route: KeyPath<Self, Content<Self, Output>>
    ) throws -> Output {
        let index = try indexOfTab(route)

        // The tab for `route` was built from the closure `Content<Self, Output>` holds, so this
        // cannot fail; it throws rather than trapping if that is ever not so, and before the
        // selection moves.
        guard let output = child.allItems[index].presentable as? Output else {
            throw FocusError.routeNotFound
        }

        self.child.activeTab = index

        return output
    }

    @discardableResult func focusFirst<Output: View>(
        _ route: KeyPath<Self, Content<Self, Output>>
    ) throws -> Self {
        self.child.activeTab = try indexOfTab(route)

        return self
    }

    // MARK: - Imperative Tab API

    /// Adds a view as a tab.
    @discardableResult
    func addTab<Content: View, TabItem: View>(
        _ view: Content,
        tabItem: @escaping (Bool) -> TabItem,
        onTapped: ((Bool) -> Void)? = nil
    ) -> Self {
        if child.allItems == nil { child.allItems = [] }

        child.allItems.append(
            TabChildItem(
                presentable: AnyView(view),
                keyPathIsEqual: { _ in false },
                tabItem: { AnyView(tabItem($0)) },
                tabBarItem: { nil },
                onTapped: { isRepeat in onTapped?(isRepeat) }
            )
        )

        if child.allItems.count == 1 {
            child.activeItem = child.allItems[0]
        }

        return self
    }

    /// Adds a coordinator as a tab.
    @discardableResult
    func addTab<Output: Coordinatable, TabItem: View>(
        _ coordinator: Output,
        tabItem: @escaping (Bool) -> TabItem,
        onTapped: ((Bool, Output) -> Void)? = nil
    ) -> Output {
        if child.allItems == nil { child.allItems = [] }

        child.allItems.append(
            TabChildItem(
                presentable: coordinator,
                keyPathIsEqual: { _ in false },
                tabItem: { AnyView(tabItem($0)) },
                tabBarItem: { nil },
                onTapped: { isRepeat in onTapped?(isRepeat, coordinator) }
            )
        )

        if child.allItems.count == 1 {
            child.activeItem = child.allItems[0]
        }

        return coordinator
    }

    /// Adds a view as a tab, described for both hosts.
    @discardableResult
    func addTab<Content: View, TabItem: View>(
        _ view: Content,
        tabItem: @escaping (Bool) -> TabItem,
        tabBarItem: @escaping () -> UITabBarItem,
        onTapped: ((Bool) -> Void)? = nil
    ) -> Self {
        if child.allItems == nil { child.allItems = [] }

        child.allItems.append(
            TabChildItem(
                presentable: AnyView(view),
                keyPathIsEqual: { _ in false },
                tabItem: { AnyView(tabItem($0)) },
                tabBarItem: { tabBarItem() },
                onTapped: { isRepeat in onTapped?(isRepeat) }
            )
        )

        if child.allItems.count == 1 {
            child.activeItem = child.allItems[0]
        }

        return self
    }

    /// Adds a coordinator as a tab, described for both hosts.
    @discardableResult
    func addTab<Output: Coordinatable, TabItem: View>(
        _ coordinator: Output,
        tabItem: @escaping (Bool) -> TabItem,
        tabBarItem: @escaping () -> UITabBarItem,
        onTapped: ((Bool, Output) -> Void)? = nil
    ) -> Output {
        if child.allItems == nil { child.allItems = [] }

        child.allItems.append(
            TabChildItem(
                presentable: coordinator,
                keyPathIsEqual: { _ in false },
                tabItem: { AnyView(tabItem($0)) },
                tabBarItem: { tabBarItem() },
                onTapped: { isRepeat in onTapped?(isRepeat, coordinator) }
            )
        )

        if child.allItems.count == 1 {
            child.activeItem = child.allItems[0]
        }

        return coordinator
    }

    /// Adds a view as a tab without a tab item (for custom tab bars).
    @discardableResult
    func addTab<Content: View>(_ view: Content) -> Self {
        addTab(view, tabItem: { _ in EmptyView() })
    }

    /// Adds a coordinator as a tab without a tab item (for custom tab bars).
    @discardableResult
    func addTab<Output: Coordinatable>(_ coordinator: Output) -> Output {
        addTab(coordinator, tabItem: { (_: Bool) in EmptyView() })
    }

    /// Selects the tab at the given index.
    func selectTab(_ index: Int) {
        child.activeTab = index
    }
}
