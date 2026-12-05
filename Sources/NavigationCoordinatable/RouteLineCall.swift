import Foundation
import os

public extension NavigationCoordinatable {
    /// Wraps the body of a coordinator function that opens a screen, so the screen is saved
    /// as that call: the function name and its Codable arguments. A matching
    /// `RouteLineEntry(call:replay:)` in `routeLineEntries` opens the same screen again on restore.
    ///
    /// The first argument is the function name with its argument labels, like Swift's
    /// `#function` (`"routeToFilter(type:meta:)"`). The saved identifier defaults to it.
    /// Pass the same app-owned `name` to this call and its `RouteLineEntry` registration
    /// to keep opening the screen after a function rename.
    ///
    /// The call is saved only when the body leaves exactly one new screen in this
    /// coordinator's own stack. A body that opens none, several, or opens its screen through
    /// another coordinator is not saved, and the snapshot line ends at that screen. A body that
    /// throws is not saved either. When captured calls nest, the outermost call is the one saved.
    /// `args` are encoded when the call returns, so later changes to a reference-type argument do
    /// not alter the saved input.
    ///
    /// The body is synchronous: an `async` function cannot be wrapped, because another route could
    /// land between its suspension points. On a coordinator that is not a `RouteLineProviding`,
    /// this only runs `perform`.
    @discardableResult
    func captureRouteCall<Args: Codable, Result>(
        _ call: String,
        _ args: Args,
        name: String? = nil,
        _ perform: () throws -> Result
    ) rethrows -> Result {
        guard self is any RouteLineProviding else { return try perform() }

        // `unboundHost`: asking must not bind this coordinator to a host, and a call that
        // opens nothing must stay a no-op.
        let host = unboundHost
        let before = host.storedRecordIDs
        let result = try perform()
        let added = host.storedRecordIDs.subtracting(before)

        guard added.count == 1, let id = added.first else {
            RouteLineCallLog.notMarked(call, newRecords: added.count)
            return result
        }
        guard let input = try? JSONEncoder().encode(args) else {
            RouteLineCallLog.notMarked(call, newRecords: added.count)
            return result
        }
        host.markRouteLineCall(
            RouteLineCall(identifier: name ?? call, input: input),
            onRecordWith: id
        )
        return result
    }
}

private enum RouteLineCallLog {
    private static let logger = Logger(subsystem: "Stinsen", category: "route-line-call")

    /// Quiet on purpose: a call that opens no screen of its own is often legitimate, so this
    /// is a debug log and never an assertion.
    static func notMarked(_ name: String, newRecords: Int) {
        #if DEBUG
        logger.debug("captureRouteCall \(name, privacy: .public) was not saved (new screens: \(newRecords))")
        #endif
    }
}
