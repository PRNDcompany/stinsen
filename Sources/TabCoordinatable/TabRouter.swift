import SwiftUI
import Foundation

@preconcurrency
@MainActor
public class TabRouter<T>: Routable {
    public var coordinator: T {
        _coordinator.value as! T
    }
    
    private var _coordinator: WeakRef<AnyObject>
    
    public init(coordinator: T) {
        self._coordinator = WeakRef(value: coordinator as AnyObject)
    }
}

public extension TabRouter where T: TabCoordinatable {
    /**
     Searches the tabbar for the first route that matches the route and makes it the active tab.

     - Parameter route: The route that will be focused.

     - Throws: `FocusError.routeNotFound`
               if the route is not one of the coordinator's tabs.
     */
    @discardableResult func focusFirst<Output: Coordinatable>(
        _ route: KeyPath<T, Content<T, Output>>
    ) throws -> Output {
        try self.coordinator.focusFirst(route)
    }
    
    /**
     Searches the tabbar for the first route that matches the route and makes it the active tab.

     - Parameter route: The route that will be focused.

     - Throws: `FocusError.routeNotFound`
               if the route is not one of the coordinator's tabs.
     */
    @discardableResult func focusFirst<Output: View>(
        _ route: KeyPath<T, Content<T, Output>>
    ) throws -> T {
        try self.coordinator.focusFirst(route)
    }

    /// Selects the tab at the given index.
    func selectTab(_ index: Int) {
        coordinator.selectTab(index)
    }
}
