import Foundation

/// The screen line saved for one navigation coordinator. The app may encode this value
/// into its scene restoration activity; no UIKit objects or dismissal closures are kept.
public struct RouteLineSnapshot: Codable {
    public static let currentVersion = 1

    public let version: Int
    public let steps: [RouteLineStep]

    public init(version: Int = currentVersion, steps: [RouteLineStep]) {
        self.version = version
        self.steps = steps
    }
}

public extension RouteLineProviding {
    /// Reads the current UIKit order. The first screen without a registered route or
    /// Codable input ends the line, including when that screen is inside a child flow.
    func captureRouteLineSnapshot() -> RouteLineSnapshot {
        RouteLineSnapshot(steps: snapshotLine().steps)
    }

    /// Reads a scene payload, then reopens its saved routes in order, waiting for each screen
    /// to arrive before the next. An unknown format or malformed payload opens no screens
    /// and returns `completed` false. An empty saved line completes with zero opened.
    /// Registered route names must remain stable to reopen links saved by older app versions.
    @discardableResult
    func restoreRouteLineSnapshot(from data: Data) async -> RouteLineOpenOutcome {
        guard let snapshot = try? JSONDecoder().decode(RouteLineSnapshot.self, from: data),
              snapshot.version == RouteLineSnapshot.currentVersion else {
            return .init(opened: 0, completed: false)
        }
        return await openRouteLine(snapshot.steps, mode: .restore)
    }

    /// True only while a saved route's factory is running, not while its screen arrives. A
    /// presentation learns the same fact from its own `PresentationContext`. It is intended for
    /// app logging and event attribution; factories should fetch their data normally.
    var isRestoring: Bool { unboundHost.restorationContext?.isRestoring == true }
}

private extension RouteLineProviding {
    func snapshotLine() -> (steps: [RouteLineStep], complete: Bool) {
        let routes = resolvedRouteLineEntries()
        var steps: [RouteLineStep] = []
        for record in unboundHost.records {
            // A pop can detach a live record before its lifecycle reconcile removes it.
            // It is no longer in UIKit's current line and must not cut a later screen.
            if record.state == .live, record.viewController?.isAttachedToHierarchy != true {
                continue
            }
            guard record.state == .live,
                  let route = routes.first(where: { $0.matches(record) }),
                  let data = route.encode(record) else { return (steps, false) }

            var children: [RouteLineStep] = []
            if let child = record.childObject, let screen = record.viewController {
                let hosts = NavigationHost.hosts(under: child)
                let visible = [screen] + ScreenChain.walk(from: screen)
                let host = hosts.first { host in
                    guard let base = host.base else { return false }
                    return visible.contains { $0 === base }
                } ?? (hosts.count == 1 ? hosts.first : nil)
                if let provider = host?.owner as? any RouteLineProviding {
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
}
