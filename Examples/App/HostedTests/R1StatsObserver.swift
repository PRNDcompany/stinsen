//
//  R1StatsObserver.swift
//  StinsenHostedTests
//
//  R1.3a. Reads the host's DEBUG counters (wakeStats, busySignalStats) out of the
//  app process the hosted tests run in, so a full HostedTests run reports them. A measuring
//  instrument: it asserts nothing and changes no test.
//
//  Registered by the bundle's principal class (INFOPLIST_KEY_NSPrincipalClass), which XCTest
//  instantiates once when the bundle loads. One line when the whole bundle is over:
//
//      R1STATS {"total": {...}, "byClass": {"<TestClass>": {...}}}
//
//  Each section has the same shape:
//      wakeStats       {reason: {wakes, progressed}}
//      busySignalStats {outcome: count}
//      waitStats       {how a route line wait ended: count}; "deadlineSucceeded.<path>" is a wait
//                      that came true with no signal and was found true at its deadline
//
//  watchdogStats   {"failedAbsent" | "released": count}, the 3 s transition watchdog firing on a live token;
//                  also under "watchdogByTest": {"<Class>.<test>": {...}}, only for cases it fired in
//
//  Per test class: the counters are read before and after each test case and the difference is
//  added to its class. A counter that went down across a case is taken as cleared, and only what
//  it holds after is counted.
//

import XCTest
import Foundation
@testable import Stinsen

@objc(R1StatsObserver)
final class R1StatsObserver: NSObject, XCTestObservation {
    #if DEBUG
    private struct Snapshot {
        var wake: [String: [String: Int]] = [:]
        var busy: [String: Int] = [:]
        var wait: [String: Int] = [:]
        var watchdog: [String: Int] = [:]
    }

    private var before = Snapshot()
    private var totals = Snapshot()
    private var byClass: [String: Snapshot] = [:]
    private var watchdogByTest: [String: [String: Int]] = [:]

    // XCTest calls its observers on the main thread; the counters are main-actor state.
    private static func read() -> Snapshot {
        MainActor.assumeIsolated { readOnMain() }
    }

    @MainActor private static func readOnMain() -> Snapshot {
        var snapshot = Snapshot()
        for (reason, stat) in NavigationHost.wakeStats {
            snapshot.wake[reason.rawValue] = ["wakes": stat.wakes, "progressed": stat.progressed]
        }
        for (signal, count) in NavigationHost.busySignalStats {
            snapshot.busy[signal.rawValue] = count
        }
        snapshot.wait = NavigationHost.waitStats
        snapshot.watchdog = NavigationHost.watchdogStats
        return snapshot
    }

    /// `after - before`, or `after` for a counter that went down (cleared in between).
    private static func gain(_ after: Int, _ before: Int) -> Int { after >= before ? after - before : after }

    private static func add(_ target: inout Snapshot, from after: Snapshot, since before: Snapshot) {
        for (key, fields) in after.wake {
            for (field, value) in fields {
                target.wake[key, default: [:]][field, default: 0] += gain(value, before.wake[key]?[field] ?? 0)
            }
        }
        for (key, value) in after.busy {
            target.busy[key, default: 0] += gain(value, before.busy[key] ?? 0)
        }
        for (key, value) in after.wait {
            target.wait[key, default: 0] += gain(value, before.wait[key] ?? 0)
        }
        for (key, value) in after.watchdog {
            target.watchdog[key, default: 0] += gain(value, before.watchdog[key] ?? 0)
        }
    }

    private static func json(_ snapshot: Snapshot) -> [String: Any] {
        ["wakeStats": snapshot.wake, "busySignalStats": snapshot.busy, "waitStats": snapshot.wait, "watchdogStats": snapshot.watchdog]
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
        var fired = Snapshot()
        Self.add(&fired, from: after, since: before)
        if fired.watchdog.values.contains(where: { $0 > 0 }) {
            watchdogByTest["\(type(of: testCase)).\(testCase.name.split(separator: " ").last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "]")) } ?? "")"] = fired.watchdog.filter { $0.value > 0 }
        }
    }

    func testBundleDidFinish(_ testBundle: Bundle) {
        var out = ["total": Self.json(totals)] as [String: Any]
        out["byClass"] = byClass.mapValues { Self.json($0) }
        out["watchdogByTest"] = watchdogByTest
        guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]) else { return }
        print("R1STATS " + String(decoding: data, as: UTF8.self))
    }
    #endif
}
