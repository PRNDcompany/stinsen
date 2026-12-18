import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
final class RouteLineRestorationPlanTests: XCTestCase {
    func testAppSelectedMarketRestoresItsLineAndShowsCandidate() async throws {
        let data = try await savedMarketLine()
        let tabs = RouteLineTestTabs(initialTab: 0)
        let fixture = RouteLineTabFixture(tabs: tabs)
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
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RouteLineMarketCoordinator)
        XCTAssertEqual(market.received, ["market", "car-123"])
        XCTAssertEqual(market.captureRouteLineSnapshot().steps.count, 2)
    }

    func testAppSelectedSellRejectsSavedMarketLineWithOnlyMarketRegistered() async throws {
        let data = try await savedMarketLine()
        let tabs = RouteLineTestTabs(initialTab: 1)
        let fixture = RouteLineTabFixture(tabs: tabs)

        let count = await tabs.restoreTabbedRouteLineSnapshot(from: data)

        XCTAssertEqual(count.opened, 0)
        XCTAssertFalse(count.completed)
        XCTAssertEqual(tabs.child.activeTab, 1)
        XCTAssertEqual(fixture.bar.selectedIndex, 1)
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RouteLineMarketCoordinator)
        XCTAssertTrue(market.received.isEmpty)
    }

    func testPlanCanStopBeforeSecondScreenOrDiscard() async throws {
        let data = try await savedMarketLine()

        let shortened = RouteLineTestTabs(initialTab: 0)
        let shortenedFixture = RouteLineTabFixture(tabs: shortened)
        let shortenedCount = await shortened.restoreTabbedRouteLineSnapshot(from: data) { _ in .prefix(1) }
        XCTAssertEqual(shortenedCount.opened, 1)
        XCTAssertTrue(shortenedCount.completed)
        XCTAssertEqual(shortenedFixture.bar.selectedIndex, 0)
        let market = try XCTUnwrap(shortened.child.allItems[0].presentable as? RouteLineMarketCoordinator)
        XCTAssertEqual(market.received, ["market"])

        let discarded = RouteLineTestTabs(initialTab: 0)
        let discardedFixture = RouteLineTabFixture(tabs: discarded)
        let discardedCount = await discarded.restoreTabbedRouteLineSnapshot(from: data) { _ in .discard }
        XCTAssertEqual(discardedCount.opened, 0)
        XCTAssertFalse(discardedCount.completed)
        XCTAssertEqual(discardedFixture.bar.selectedIndex, 0)
        let untouched = try XCTUnwrap(discarded.child.allItems[0].presentable as? RouteLineMarketCoordinator)
        XCTAssertTrue(untouched.received.isEmpty)
    }

    func testMalformedOrIncompatibleLineOpensNoScreens() async throws {
        let tabs = RouteLineTestTabs(initialTab: 0)
        let fixture = RouteLineTabFixture(tabs: tabs)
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
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RouteLineMarketCoordinator)
        XCTAssertTrue(market.received.isEmpty)
    }

    func testErasedMarketCoordinatorStillRecordsAndRestores() async throws {
        let source = RouteLineErasedTabs()
        let sourceFixture = RouteLineTabFixture(tabs: source)
        let sourceBox = try XCTUnwrap(source.child.allItems[0].presentable as? AnyCoordinator)
        let sourceMarket = try XCTUnwrap(sourceBox.baseObject as? RouteLineMarketCoordinator)
        sourceMarket.route(to: \RouteLineMarketCoordinator.carList, "market")
        await waitForRouteLine(sourceMarket, count: 1)
        XCTAssertEqual(sourceFixture.bar.selectedIndex, 0)
        let saved = try XCTUnwrap(source.captureTabbedRouteLineSnapshot())
        XCTAssertEqual(saved.tabIdentifier, "market")

        let restored = RouteLineErasedTabs()
        let fixture = RouteLineTabFixture(tabs: restored)
        let count = await restored.restoreTabbedRouteLineSnapshot(from: try JSONEncoder().encode(saved))
        XCTAssertEqual(count.opened, 1)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.bar.selectedIndex, 0)
        let restoredBox = try XCTUnwrap(restored.child.allItems[0].presentable as? AnyCoordinator)
        let restoredMarket = try XCTUnwrap(restoredBox.baseObject as? RouteLineMarketCoordinator)
        XCTAssertEqual(restoredMarket.received, ["market"])
    }

    private func savedMarketLine() async throws -> Data {
        let tabs = RouteLineTestTabs(initialTab: 0)
        let fixture = RouteLineTabFixture(tabs: tabs)
        let market = try XCTUnwrap(tabs.child.allItems[0].presentable as? RouteLineMarketCoordinator)
        market.route(to: \RouteLineMarketCoordinator.carList, "market")
        await waitForRouteLine(market, count: 1)
        market.route(to: \RouteLineMarketCoordinator.carDetail, "car-123")
        await waitForRouteLine(market, count: 2)
        XCTAssertEqual(fixture.bar.selectedIndex, 0)
        let saved = try XCTUnwrap(tabs.captureTabbedRouteLineSnapshot())
        XCTAssertEqual(saved.tabIdentifier, "market")
        XCTAssertEqual(saved.line.steps.map(\.identifier),
                       ["carList", "carDetail"])
        return try JSONEncoder().encode(saved)
    }

    /// Suspends until the host has nothing in flight and the line holds `count` steps. Not failing on the
    /// ceiling: the saved line asserted afterwards says what was missing.
    private func waitForRouteLine(_ market: RouteLineMarketCoordinator, count: Int) async {
        await awaitHostIdleAsync(of: [market.host], "the route line holds \(count) steps", until: {
            market.captureRouteLineSnapshot().steps.count == count
        }, timeout: 3, failsOnTimeout: false)
    }
}

@MainActor
private final class RouteLineTabFixture {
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
private final class RouteLineTestTabs: TabCoordinatable {
    let child: TabChild
    @Route(tabItem: makeTabItem, tabBarItem: makeTabBarItem) var market = makeMarket
    @Route(tabItem: makeTabItem, tabBarItem: makeTabBarItem) var sell = makeSell

    init(initialTab: Int) {
        child = TabChild(startingItems: [\RouteLineTestTabs.market, \RouteLineTestTabs.sell],
                         activeTab: initialTab)
    }

    func makeMarket() -> RouteLineMarketCoordinator { RouteLineMarketCoordinator() }
    func makeSell() -> RouteLineSellCoordinator { RouteLineSellCoordinator() }
    func makeTabItem(isActive: Bool) -> some View { EmptyView() }
    func makeTabBarItem() -> UITabBarItem { UITabBarItem(title: "tab", image: nil, tag: 0) }
}

@MainActor
private final class RouteLineErasedTabs: TabCoordinatable {
    let child = TabChild(startingItems: [\RouteLineErasedTabs.market])
    @Route(tabItem: makeTabItem, tabBarItem: makeTabBarItem) var market = makeMarket

    func makeMarket() -> AnyCoordinator { AnyCoordinator(RouteLineMarketCoordinator()) }
    func makeTabItem(isActive: Bool) -> some View { EmptyView() }
    func makeTabBarItem() -> UITabBarItem { UITabBarItem(title: "market", image: nil, tag: 0) }
}

@MainActor
private final class RouteLineMarketCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<RouteLineMarketCoordinator>(initial: \RouteLineMarketCoordinator.start)
    @Root var start = makeStart
    @Route(.push) var carList = makeCarList
    @Route(.push) var carDetail = makeCarDetail
    var received: [String] = []
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\RouteLineMarketCoordinator.carList),
         RouteLineEntry(\RouteLineMarketCoordinator.carDetail)]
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
private final class RouteLineSellCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<RouteLineSellCoordinator>(initial: \RouteLineSellCoordinator.start)
    @Root var start = makeStart
    func makeStart() -> some View { Text("sell") }
}
