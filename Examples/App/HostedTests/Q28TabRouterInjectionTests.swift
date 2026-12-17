//
//  Q28TabRouterInjectionTests.swift
//  StinsenHostedTests
//
//  Q2.8. 2.x injected a `TabRouter` into the SwiftUI environment, so a screen under a tab could
//  say `@EnvironmentObject var router: TabRouter<SomeTabs>`. 3.0 does not inject it (each navigation
//  screen is its own UIHostingController, out of reach of any `.environmentObject` on the TabView),
//  yet the old spelling still compiles. The example app's `HomeScreen` was written that way: its
//  favourite-todo button reads the router from the environment, and SwiftUI stops the process with
//  "No ObservableObject of type TabRouter<AuthenticatedCoordinator> found" the moment it does.
//
//  This runs the example app's own `AuthenticatedCoordinator` (the tab coordinator the app's
//  `StinsenApp` shows with `.view()`), with one favourite in its `TodosStore`, in a window on the
//  app's scene, and activates the button `HomeScreen` draws for that favourite, through the
//  accessibility action SwiftUI attaches to a Button. What the button does is read the router and
//  route.
//
//  Before the fix the router is read from the environment, nothing is there, and the process ends
//  inside that read: the whole hosted run stops at this test, it does not fail politely.
//  After the fix the button is given the coordinator's router, and the contract is: the Todos tab
//  becomes the active tab and the `todo` route is on the Todos coordinator's stack.
//
//  Waiting is for events only: the button appearing (`awaitObserved`, a turn-end observer) and the
//  route arriving on the stack (the same). No fixed delay, no retry loop.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen
@testable import StinsenApp

@MainActor
final class Q28TabRouterInjectionTests: XCTestCase {

    private var window: UIWindow?
    private var username: String?

    override func tearDown() {
        window?.rootViewController = nil
        window?.isHidden = true
        window = nil
        if let username {
            UserDefaults.standard.removeObject(forKey: "stored+\(username)")
        }
        username = nil
        super.tearDown()
    }

    func testFavoriteButtonOnHome_routesToTheTodoOnTheTodosTab() throws {
        let username = "q28-\(UUID().uuidString)"
        self.username = username
        let tabs = AuthenticatedCoordinator(user: User(username: username, accessToken: "q28"))

        var favorite = Todo(name: "Q28 favorite")
        favorite.isFavorite = true
        tabs.todosStore.all = [favorite]

        let window = AppHostWindow.make()
        self.window = window
        window.rootViewController = UIHostingController(rootView: tabs.view())
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        XCTAssertEqual(tabs.child.activeTab, 0, "premise: Home is the first tab and the one showing")

        var button: NSObject?
        let appeared = awaitObserved("HomeScreen draws a button for the favourite todo") {
            button = Self.firstElement(labeled: favorite.name, in: window)
            return button != nil
        }
        let found = try XCTUnwrap(appeared ? button : nil, "no accessibility element labelled \(favorite.name) under the window")

        let todos = try XCTUnwrap(
            tabs.child.allItems[1].presentable as? NavigationViewCoordinator<TodosCoordinator>,
            "premise: the second tab is the Todos navigation coordinator"
        ).child
        XCTAssertFalse(todos.stack.value.map(\.route.name).contains("todo"), "premise: no todo is open yet")

        // The one action under test. Before the fix the process ends inside it.
        XCTAssertTrue(found.accessibilityActivate(), "the favourite button accepted the activation")

        awaitObserved("the todo route is on the Todos stack") {
            todos.stack.value.map(\.route.name).contains("todo")
        }
        XCTAssertEqual(tabs.child.activeTab, 1, "the favourite button focused the Todos tab")
        XCTAssertTrue(todos.stack.value.map(\.route.name).contains("todo"), "and opened the todo there")
    }

    // MARK: - Finding the button

    /// First accessibility element labelled `label` under `root`, looking through the view tree and
    /// through each view's accessibility elements (that is where SwiftUI puts a Button).
    private static func firstElement(labeled label: String, in root: NSObject) -> NSObject? {
        var seen = Set<ObjectIdentifier>()
        func search(_ object: NSObject, depth: Int) -> NSObject? {
            guard depth < 60, seen.insert(ObjectIdentifier(object)).inserted else { return nil }
            if !(object is UIWindow), !(object is UIViewController), object.accessibilityLabel == label {
                return object
            }
            var children: [NSObject] = []
            if let view = object as? UIView {
                children += view.subviews
            }
            if let listed = object.accessibilityElements {
                children += listed.compactMap { $0 as? NSObject }
            }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for index in 0..<count {
                    if let element = object.accessibilityElement(at: index) as? NSObject {
                        children.append(element)
                    }
                }
            }
            for child in children {
                if let hit = search(child, depth: depth + 1) { return hit }
            }
            return nil
        }
        return search(root, depth: 0)
    }
}
