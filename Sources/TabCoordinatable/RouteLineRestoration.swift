import Foundation
import UIKit

/// One tab and the currently visible route line beneath it.
public struct TabbedRouteLineSnapshot: Codable {
    public let tabIdentifier: String
    public let line: RouteLineSnapshot
}

/// Saved identifiers an app can inspect before choosing a restoration plan.
public struct RouteLineRestorationCandidate {
    public let savedTabIdentifier: String
    public let screenIdentifiers: [String]
}

/// The app, having chosen its tab, can keep the saved line, shorten it, or discard it.
public enum RouteLineRestorationPlan {
    case restoreCurrentTab
    case prefix(Int)
    case discard
}

@MainActor
public extension TabCoordinatable {
    /// Captures only the selected declared tab and its registered, visible route line.
    func captureTabbedRouteLineSnapshot() -> TabbedRouteLineSnapshot? {
        if child.allItems == nil { setupAllTabs() }
        guard let selected = routeLineTab(at: child.activeTab) else { return nil }
        let line = selected.provider.captureRouteLineSnapshot()
        guard !line.steps.isEmpty else { return nil }
        return TabbedRouteLineSnapshot(tabIdentifier: selected.identifier, line: line)
    }

    /// Applies the app's plan after the app has chosen its normal initial tab.
    /// With no plan, a saved line under another tab opens no screens. A discarded or
    /// mismatched line returns `completed` false; a fully opened prefix completes.
    @discardableResult
    func restoreTabbedRouteLineSnapshot(
        from data: Data,
        plan: (RouteLineRestorationCandidate) -> RouteLineRestorationPlan = { _ in .restoreCurrentTab }
    ) async -> RouteLineOpenOutcome {
        guard let saved = try? JSONDecoder().decode(TabbedRouteLineSnapshot.self, from: data),
              saved.line.version == RouteLineSnapshot.currentVersion else {
            return .init(opened: 0, completed: false)
        }
        if child.allItems == nil { setupAllTabs() }

        let candidate = RouteLineRestorationCandidate(
            savedTabIdentifier: saved.tabIdentifier,
            screenIdentifiers: saved.line.steps.flatMap(RouteLineRestorationCandidate.identifiers)
        )
        let choice = plan(candidate)
        let selected: (identifier: String, provider: any RouteLineProviding)
        let line: RouteLineSnapshot

        switch choice {
        case .discard:
            return .init(opened: 0, completed: false)
        case .restoreCurrentTab:
            guard let current = routeLineTab(at: child.activeTab),
                  current.identifier == saved.tabIdentifier else {
                return .init(opened: 0, completed: false)
            }
            selected = current
            line = saved.line
        case .prefix(let count):
            guard count > 0,
                  let current = routeLineTab(at: child.activeTab),
                  current.identifier == saved.tabIdentifier else {
                return .init(opened: 0, completed: false)
            }
            selected = current
            var remaining = count
            line = RouteLineSnapshot(version: saved.line.version,
                                  steps: RouteLineRestorationCandidate.prefix(saved.line.steps,
                                                                            remaining: &remaining))
        }

        guard let data = try? JSONEncoder().encode(line) else {
            return .init(opened: 0, completed: false)
        }
        return await selected.provider.restoreRouteLineSnapshot(from: data)
    }
}

private extension RouteLineRestorationCandidate {
    static func identifiers(_ step: RouteLineStep) -> [String] {
        [step.identifier] + step.children.flatMap(identifiers)
    }

    static func prefix(_ steps: [RouteLineStep], remaining: inout Int) -> [RouteLineStep] {
        var result: [RouteLineStep] = []
        for step in steps where remaining > 0 {
            remaining -= 1
            let children = prefix(step.children, remaining: &remaining)
            result.append(.init(identifier: step.identifier, input: step.input, children: children))
        }
        return result
    }
}

private protocol RouteLineTabContentIdentity: AnyObject {}
extension Content: RouteLineTabContentIdentity {}

private protocol RouteLineTabWrapperIdentity {
    var routeLineContent: AnyObject { get }
}
extension TabRoute: RouteLineTabWrapperIdentity {
    var routeLineContent: AnyObject { wrappedValue }
}

@MainActor
private extension TabCoordinatable {
    func routeLineTab(at index: Int) -> (identifier: String, provider: any RouteLineProviding)? {
        guard let items = child.allItems, items.indices.contains(index),
              child.startingItems.indices.contains(index),
              let route = child.startingItems[index] as? PartialKeyPath<Self>,
              let content = self[keyPath: route] as? RouteLineTabContentIdentity,
              let name = routeLineTabName(for: content),
              let provider = routeLineProvider(items[index].presentable) else { return nil }
        return (name, provider)
    }

    func routeLineTabName(for content: RouteLineTabContentIdentity) -> String? {
        var mirror: Mirror? = Mirror(reflecting: self)
        while let current = mirror {
            for child in current.children {
                guard let label = child.label, label.hasPrefix("_"),
                      let wrapper = child.value as? RouteLineTabWrapperIdentity,
                      wrapper.routeLineContent === content else { continue }
                return String(label.dropFirst())
            }
            mirror = current.superclassMirror
        }
        return nil
    }

    func routeLineProvider(_ presentable: ViewPresentable) -> (any RouteLineProviding)? {
        if let direct = presentable as? any RouteLineProviding { return direct }
        var erased = presentable as? AnyCoordinator
        while let current = erased {
            if let provider = current.baseObject as? any RouteLineProviding { return provider }
            erased = current.baseObject as? AnyCoordinator
        }
        return nil
    }
}
