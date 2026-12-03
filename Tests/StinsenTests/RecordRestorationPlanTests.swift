import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
final class RecordRestorationPlanTests: XCTestCase {
    func testAppSelectedMarketRestoresItsLineAndShowsCandidate() async throws {
        let data = try await savedMarketLine()
        let tabs = RecordTestTabs(initialTab: 0)
        let fixture = RecordTabFixture(tabs: tabs)
        var candidate: RecordRestorationCandidate?

        let count = await tabs.restoreRecordedLine(from: data) { value in
            candidate = value
            return .restoreCurrentTab
        }

        XCTAssertEqual(count, 2)
        XCTAssertEqual(tabs.child.activeTab, 0)
        XCTAssertEqual((fixture.bar.selectedIndex), 0)
        XCTAssertEqual(candidate?.savedTabIdentifier, "RecordTestTabs.market")
        XCTAssertEqual(candidate?.screenIdentifiers,
                       ["RecordMarketCoordinator.carList", "RecordMarketCoordinator.carDetail"])
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertEqual(market.received, ["market", "car-123"])
        XCTAssertEqual(market.recordSnapshot().steps.count, 2)
    }

    func testAppSelectedSellRejectsSavedMarketLineWithOnlyMarketRegistered() async throws {
        let data = try await savedMarketLine()
        let tabs = RecordTestTabs(initialTab: 1)
        let fixture = RecordTabFixture(tabs: tabs)

        let count = await tabs.restoreRecordedLine(from: data)

        XCTAssertEqual(count, 0)
        XCTAssertEqual(tabs.child.activeTab, 1)
        XCTAssertEqual(fixture.bar.selectedIndex, 1)
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertTrue(market.received.isEmpty)
    }

    func testPlanCanChooseTypedMarketTabThenRestoreItsLine() async throws {
        let data = try await savedMarketLine()
        let tabs = RecordTestTabs(initialTab: 1)
        let fixture = RecordTabFixture(tabs: tabs)

        let count = await tabs.restoreRecordedLine(from: data) { _ in
            .selectTab(\RecordTestTabs.market)
        }

        XCTAssertEqual(count, 2)
        XCTAssertEqual(tabs.child.activeTab, 0)
        XCTAssertEqual(fixture.bar.selectedIndex, 0)
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertEqual(market.received, ["market", "car-123"])
    }

    func testPlanCanStopBeforeSecondScreenOrDiscard() async throws {
        let data = try await savedMarketLine()

        let shortened = RecordTestTabs(initialTab: 0)
        let shortenedFixture = RecordTabFixture(tabs: shortened)
        let shortenedCount = await shortened.restoreRecordedLine(from: data) { _ in .prefix(1) }
        XCTAssertEqual(shortenedCount, 1)
        XCTAssertEqual(shortenedFixture.bar.selectedIndex, 0)
        let market = try XCTUnwrap(shortened.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertEqual(market.received, ["market"])

        let discarded = RecordTestTabs(initialTab: 0)
        let discardedFixture = RecordTabFixture(tabs: discarded)
        let discardedCount = await discarded.restoreRecordedLine(from: data) { _ in .discard }
        XCTAssertEqual(discardedCount, 0)
        XCTAssertEqual(discardedFixture.bar.selectedIndex, 0)
        let untouched = try XCTUnwrap(discarded.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertTrue(untouched.received.isEmpty)
    }

    func testMalformedOrIncompatibleLineOpensNoScreens() async throws {
        let tabs = RecordTestTabs(initialTab: 0)
        let fixture = RecordTabFixture(tabs: tabs)
        let malformed = await tabs.restoreRecordedLine(from: Data("{".utf8))
        let incompatible = RecordTabbedSnapshot(
            tabIdentifier: "RecordTestTabs.market",
            line: RecordSnapshot(version: 99, steps: [
                .init(identifier: "RecordMarketCoordinator.carList",
                      input: try JSONEncoder().encode("market"))
            ])
        )
        let oldVersion = await tabs.restoreRecordedLine(from: try JSONEncoder().encode(incompatible))
        XCTAssertEqual(malformed, 0)
        XCTAssertEqual(oldVersion, 0)
        XCTAssertEqual(fixture.bar.selectedIndex, 0)
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertTrue(market.received.isEmpty)
    }

    func testErasedMarketCoordinatorStillRecordsAndRestores() async throws {
        let source = RecordErasedTabs()
        let sourceFixture = RecordTabFixture(tabs: source)
        let sourceBox = try XCTUnwrap(source.child.allItems[0].presentable as? AnyCoordinator)
        let sourceMarket = try XCTUnwrap(sourceBox.baseObject as? RecordMarketCoordinator)
        sourceMarket.route(to: \RecordMarketCoordinator.carList, "market")
        await waitForRecordedLine(sourceMarket, count: 1)
        XCTAssertEqual(sourceFixture.bar.selectedIndex, 0)
        let saved = try XCTUnwrap(source.recordedLine())
        XCTAssertEqual(saved.tabIdentifier, "RecordErasedTabs.market")

        let restored = RecordErasedTabs()
        let fixture = RecordTabFixture(tabs: restored)
        let count = await restored.restoreRecordedLine(from: try JSONEncoder().encode(saved))
        XCTAssertEqual(count, 1)
        XCTAssertEqual(fixture.bar.selectedIndex, 0)
        let restoredBox = try XCTUnwrap(restored.child.allItems[0].presentable as? AnyCoordinator)
        let restoredMarket = try XCTUnwrap(restoredBox.baseObject as? RecordMarketCoordinator)
        XCTAssertEqual(restoredMarket.received, ["market"])
    }

    private func savedMarketLine() async throws -> Data {
        let tabs = RecordTestTabs(initialTab: 0)
        let fixture = RecordTabFixture(tabs: tabs)
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RecordMarketCoordinator)
        market.route(to: \RecordMarketCoordinator.carList, "market")
        await waitForRecordedLine(market, count: 1)
        market.route(to: \RecordMarketCoordinator.carDetail, "car-123")
        await waitForRecordedLine(market, count: 2)
        XCTAssertEqual(fixture.bar.selectedIndex, 0)
        let saved = try XCTUnwrap(tabs.recordedLine())
        XCTAssertEqual(saved.tabIdentifier, "RecordTestTabs.market")
        XCTAssertEqual(saved.line.steps.map(\.identifier),
                       ["RecordMarketCoordinator.carList", "RecordMarketCoordinator.carDetail"])
        return try JSONEncoder().encode(saved)
    }

    private func waitForRecordedLine(_ market: RecordMarketCoordinator, count: Int) async {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if market.recordSnapshot().steps.count == count && !market.host.hasActiveTransition { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

@MainActor
private final class RecordTabFixture {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let bar: UITabBarController

    init<T: TabCoordinatable>(tabs: T) {
        bar = tabs.viewController() as! UITabBarController
        window.rootViewController = bar
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
    }

    deinit { window.isHidden = true }
}

@MainActor
private final class RecordTestTabs: TabCoordinatable {
    let child: TabChild
    @Route(tabItem: makeTabItem, tabBarItem: makeTabBarItem) var market = makeMarket
    @Route(tabItem: makeTabItem, tabBarItem: makeTabBarItem) var sell = makeSell

    init(initialTab: Int) {
        child = TabChild(startingItems: [\RecordTestTabs.market, \RecordTestTabs.sell],
                         activeTab: initialTab)
    }

    func makeMarket() -> RecordMarketCoordinator { RecordMarketCoordinator() }
    func makeSell() -> RecordSellCoordinator { RecordSellCoordinator() }
    func makeTabItem(isActive: Bool) -> some View { EmptyView() }
    func makeTabBarItem() -> UITabBarItem { UITabBarItem(title: "tab", image: nil, tag: 0) }
}

@MainActor
private final class RecordErasedTabs: TabCoordinatable {
    let child = TabChild(startingItems: [\RecordErasedTabs.market])
    @Route(tabItem: makeTabItem, tabBarItem: makeTabBarItem) var market = makeMarket

    func makeMarket() -> AnyCoordinator { AnyCoordinator(RecordMarketCoordinator()) }
    func makeTabItem(isActive: Bool) -> some View { EmptyView() }
    func makeTabBarItem() -> UITabBarItem { UITabBarItem(title: "market", image: nil, tag: 0) }
}

@MainActor
private final class RecordMarketCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<RecordMarketCoordinator>(initial: \RecordMarketCoordinator.start)
    @Root var start = makeStart
    @Route(.push) var carList = makeCarList
    @Route(.push) var carDetail = makeCarDetail
    var received: [String] = []
    var recordRoutes: [RecordRoute] {
        [RecordRoute(\RecordMarketCoordinator.carList),
         RecordRoute(\RecordMarketCoordinator.carDetail)]
    }
    func makeStart() -> UIViewController {
        UINavigationController(rootViewController: UIViewController())
    }
    func makeCarList(_ input: String) -> some View {
        received.append(input)
        return Text(input)
    }
    func makeCarDetail(_ input: String) -> some View {
        received.append(input)
        return Text(input)
    }
}

@MainActor
private final class RecordSellCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<RecordSellCoordinator>(initial: \RecordSellCoordinator.start)
    @Root var start = makeStart
    func makeStart() -> some View { Text("sell") }
}
