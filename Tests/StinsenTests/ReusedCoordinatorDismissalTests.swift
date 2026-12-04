import SwiftUI
import XCTest
@testable import Stinsen

@MainActor
private final class ReusedDismissChild: NavigationCoordinatable {
    let stack = CoordinatorStack<ReusedDismissChild>(initial: \.main)
    @Root var main = makeMain

    func makeMain() -> some View { Text("child") }
}

@MainActor
private final class ReusedDismissParent: NavigationCoordinatable {
    let stack = CoordinatorStack<ReusedDismissParent>(initial: \.main)
    @Root var main = makeMain
    @Route(.push) var child = makeChild
    let retainedChild: ReusedDismissChild

    init(child: ReusedDismissChild) { retainedChild = child }
    func makeMain() -> some View { Text("parent") }
    func makeChild() -> ReusedDismissChild { retainedChild }
}

@MainActor
final class ReusedCoordinatorDismissalTests: XCTestCase {
    func testDismissCoordinator_sameInstanceRoutedFromNewParentClosesAgain() {
        let child = ReusedDismissChild()
        let first = ReusedDismissParent(child: child)
        first.setupRoot()
        _ = first.route(to: \.child)
        XCTAssertTrue(child.parent === first)
        XCTAssertEqual(first.stack.value.count, 1)

        child.dismissCoordinator()
        XCTAssertEqual(first.stack.value.count, 0, "first parent must release the child")
        XCTAssertNil(child.parent)

        let second = ReusedDismissParent(child: child)
        second.setupRoot()
        _ = second.route(to: \.child)
        XCTAssertTrue(child.parent === second, "the same child must attach to the new parent")
        XCTAssertEqual(second.stack.value.count, 1)

        child.dismissCoordinator()
        XCTAssertEqual(second.stack.value.count, 0, "the reused child must close from its new parent")
        XCTAssertNil(child.parent)
    }
}
