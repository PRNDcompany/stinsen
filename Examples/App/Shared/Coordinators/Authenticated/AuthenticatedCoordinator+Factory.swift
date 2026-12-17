import Foundation
import SwiftUI
import UIKit
import Stinsen

extension AuthenticatedCoordinator {
    func makeTestbed()  -> NavigationViewCoordinator<TestbedEnvironmentObjectCoordinator> {
        return NavigationViewCoordinator(TestbedEnvironmentObjectCoordinator())
    }
    
    @ViewBuilder func makeTestbedTab(isActive: Bool) -> some View {
        Image(systemName: "bed.double" + (isActive ? ".fill" : ""))
        Text("Testbed")
    }
    
    func onTestbedTapped(_ isRepeat: Bool, coordinator: NavigationViewCoordinator<TestbedEnvironmentObjectCoordinator>) {
        if isRepeat {
            coordinator.child.popToRoot()
        }
    }

    func makeHome() -> HomeCoordinator {
        return HomeCoordinator(todosStore: todosStore, authenticatedRouter: TabRouter(coordinator: self))
    }
    
    @ViewBuilder func makeHomeTab(isActive: Bool) -> some View {
        Image(systemName: "house" + (isActive ? ".fill" : ""))
        Text("Home")
    }
    
    func makeTodos() -> NavigationViewCoordinator<TodosCoordinator> {
        return NavigationViewCoordinator(TodosCoordinator(todosStore: todosStore))
    }
    
    @ViewBuilder func makeTodosTab(isActive: Bool) -> some View {
        Image(systemName: "folder" + (isActive ? ".fill" : ""))
        Text("Todos")
    }
    
    func makeProfile() -> NavigationViewCoordinator<ProfileCoordinator> {
        return NavigationViewCoordinator(ProfileCoordinator(user: user))
    }
    
    @ViewBuilder func makeProfileTab(isActive: Bool) -> some View {
        Image(systemName: "person.crop.circle" + (isActive ? ".fill" : ""))
        Text("Profile")
    }
}

// The same four tabs for a `UITabBarController`, which is what the UIKit entry point
// (`viewController()`) hosts them in. A SwiftUI `tabItem:` cannot be read from there, so
// without these the tab bar shows four unlabelled buttons and nothing can find "Testbed".
extension AuthenticatedCoordinator {
    func makeHomeTabBarItem() -> UITabBarItem {
        UITabBarItem(title: "Home", image: UIImage(systemName: "house"), selectedImage: UIImage(systemName: "house.fill"))
    }

    func makeTodosTabBarItem() -> UITabBarItem {
        UITabBarItem(title: "Todos", image: UIImage(systemName: "folder"), selectedImage: UIImage(systemName: "folder.fill"))
    }

    func makeProfileTabBarItem() -> UITabBarItem {
        UITabBarItem(title: "Profile", image: UIImage(systemName: "person.crop.circle"), selectedImage: UIImage(systemName: "person.crop.circle.fill"))
    }

    func makeTestbedTabBarItem() -> UITabBarItem {
        UITabBarItem(title: "Testbed", image: UIImage(systemName: "bed.double"), selectedImage: UIImage(systemName: "bed.double.fill"))
    }
}
