import Foundation

/// How a line opens its screens. Restoring suppresses animation and marks presentation
/// contexts as restoring; opening uses normal animation and context.
public enum RecordOpeningMode {
    case restore
    case open

    var presentationContext: PresentationContext {
        switch self {
        case .restore: PresentationContext(animated: false, isRestoring: true)
        case .open: PresentationContext(animated: true, isRestoring: false)
        }
    }
}

public extension RecordRouteProviding {
    /// Opens the supplied screen line above this coordinator's current screen. The first
    /// unknown name or invalid input ends the line and returns the number opened so far.
    func openRecordLine(_ steps: [RecordSnapshot.Step], mode: RecordOpeningMode) async -> Int {
        await openLine(steps, routes: resolvedRecordRoutes(), mode: mode).count
    }
}

extension RecordRouteProviding {
    func openLine(_ steps: [RecordSnapshot.Step], routes: [ResolvedRecordRoute], mode: RecordOpeningMode) async -> (count: Int, complete: Bool) {
        var opened = 0
        for step in steps {
            guard let route = routes.first(where: { $0.identifier == step.identifier }),
                  route.entry.decodeInput(step.input) != nil else { return (opened, false) }

            let host = self.host
            guard await host.waitForBase() else { return (opened, false) }
            let before = host.storedRecordIDs
            host.restorationContext = mode.presentationContext
            let outcome = route.entry.reopen(self, step.input)
            // The new record has captured its context. A route arriving while we wait below
            // must use the normal presentation context.
            host.restorationContext = nil
            if case .failed = outcome { return (opened, false) }
            let added = host.storedRecordIDs.subtracting(before)
            guard let record = host.records.first(where: {
                added.contains($0.id) && route.matches($0)
            }) else {
                return (opened, false)
            }
            // A replayed call can open its child's screens itself; those are not opened twice.
            let childAlreadyOpened = (record.childObject as? any RecordRouteProviding)
                .map { !$0.unboundHost.storedRecordIDs.isEmpty } ?? false
            let arrived = await host.waitForArrival(of: record.id)
            guard arrived else {
                host.discardPendingRecord(with: record.id)
                return (opened, false)
            }
            opened += 1

            if !step.children.isEmpty {
                // A key path route hands its child back from `reopen`; a replayed call does
                // not, so the child is the screen's own coordinator.
                let object: AnyObject?
                if route.entry.callName != nil {
                    object = record.childObject
                    if childAlreadyOpened { return (opened, false) }
                } else if case .child(let child) = outcome {
                    object = child
                } else {
                    object = nil
                }
                guard let child = object as? any RecordRouteProviding else { return (opened, false) }
                let childRoutes = child.resolvedRecordRoutes()
                let result = await child.openLine(step.children, routes: childRoutes, mode: mode)
                opened += result.count
                if !result.complete { return (opened, false) }
            }
        }
        return (opened, true)
    }
}
