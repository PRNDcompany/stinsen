//
//  TestCoordinators.swift
//  StinsenTests
//
//  Coordinators several test files build on. They sat at the bottom of
//  `NavigationCoordinatableTests.swift`; they moved here, unchanged, so that the app-hosted
//  test target (`Examples/App`, `StinsenHostedTests`) can reference this file without also
//  compiling every test in that one.
//

import SwiftUI
@testable import Stinsen

@MainActor
final class TestNavigationCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<TestNavigationCoordinator>(initial: \.mainView)

    @Root var mainView = makeMainView
    @Route(.push) var detailView = makeDetailView
    @Route(.push) var secondDetailView = makeSecondDetailView
    @Route(.push) var detailWithInput = makeDetailWithInput
    @Route(.push) var childCoordinator = makeChildCoordinator
    @Route(.push) var opaqueChild = makeOpaqueChild
    @Root var alternativeRoot = makeAlternativeRoot
    @Root var animatedRoot = makeAnimatedRoot

    func makeMainView() -> some View {
        Text("Main")
    }

    func makeDetailView() -> some View {
        Text("Detail")
    }

    func makeSecondDetailView() -> some View {
        Text("Second Detail")
    }

    func makeDetailWithInput(_ input: String) -> some View {
        Text("Detail: \(input)")
    }

    func makeChildCoordinator() -> TestChildCoordinator {
        TestChildCoordinator()
    }

    func makeOpaqueChild() -> some Coordinatable {
        TestChildCoordinator()
    }

    func makeAlternativeRoot() -> some View {
        Text("Alternative Root")
    }

    func makeAnimatedRoot() -> some View {
        Text("Animated Root")
    }
}

@MainActor
final class TestChildCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<TestChildCoordinator>(initial: \.childMain)

    @Root var childMain = makeChildMain

    func makeChildMain() -> some View {
        Text("Child Main")
    }
}

@MainActor
final class ConcreteRootOutputCoordinator: NavigationCoordinatable {
    let stack: CoordinatorStack<ConcreteRootOutputCoordinator>
    var root: NavigationRoute<ConcreteRootOutputCoordinator, RootSwitch, Void, ConcreteRootChildCoordinator>

    @Root var inferredRoot = makeInferredRoot

    init() {
        root = NavigationRoute(wrappedValue: { _ in { ConcreteRootChildCoordinator() } })
        stack = NavigationStack(initial: \.root.wrappedValue)
    }

    func makeRoot() -> ConcreteRootChildCoordinator { ConcreteRootChildCoordinator() }
    func makeInferredRoot() -> TestChildCoordinator { TestChildCoordinator() }
}

@MainActor
final class ConcreteRootChildCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<ConcreteRootChildCoordinator>(initial: \.root)
    @Root var root = makeRoot
    func makeRoot() -> some View { Text("Concrete root") }
}
