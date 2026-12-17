import XCTest
@testable import Stinsen
import SwiftUI

// Test coordinator that intentionally creates a retain cycle
final class LeakyTestCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<LeakyTestCoordinator>(initial: \LeakyTestCoordinator.start)
    
    @Root var start = makeStart
    
    // Strong reference to self to create a retain cycle
    var strongSelfReference: LeakyTestCoordinator?
    
    init() {
        // Create retain cycle
        strongSelfReference = self
    }
    
    deinit {
        print("[TEST] LeakyTestCoordinator deinit called")
    }
    
    @ViewBuilder func makeStart() -> some View {
        Text("Test")
    }
}

// Test coordinator without retain cycle
final class NonLeakyTestCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<NonLeakyTestCoordinator>(initial: \NonLeakyTestCoordinator.start)
    
    @Root var start = makeStart
    
    deinit {
        print("[TEST] NonLeakyTestCoordinator deinit called")
    }
    
    @ViewBuilder func makeStart() -> some View {
        Text("Test")
    }
}

// The detector now reports through its own record and signal (`reports`, `checkDidFinish`), so the tests wait for
// the check to run to its end instead of for 2.5 s on the clock, and read what it found. They used to assert
// nothing: whether a leak was caught was only visible on the console. The coordinators are the same two, tracked
// by `trackForMemoryLeak()`, which is `CoordinatorMemoryLeakDetector.trackClosed` called on the coordinator itself;
// Stinsen's own closing paths call `trackClosed` directly (see `NavigationHost.release`). The alert is off here:
// there is no app to show it in.
@MainActor
class MemoryLeakDetectionTests: XCTestCase {

    override func setUp() {
        super.setUp()
        #if DEBUG
        CoordinatorMemoryLeakDetector.shared.resetForTesting()
        CoordinatorMemoryLeakDetector.showsAlert = false
        #endif
    }

    override func tearDown() {
        #if DEBUG
        CoordinatorMemoryLeakDetector.shared.resetForTesting()
        #endif
        super.tearDown()
    }

    func testMemoryLeakDetection() {
        #if DEBUG
        let detector = CoordinatorMemoryLeakDetector.shared
        let expectation = XCTestExpectation(description: "Memory leak detection")
        detector.checkDidFinish = { type, _ in
            if type == "LeakyTestCoordinator" { expectation.fulfill() }
        }

        // Create a coordinator with a retain cycle
        var leakyCoordinator: LeakyTestCoordinator? = LeakyTestCoordinator()

        // Track it for memory leak
        leakyCoordinator?.trackForMemoryLeak()

        // Clear our reference
        leakyCoordinator = nil

        // The check runs two seconds after it was tracked; the ceiling is not what the test waits for.
        wait(for: [expectation], timeout: 4.0)
        let found = detector.reports.filter { $0.coordinatorType == "LeakyTestCoordinator" }
        XCTAssertEqual(found.count, 1, "the coordinator with the retain cycle is reported once")
        XCTAssertEqual(found.first?.reason, "closed")
        #endif
    }

    func testNoMemoryLeakForProperlyDeallocatedCoordinator() {
        #if DEBUG
        let detector = CoordinatorMemoryLeakDetector.shared
        let expectation = XCTestExpectation(description: "No memory leak for proper deallocation")
        detector.checkDidFinish = { type, _ in
            if type == "NonLeakyTestCoordinator" { expectation.fulfill() }
        }

        // Create a coordinator without retain cycle
        var nonLeakyCoordinator: NonLeakyTestCoordinator? = NonLeakyTestCoordinator()

        // Track it for memory leak
        nonLeakyCoordinator?.trackForMemoryLeak()

        // Clear our reference - it should deallocate properly
        nonLeakyCoordinator = nil

        // The check has run to its end, and found nothing to report.
        wait(for: [expectation], timeout: 4.0)
        XCTAssertTrue(detector.reports.filter { $0.coordinatorType == "NonLeakyTestCoordinator" }.isEmpty,
                      "a coordinator that was released is not reported")
        #endif
    }

    func testTheSameCoordinatorTrackedTwiceIsReportedOnce() {
        #if DEBUG
        let detector = CoordinatorMemoryLeakDetector.shared
        let expectation = XCTestExpectation(description: "The check ran to its end")
        detector.checkDidFinish = { type, _ in
            if type == "LeakyTestCoordinator" { expectation.fulfill() }
        }
        var leakyCoordinator: LeakyTestCoordinator? = LeakyTestCoordinator()
        // Two paths that both let go of it inside the two seconds, as a pop and a cascade do.
        leakyCoordinator?.trackForMemoryLeak(reason: "popped")
        leakyCoordinator?.trackForMemoryLeak(reason: "detached")
        leakyCoordinator = nil

        wait(for: [expectation], timeout: 4.0)
        let found = detector.reports.filter { $0.coordinatorType == "LeakyTestCoordinator" }
        XCTAssertEqual(found.map(\.reason), ["popped"], "one record, under the reason that came first")
        #endif
    }
}
