//
//  R1StatsObserver.swift
//  StinsenHostedTests
//
//  R1.3a. Reads the host's DEBUG counters (pollingStats, wakeStats, busySignalStats) out of the
//  app process the hosted tests run in, so a full HostedTests run reports them. A measuring
//  instrument: it asserts nothing and changes no test.
//
//  Registered by the bundle's principal class (INFOPLIST_KEY_NSPrincipalClass), which XCTest
//  instantiates once when the bundle loads. One line when the whole bundle is over:
//
//      R1STATS {"total": {...}, "byClass": {"<TestClass>": {...}}}
//
//  Each section has the same shape:
//      pollingStats    {site: {scheduled, progressed}}
//      wakeStats       {reason: {wakes, progressed}}
//      busySignalStats {outcome: count}
//
//  Per test class: the counters are read before and after each test case and the difference is
//  added to its class. `R1CharacterizationTests` clears `pollingStats` between its own rows; a
//  counter that went down across a case is taken as cleared, and only what it holds after is
//  counted, so that class's pollingStats undercount what happened before each clearing.
//

import XCTest
import Foundation
@testable import Stinsen

@objc(R1StatsObserver)
final class R1StatsObserver: NSObject, XCTestObservation {
    #if DEBUG
    private struct Snapshot {
        var polling: [String: [String: Int]] = [:]
        var wake: [String: [String: Int]] = [:]
        var busy: [String: Int] = [:]
    }

    private var before = Snapshot()
    private var totals = Snapshot()
    private var byClass: [String: Snapshot] = [:]

    // XCTest calls its observers on the main thread; the counters are main-actor state.
    private static func read() -> Snapshot {
        MainActor.assumeIsolated { readOnMain() }
    }

    @MainActor private static func readOnMain() -> Snapshot {
        var snapshot = Snapshot()
        for (site, stat) in NavigationHost.pollingStats {
            snapshot.polling[site.rawValue] = ["scheduled": stat.scheduled, "progressed": stat.progressed]
        }
        for (reason, stat) in NavigationHost.wakeStats {
            snapshot.wake[reason.rawValue] = ["wakes": stat.wakes, "progressed": stat.progressed]
        }
        for (signal, count) in NavigationHost.busySignalStats {
            snapshot.busy[signal.rawValue] = count
        }
        return snapshot
    }

    /// `after - before`, or `after` for a counter that went down (cleared in between).
    private static func gain(_ after: Int, _ before: Int) -> Int { after >= before ? after - before : after }

    private static func add(_ target: inout Snapshot, from after: Snapshot, since before: Snapshot) {
        for (key, fields) in after.polling {
            for (field, value) in fields {
                target.polling[key, default: [:]][field, default: 0] += gain(value, before.polling[key]?[field] ?? 0)
            }
        }
        for (key, fields) in after.wake {
            for (field, value) in fields {
                target.wake[key, default: [:]][field, default: 0] += gain(value, before.wake[key]?[field] ?? 0)
            }
        }
        for (key, value) in after.busy {
            target.busy[key, default: 0] += gain(value, before.busy[key] ?? 0)
        }
    }

    private static func json(_ snapshot: Snapshot) -> [String: Any] {
        ["pollingStats": snapshot.polling, "wakeStats": snapshot.wake, "busySignalStats": snapshot.busy]
    }
    #endif

    override init() {
        super.init()
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    #if DEBUG
    func testCaseWillStart(_ testCase: XCTestCase) {
        before = Self.read()
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        let after = Self.read()
        Self.add(&totals, from: after, since: before)
        Self.add(&byClass[String(describing: type(of: testCase)), default: Snapshot()], from: after, since: before)
    }

    func testBundleDidFinish(_ testBundle: Bundle) {
        var out = ["total": Self.json(totals)] as [String: Any]
        out["byClass"] = byClass.mapValues { Self.json($0) }
        guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]) else { return }
        print("R1STATS " + String(decoding: data, as: UTF8.self))
    }
    #endif
}
