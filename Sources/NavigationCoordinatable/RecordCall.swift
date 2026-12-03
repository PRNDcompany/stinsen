import Foundation
import os

public extension NavigationCoordinatable {
    /// Wraps the body of a coordinator function that opens a screen, so the screen is saved
    /// as that call: the function name and its Codable arguments. A matching
    /// `RecordRoute(call:replay:)` in `recordRoutes` opens the same screen again on restore.
    ///
    /// `name` is the function name with its argument labels, like Swift's `#function`
    /// (`"routeToFilter(type:meta:)"`), so overloads stay apart. The saved identifier is
    /// `"<coordinator type>.<name>"`.
    ///
    /// The call is saved only when the body leaves exactly one new screen in this
    /// coordinator's own stack. A body that opens none, several, or opens its screen through
    /// another coordinator is not saved, and the snapshot line ends at that screen. A body that
    /// throws is not saved either. When recorded calls nest, the outermost call is the one saved.
    /// `args` are encoded when the call returns, so later changes to a reference-type argument do
    /// not alter the saved input.
    ///
    /// The body is synchronous: an `async` function cannot be wrapped, because another route could
    /// land between its suspension points. On a coordinator that is not a `RecordRouteProviding`,
    /// this only runs `perform`.
    @discardableResult
    func recordCall<Args: Codable, Result>(
        _ name: String,
        _ args: Args,
        _ perform: () throws -> Result
    ) rethrows -> Result {
        guard self is any RecordRouteProviding else { return try perform() }

        // `unboundHost`: asking must not bind this coordinator to a host, and a call that
        // opens nothing must stay a no-op.
        let host = unboundHost
        let before = host.storedRecordIDs
        let result = try perform()
        let added = host.storedRecordIDs.subtracting(before)

        guard added.count == 1, let id = added.first else {
            RecordCallLog.notMarked(name, newRecords: added.count)
            return result
        }
        guard let input = try? JSONEncoder().encode(args) else {
            RecordCallLog.notMarked(name, newRecords: added.count)
            return result
        }
        host.markCall(
            RecordedCall(identifier: "\(String(describing: type(of: self))).\(name)", input: input),
            onRecordWith: id
        )
        return result
    }
}

private enum RecordCallLog {
    private static let logger = Logger(subsystem: "Stinsen", category: "record-call")

    /// Quiet on purpose: a call that opens no screen of its own is often legitimate, so this
    /// is a debug log and never an assertion.
    static func notMarked(_ name: String, newRecords: Int) {
        #if DEBUG
        logger.debug("recordCall \(name, privacy: .public) was not saved (new screens: \(newRecords))")
        #endif
    }
}
