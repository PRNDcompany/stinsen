import Foundation
import SwiftUI
import Stinsen

struct HomeScreen: View {
    private let authenticatedRouter: TabRouter<AuthenticatedCoordinator>
    @ObservedObject private var todosStore: TodosStore

    var body: some View {
        ScrollView {
            if todosStore.favorites.isEmpty {
                InfoText("Welcome to Stinsenapp! If you had any todo's marked as your favorites, they would show up on this page.")
            } else {
                InfoText("Welcome to Stinsenapp! Here are your favorite todos:")
                VStack {
                    ForEach(todosStore.favorites) { todo in
                        Button(todo.name) {
                            _ = try? authenticatedRouter
                                .focusFirst(\.todos)
                                .child
                                .popToRoot()
                                .route(to: \.todo, todo.id)
                        }
                    }
                }
                .padding(18)
            }
        }
        .navigationTitle(with: "Home")
    }
    
    init(todosStore: TodosStore, authenticatedRouter: TabRouter<AuthenticatedCoordinator>) {
        self.todosStore = todosStore
        self.authenticatedRouter = authenticatedRouter
    }
}

struct HomeScreen_Previews: PreviewProvider {
    static var previews: some View {
        let user = User(username: "user@example.com", accessToken: UUID().uuidString)
        HomeScreen(todosStore: TodosStore(user: user), authenticatedRouter: TabRouter(coordinator: AuthenticatedCoordinator(user: user)))
    }
}

