import Foundation

/// One screen to open, optionally followed by a line inside its child coordinator.
public struct RouteLineStep: Codable {
    public let identifier: String
    public let input: Data
    public let children: [RouteLineStep]

    public init(identifier: String, input: Data, children: [RouteLineStep] = []) {
        self.identifier = identifier
        self.input = input
        self.children = children
    }

    /// Encodes a route's input as JSON, using the same representation as a saved line.
    public init<Input: Encodable>(identifier: String, input: Input, children: [RouteLineStep] = []) throws {
        self.init(identifier: identifier, input: try JSONEncoder().encode(input), children: children)
    }
}

/// How a line opens its screens. Restoring suppresses animation and marks presentation
/// contexts as restoring; showing animates only the last requested screen.
public enum RouteLineOpenMode {
    case restore
    case show

    func presentationContext(animated: Bool) -> PresentationContext {
        switch self {
        case .restore: PresentationContext(animated: false, isRestoring: true)
        case .show: PresentationContext(animated: animated, isRestoring: false)
        }
    }
}

/// The number of screens opened and whether the whole requested line opened.
public struct RouteLineOpenOutcome {
    public let opened: Int
    public let completed: Bool

    init(opened: Int, completed: Bool) {
        self.opened = opened
        self.completed = completed
    }
}

public extension RouteLineProviding {
    /// Opens the supplied screen line above this coordinator's current screen. The first
    /// unknown name or invalid input ends the line with `completed` false and the number
    /// opened so far. An empty line completes with zero opened. In `.show`, only the last
    /// requested step in depth-first order animates; earlier steps do not.
    ///
    /// For deep links, register app-owned stable names on `RouteLineEntry` rather than
    /// relying on route property or function names. A recorded function must pass the
    /// same name to `captureRouteCall(name:)` and `RouteLineEntry(name:)`. Both entries
    /// with a duplicate identifier are omitted. Macro-generated registrations cannot
    /// discover routes declared in protocol extensions; register those entries manually.
    /// If a recorded function opens its child screen itself, the saved child line is not
    /// opened again and `completed` is false. That function's own routing uses its normal
    /// presentation context.
    @discardableResult
    func openRouteLine(_ steps: [RouteLineStep], mode: RouteLineOpenMode) async -> RouteLineOpenOutcome {
        let host = self.host
        await host.beginRouteLineOpen()
        defer { host.endRouteLineOpen() }
        return await openLine(steps, routes: resolvedRouteLineEntries(), mode: mode,
                              animateFinalStep: true)
    }
}

extension RouteLineProviding {
    func openLine(_ steps: [RouteLineStep], routes: [ResolvedRouteLineEntry], mode: RouteLineOpenMode,
                  animateFinalStep: Bool) async -> RouteLineOpenOutcome {
        var opened = 0
        for (index, step) in steps.enumerated() {
            let isFinalStep = animateFinalStep && index == steps.count - 1
            guard let route = routes.first(where: { $0.identifier == step.identifier }),
                  route.entry.decodeInput(step.input) != nil else { return .init(opened: opened, completed: false) }

            let host = self.host
            guard await host.waitForBase() else { return .init(opened: opened, completed: false) }
            let before = host.storedRecordIDs
            host.restorationContext = mode.presentationContext(animated: isFinalStep && step.children.isEmpty)
            let outcome = route.entry.reopen(self, step.input)
            // The new record has captured its context. A route arriving while we wait below
            // must use the normal presentation context.
            host.restorationContext = nil
            if case .failed = outcome { return .init(opened: opened, completed: false) }
            let added = host.storedRecordIDs.subtracting(before)
            guard let record = host.records.first(where: {
                added.contains($0.id) && route.matches($0)
            }) else {
                return .init(opened: opened, completed: false)
            }
            // A replayed call can open its child's screens itself; those are not opened twice.
            let childAlreadyOpened = (record.childObject as? any RouteLineProviding)
                .map { !$0.unboundHost.storedRecordIDs.isEmpty } ?? false
            let arrived = await host.waitForArrival(of: record.id)
            guard arrived else {
                host.discardPendingRecord(with: record.id)
                return .init(opened: opened, completed: false)
            }
            opened += 1

            if !step.children.isEmpty {
                // A key path route hands its child back from `reopen`; a replayed call does
                // not, so the child is the screen's own coordinator.
                let object: AnyObject?
                if route.entry.callName != nil {
                    object = record.childObject
                    if childAlreadyOpened { return .init(opened: opened, completed: false) }
                } else if case .child(let child) = outcome {
                    object = child
                } else {
                    object = nil
                }
                guard let child = object as? any RouteLineProviding else {
                    return .init(opened: opened, completed: false)
                }
                let childRoutes = child.resolvedRouteLineEntries()
                let result = await child.openLine(step.children, routes: childRoutes, mode: mode,
                                                  animateFinalStep: isFinalStep)
                opened += result.opened
                if !result.completed { return .init(opened: opened, completed: false) }
            }
        }
        return .init(opened: opened, completed: true)
    }
}
