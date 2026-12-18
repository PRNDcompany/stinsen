//
//  Q2SelectTabGuardTests.swift
//  StinsenHostedTests
//
//  Q2.4 (T9). Three ways in to the same selection: `TabRouter.selectTab`, `TabCoordinatable.selectTab`
//  and the public `TabChild.activeTab` setter. An index outside the tabs (negative, or `count` and up),
//  or any index before the tabs exist (`allItems == nil`, until `setupAllTabs()` runs), used to reach
//  `allItems[activeTab]` in the setter's `didSet` and crash the process.
//
//  Contract, per entry point and per kind of bad value: nothing crashes, `activeTab` keeps its value,
//  `activeTabDidChange` does not fire, `activeItem` is untouched, the DEBUG assert hook is not called
//  (the report is a log, not an assertion) and exactly one misuse report is recorded naming the index.
//  A valid selection made right after is the sentinel: it is announced exactly once, so a count of 0
//  before it is not a subscription that never worked.
//
//  The "before the tabs exist" state is a declarative coordinator (`startingItems`) nobody has asked
//  for a view, a view controller, `focusFirst` or `setupAllTabs()` yet: `allItems` is nil there.
//

import XCTest
import SwiftUI
import UIKit
import Combine
@testable import Stinsen

@MainActor
private final class GuardTabs: TabCoordinatable {
    let child = TabChild(startingItems: [\GuardTabs.first, \GuardTabs.second])

    @Route(tabItem: makeTabItem) var first = makeFirst
    @Route(tabItem: makeTabItem) var second = makeSecond

    func makeFirst() -> some View { Text("first") }
    func makeSecond() -> some View { Text("second") }
    func makeTabItem(isActive: Bool) -> some View { EmptyView() }
}

@MainActor
final class Q2SelectTabGuardTests: XCTestCase {

    private enum EntryPoint {
        case router, coordinator, setter
    }

    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?
    private var asserted = 0
    private var reports: [String] = []
    private var subscription: AnyCancellable?
    private var announced: [Int] = []

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        asserted = 0
        reports = []
        announced = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        PresentationMisuse.assertHandler = { [unowned self] _ in self.asserted += 1 }
        PresentationMisuse.observer = { [unowned self] message in self.reports.append(message) }
    }

    override func tearDown() {
        subscription = nil
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    private func select(_ index: Int, through entry: EntryPoint, on tabs: GuardTabs) {
        switch entry {
        case .router: TabRouter(coordinator: tabs).selectTab(index)
        case .coordinator: tabs.selectTab(index)
        case .setter: tabs.child.activeTab = index
        }
    }

    private func listen(to tabs: GuardTabs) {
        subscription = tabs.child.activeTabDidChange.sink { [unowned self] index in self.announced.append(index) }
    }

    /// The tabs exist (`allItems` has two), the bad index is `index`.
    private func assertOutOfRangeIsIgnored(_ index: Int, through entry: EntryPoint) {
        let tabs = GuardTabs()
        tabs.setupAllTabs()
        listen(to: tabs)

        select(index, through: entry, on: tabs)

        XCTAssertEqual(tabs.child.activeTab, 0, "an index outside the tabs leaves the selection where it was")
        XCTAssertNil(tabs.child.activeItem, "no tab was chosen, so no tab became the active item")
        XCTAssertEqual(announced, [], "an ignored selection is not announced")
        XCTAssertEqual(asserted, 0, "the report is a log, it does not assert")
        XCTAssertEqual(reports.count, 1, "one misuse report: \(reports)")
        XCTAssertTrue(reports.first?.contains("\(index)") ?? false, "the report names the index: \(reports)")
        XCTAssertTrue(reports.first?.contains("2 tab") ?? false, "the report names the tab count: \(reports)")

        // Sentinel: the subscription works and a valid selection still goes through.
        select(1, through: entry, on: tabs)
        XCTAssertEqual(announced, [1])
        XCTAssertEqual(tabs.child.activeTab, 1)
        XCTAssertNotNil(tabs.child.activeItem)
        XCTAssertEqual(reports.count, 1, "a valid selection reports nothing")
        XCTAssertEqual(asserted, 0)
    }

    /// `allItems` is nil: nothing has set the tabs up yet. Index 1 would be fine afterwards.
    private func assertBeforeSetupIsIgnored(through entry: EntryPoint) {
        let tabs = GuardTabs()
        XCTAssertNil(tabs.child.allItems, "premise: the tabs do not exist yet")
        listen(to: tabs)

        select(1, through: entry, on: tabs)

        XCTAssertEqual(tabs.child.activeTab, 0, "a selection before the tabs exist leaves the selection where it was")
        XCTAssertNil(tabs.child.activeItem)
        XCTAssertEqual(announced, [], "an ignored selection is not announced")
        XCTAssertEqual(asserted, 0, "the report is a log, it does not assert")
        XCTAssertEqual(reports.count, 1, "one misuse report: \(reports)")
        XCTAssertTrue(reports.first?.contains("1") ?? false, "the report names the index: \(reports)")
        XCTAssertTrue(reports.first?.contains("not ready") ?? false, "the report says the tabs are not ready: \(reports)")

        // Sentinel: once the tabs are set up the same selection goes through.
        tabs.setupAllTabs()
        select(1, through: entry, on: tabs)
        XCTAssertEqual(announced, [1])
        XCTAssertEqual(tabs.child.activeTab, 1)
        XCTAssertEqual(reports.count, 1, "a valid selection reports nothing")
        XCTAssertEqual(asserted, 0)
    }

    func testRouterSelectTab_indexOutOfRange_isIgnoredAndReported() {
        assertOutOfRangeIsIgnored(-1, through: .router)
    }

    func testCoordinatorSelectTab_indexOutOfRange_isIgnoredAndReported() {
        assertOutOfRangeIsIgnored(2, through: .coordinator)
    }

    func testActiveTabSetter_indexOutOfRange_isIgnoredAndReported() {
        assertOutOfRangeIsIgnored(99, through: .setter)
    }

    func testRouterSelectTab_beforeTabsAreSetUp_isIgnoredAndReported() {
        assertBeforeSetupIsIgnored(through: .router)
    }

    func testCoordinatorSelectTab_beforeTabsAreSetUp_isIgnoredAndReported() {
        assertBeforeSetupIsIgnored(through: .coordinator)
    }

    func testActiveTabSetter_beforeTabsAreSetUp_isIgnoredAndReported() {
        assertBeforeSetupIsIgnored(through: .setter)
    }
}
