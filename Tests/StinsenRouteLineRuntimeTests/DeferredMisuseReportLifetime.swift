import XCTest
@testable import Stinsen

/// Test-only ownership boundary for routes that may report on a later main-queue turn.
/// A test starts a scope before installing its report handlers and ends it before restoring
/// them. Clearing the records makes every deferred failure path return without reporting.
@MainActor
enum DeferredMisuseReportLifetime {
    private static var hosts: [NavigationHost]?

    static func begin() {
        precondition(hosts == nil, "a report lifetime is already active")
        hosts = []
    }

    static func register(_ host: NavigationHost) {
        hosts?.append(host)
    }

    static func end() {
        guard let owned = hosts else { return }
        for host in owned.reversed() { host.teardown() }
        hosts = nil
    }
}
