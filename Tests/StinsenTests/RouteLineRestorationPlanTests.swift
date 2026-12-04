import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
final class RouteLineRestorationPlanTests: XCTestCase {
    func testAppSelectedMarketRestoresItsLineAndShowsCandidate() async throws {
        let data = try await savedMarketLine()
        let tabs = RecordTestTabs(initialTab: 0)
        let fixture = RecordTabFixture(tabs: tabs)
        var candidate: RouteLineRestorationCandidate?

        let count = await tabs.restoreTabbedRouteLineSnapshot(from: data) { value in
            candidate = value
            return .restoreCurrentTab
        }

        XCTAssertEqual(count.opened, 2)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(tabs.child.activeTab, 0)
        XCTAssertEqual((fixture.bar.selectedIndex), 0)
        XCTAssertEqual(candidate?.savedTabIdentifier, "market")
        XCTAssertEqual(candidate?.screenIdentifiers,
                       ["carList", "carDetail"])
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertEqual(market.received, ["market", "car-123"])
        XCTAssertEqual(market.captureRouteLineSnapshot().steps.count, 2)
    }

    func testAppSelectedSellRejectsSavedMarketLineWithOnlyMarketRegistered() async throws {
        let data = try await savedMarketLine()
        let tabs = RecordTestTabs(initialTab: 1)
        let fixture = RecordTabFixture(tabs: tabs)

        let count = await tabs.restoreTabbedRouteLineSnapshot(from: data)

        XCTAssertEqual(count.opened, 0)
        XCTAssertFalse(count.completed)
        XCTAssertEqual(tabs.child.activeTab, 1)
        XCTAssertEqual(fixture.bar.selectedIndex, 1)
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertTrue(market.received.isEmpty)
    }

    func testPlanCanStopBeforeSecondScreenOrDiscard() async throws {
        let data = try await savedMarketLine()

        let shortened = RecordTestTabs(initialTab: 0)
        let shortenedFixture = RecordTabFixture(tabs: shortened)
        let shortenedCount = await shortened.restoreTabbedRouteLineSnapshot(from: data) { _ in .prefix(1) }
        XCTAssertEqual(shortenedCount.opened, 1)
        XCTAssertTrue(shortenedCount.completed)
        XCTAssertEqual(shortenedFixture.bar.selectedIndex, 0)
        let market = try XCTUnwrap(shortened.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertEqual(market.received, ["market"])

        let discarded = RecordTestTabs(initialTab: 0)
        let discardedFixture = RecordTabFixture(tabs: discarded)
        let discardedCount = await discarded.restoreTabbedRouteLineSnapshot(from: data) { _ in .discard }
        XCTAssertEqual(discardedCount.opened, 0)
        XCTAssertFalse(discardedCount.completed)
        XCTAssertEqual(discardedFixture.bar.selectedIndex, 0)
        let untouched = try XCTUnwrap(discarded.child.allItems[0].presentable as? RecordMarketCoordinator)
        XCTAssertTrue(untouched.received.isEmpty)
    }

    func testMalformedOrIncompatibleLineOpensNoScreens() async throws {
        let tabs = RecordTestTabs(initialTab: 0)
        let fixture = RecordTabFixture(tabs: tabs)
        let malformed = await tabs.restoreTabbedRouteLineSnapshot(from: Data("{".utf8))
        let incompatible = TabbedRouteLineSnapshot(
            tabIdentifier: "market",
            line: RouteLineSnapshot(version: 99, steps: [
                .init(identifier: "carList",
                      input: try JSONEncoder().encode("market"))
            ])
        )
        let oldVersion = await tabs.restoreTabbedRouteLineSnapshot(from: try JSONEncoder().encode(incompatible))
        XCTAssertEqual(malformed.opened, 0)
        XCTAssertFalse(malformed.completed)
        XCTAssertEqual(oldVersion.opened, 0)
        XCTAssertFalse(oldVersion.completed)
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
        let saved = try XCTUnwrap(source.captureTabbedRouteLineSnapshot())
        XCTAssertEqual(saved.tabIdentifier, "market")

        let restored = RecordErasedTabs()
        let fixture = RecordTabFixture(tabs: restored)
        let count = await restored.restoreTabbedRouteLineSnapshot(from: try JSONEncoder().encode(saved))
        XCTAssertEqual(count.opened, 1)
        XCTAssertTrue(count.completed)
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
        let saved = try XCTUnwrap(tabs.captureTabbedRouteLineSnapshot())
        XCTAssertEqual(saved.tabIdentifier, "market")
        XCTAssertEqual(saved.line.steps.map(\.identifier),
                       ["carList", "carDetail"])
        return try JSONEncoder().encode(saved)
    }

    private func waitForRecordedLine(_ market: RecordMarketCoordinator, count: Int) async {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if market.captureRouteLineSnapshot().steps.count == count && !market.host.hasActiveTransition { return }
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
private final class RecordMarketCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<RecordMarketCoordinator>(initial: \RecordMarketCoordinator.start)
    @Root var start = makeStart
    @Route(.push) var carList = makeCarList
    @Route(.push) var carDetail = makeCarDetail
    var received: [String] = []
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\RecordMarketCoordinator.carList),
         RouteLineEntry(\RecordMarketCoordinator.carDetail)]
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
