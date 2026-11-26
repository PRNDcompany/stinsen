import Foundation
import SwiftUI
import Stinsen

final class AuthenticatedCoordinator: TabCoordinatable {
    var child = TabChild(
        startingItems: [
            \AuthenticatedCoordinator.home,
            \AuthenticatedCoordinator.todos,
            \AuthenticatedCoordinator.profile,
            \AuthenticatedCoordinator.testbed
        ]
    )
    
    let todosStore: TodosStore
    let user: User

    @Route(tabItem: makeHomeTab, tabBarItem: makeHomeTabBarItem) var home = makeHome
    @Route(tabItem: makeTodosTab, tabBarItem: makeTodosTabBarItem) var todos = makeTodos
    @Route(tabItem: makeProfileTab, tabBarItem: makeProfileTabBarItem) var profile = makeProfile
    @Route(tabItem: makeTestbedTab, tabBarItem: makeTestbedTabBarItem, onTapped: onTestbedTapped) var testbed = makeTestbed
    
    init(user: User) {
        self.todosStore = TodosStore(user: user)
        self.user = user
    }
    
    deinit {
        print("Deinit AuthenticatedCoordinator")
    }
}
