import Foundation
import SwiftUI
import UIKit
import Combine

struct TabChildItem {
    let presentable: ViewPresentable
    let keyPathIsEqual: (Any) -> Bool
    let tabItem: (Bool) -> AnyView

    /// How this tab looks to a `UITabBarController`.
    ///
    /// Returns `nil` when the route only declared a SwiftUI tab item. A SwiftUI view
    /// cannot become a `UITabBarItem` — the two describe a tab in different terms, and
    /// rendering one into an image to fake the other would be worse than saying so.
    let tabBarItem: () -> UITabBarItem?

    let onTapped: (Bool) -> Void
}

/// Wrapper around childCoordinators
/// Used so that you don't need to write @Published
@preconcurrency
@MainActor
public class TabChild: ObservableObject {
    weak var parent: ChildDismissable?
    public let startingItems: [AnyKeyPath]
    
    @Published var activeItem: TabChildItem!
    
    var allItems: [TabChildItem]!
    
    public var activeTab: Int {
        didSet {
            // The one place that knows whether `activeTab` names a tab: `selectTab` (router and
            // coordinator) and this setter all end here. An index outside the tabs, or any index
            // before the tabs exist, would trap on `allItems[activeTab]` below, so it is put back
            // and reported instead. Nothing is announced and no tab changes. (The same value again is not a change.)
            if activeTab != oldValue, !(allItems?.indices.contains(activeTab) ?? false) {
                let rejected = activeTab
                let count: Int? = allItems?.count
                let found = count.map { "there are \($0) tab(s)" } ?? "the tabs are not ready yet"
                activeTab = oldValue
                PresentationMisuse.report(
                    "Stinsen: activeTab \(rejected) names no tab (\(found)). The selection stays at \(oldValue).",
                    assertInDebug: false
                )
                return
            }
            // Only the user tapping a tab is announced to `onTapped`, as UIKit does with
            // `didSelect`: choosing a tab from code (`selectTab`, `focusFirst`, this setter)
            // is not a tap, and was reported as a re-tap whenever it named the showing tab.
            if isUserSelection {
                allItems[activeTab].onTapped(oldValue == activeTab)
            }
            // Announced even when the value did not change, so a re-tap is observable.
            activeTabDidChange.send(activeTab)
            guard oldValue != activeTab else { return }
            let newItem = allItems[activeTab]
            self.activeItem = newItem
        }
    }

    /// Set while `userSelectedTab(_:)` assigns, so `activeTab`'s `didSet` can tell the
    /// user's tap from a selection made in code.
    private var isUserSelection = false

    /// The user chose the tab at `index`, by tapping it in the tab bar.
    ///
    /// Selects it like assigning `activeTab` does and additionally announces it to the
    /// tab's `onTapped`, with `isRepeat` set when it was already the active tab.
    func userSelectedTab(_ index: Int) {
        isUserSelection = true
        defer { isUserSelection = false }
        activeTab = index
    }

    /// Fires whenever `activeTab` is assigned.
    ///
    /// `activeItem` is `@Published` but only changes when the tab actually changes, and
    /// it carries the item rather than the index — neither of which is what a
    /// `UITabBarController` needs to keep its selection in step.
    let activeTabDidChange = PassthroughSubject<Int, Never>()
    
    public init(startingItems: [AnyKeyPath], activeTab: Int = 0) {
        self.startingItems = startingItems
        self.activeTab = activeTab
    }

    /// Imperative initializer - use with `addTab` methods on TabCoordinatable
    public convenience init(activeTab: Int = 0) {
        self.init(startingItems: [], activeTab: activeTab)
        self.allItems = []
    }
}

extension TabChild {
    public var allItemViews: [AnyView]? {
        guard allItems != nil else { return nil }
        guard !allItems.isEmpty else { return nil }
        return allItems.map { $0.presentable.view() }
    }
}
