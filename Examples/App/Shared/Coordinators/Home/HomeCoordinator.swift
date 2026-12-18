import Foundation
import SwiftUI

import Stinsen

final class HomeCoordinator: NavigationCoordinatable {    
    let stack = NavigationStack(initial: \HomeCoordinator.start)    

    @Root var start = makeStart
    
    let todosStore: TodosStore
    let authenticatedRouter: TabRouter<AuthenticatedCoordinator>
    
    init(todosStore: TodosStore, authenticatedRouter: TabRouter<AuthenticatedCoordinator>) {
        self.todosStore = todosStore
        self.authenticatedRouter = authenticatedRouter
    }
    
    deinit {
        print("Deinit HomeCoordinator")
    }
}
