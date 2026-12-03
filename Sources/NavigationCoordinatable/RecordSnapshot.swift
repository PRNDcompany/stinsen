import Foundation

/// The screen line saved for one navigation coordinator. The app may encode this value
/// into its scene restoration activity; no UIKit objects or dismissal closures are kept.
public struct RecordSnapshot: Codable {
    public static let currentVersion = 1

    public struct Step: Codable {
        public let identifier: String
        public let input: Data
        public let children: [Step]

        public init(identifier: String, input: Data, children: [Step] = []) {
            self.identifier = identifier
            self.input = input
            self.children = children
        }
    }

    public let version: Int
    public let steps: [Step]

    public init(version: Int = currentVersion, steps: [Step]) {
        self.version = version
        self.steps = steps
    }
}

public extension RecordRouteProviding {
    /// Reads the current UIKit order. The first screen without a registered route or
    /// Codable input ends the line, including when that screen is inside a child flow.
    func recordSnapshot() -> RecordSnapshot {
        RecordSnapshot(steps: snapshotLine().steps)
    }

    /// Reads a scene payload. An unknown format or malformed payload opens no screens.
    func restoreRecordSnapshot(from data: Data) async -> Int {
        let routes = resolvedRecordRoutes()
        guard let snapshot = try? JSONDecoder().decode(RecordSnapshot.self, from: data),
              snapshot.version == RecordSnapshot.currentVersion else { return 0 }
        return await restoreLine(snapshot.steps, routes: routes).count
    }

    /// Reopens saved routes in order, waiting for each screen to arrive before the next.
    func restoreRecordSnapshot(_ snapshot: RecordSnapshot) async -> Int {
        // Resolve even for an empty or incompatible snapshot so registration misuse is
        // diagnosed at the restoration entry point.
        let routes = resolvedRecordRoutes()
        guard snapshot.version == RecordSnapshot.currentVersion else { return 0 }
        return await restoreLine(snapshot.steps, routes: routes).count
    }

    /// True while a saved route's factory or presentation is running. It is intended for
    /// app logging and event attribution; factories should fetch their data normally.
    var isRestoring: Bool { unboundHost.restorationContext?.isRestoring == true }
}

private extension RecordRouteProviding {
    func snapshotLine() -> (steps: [RecordSnapshot.Step], complete: Bool) {
        let routes = resolvedRecordRoutes()
        var steps: [RecordSnapshot.Step] = []
        for record in unboundHost.records {
            // A pop can detach a live record before its lifecycle reconcile removes it.
            // It is no longer in UIKit's current line and must not cut a later screen.
            if record.state == .live, record.viewController?.isAttachedToHierarchy != true {
                continue
            }
            guard record.state == .live,
                  let route = routes.first(where: { $0.matches(record) }),
                  let data = route.encode(record) else { return (steps, false) }

            var children: [RecordSnapshot.Step] = []
            if let child = record.childObject, let screen = record.viewController {
                let hosts = NavigationHost.hosts(under: child)
                let visible = [screen] + ScreenChain.walk(from: screen)
                let host = hosts.first { host in
                    guard let base = host.base else { return false }
                    return visible.contains { $0 === base }
                } ?? (hosts.count == 1 ? hosts.first : nil)
                if let provider = host?.owner as? any RecordRouteProviding {
                    let line = provider.snapshotLine()
                    children = line.steps
                    if !line.complete {
                        steps.append(.init(identifier: route.identifier, input: data, children: children))
                        return (steps, false)
                    }
                } else if host?.records.isEmpty == false {
                    steps.append(.init(identifier: route.identifier, input: data))
                    return (steps, false)
                } else if host == nil && !hosts.isEmpty {
                    steps.append(.init(identifier: route.identifier, input: data))
                    return (steps, false)
                }
            }
            steps.append(.init(identifier: route.identifier, input: data, children: children))
        }
        return (steps, true)
    }

    func restoreLine(_ steps: [RecordSnapshot.Step], routes: [ResolvedRecordRoute]) async -> (count: Int, complete: Bool) {
        var restored = 0
        for step in steps {
            guard let route = routes.first(where: { $0.identifier == step.identifier }),
                  route.entry.decodeInput(step.input) != nil else { return (restored, false) }

            let host = self.host
            guard await host.waitForBase() else { return (restored, false) }
            let before = host.storedRecordIDs
            host.restorationContext = PresentationContext(animated: false, isRestoring: true)
            let outcome = route.entry.reopen(self, step.input)
            if case .failed = outcome {
                host.restorationContext = nil
                return (restored, false)
            }
            let added = host.storedRecordIDs.subtracting(before)
            guard let record = host.records.first(where: {
                added.contains($0.id) && route.matches($0)
            }) else {
                host.restorationContext = nil
                return (restored, false)
            }
            // A replayed call can open its child's screens itself; those are not opened twice.
            let childAlreadyOpened = (record.childObject as? any RecordRouteProviding)
                .map { !$0.unboundHost.storedRecordIDs.isEmpty } ?? false
            let arrived = await host.waitForArrival(of: record.id)
            host.restorationContext = nil
            guard arrived else {
                host.discardPendingRecord(with: record.id)
                return (restored, false)
            }
            restored += 1

            if !step.children.isEmpty {
                // A key path route hands its child back from `reopen`; a replayed call does
                // not, so the child is the screen's own coordinator.
                let object: AnyObject?
                if route.entry.callName != nil {
                    object = record.childObject
                    if childAlreadyOpened { return (restored, false) }
                } else if case .child(let opened) = outcome {
                    object = opened
                } else {
                    object = nil
                }
                guard let child = object as? any RecordRouteProviding else { return (restored, false) }
                let childRoutes = child.resolvedRecordRoutes()
                let result = await child.restoreLine(step.children, routes: childRoutes)
                restored += result.count
                if !result.complete { return (restored, false) }
            }
        }
        return (restored, true)
    }
}
