import Foundation
import UIKit

/// One tab and the currently visible route line beneath it.
public struct RecordTabbedSnapshot: Codable {
    public let tabIdentifier: String
    public let line: RecordSnapshot
}

/// Saved identifiers an app can inspect before choosing a restoration plan.
public struct RecordRestorationCandidate {
    public let savedTabIdentifier: String
    public let screenIdentifiers: [String]
}

/// The app, having chosen its tab, can keep the saved line, shorten it, or discard it.
public enum RecordRestorationPlan {
    case restoreCurrentTab
    case prefix(Int)
    case discard
}

@MainActor
public extension TabCoordinatable {
    /// Captures only the selected declared tab and its registered, visible route line.
    func recordTabbedSnapshot() -> RecordTabbedSnapshot? {
        if child.allItems == nil { setupAllTabs() }
        guard let selected = recordTab(at: child.activeTab) else { return nil }
        let line = selected.provider.recordSnapshot()
        guard !line.steps.isEmpty else { return nil }
        return RecordTabbedSnapshot(tabIdentifier: selected.identifier, line: line)
    }

    /// Applies the app's plan after the app has chosen its normal initial tab.
    /// With no plan, a saved line under another tab opens no screens.
    func restoreRecordTabbedSnapshot(
        from data: Data,
        plan: (RecordRestorationCandidate) -> RecordRestorationPlan = { _ in .restoreCurrentTab }
    ) async -> Int {
        guard let saved = try? JSONDecoder().decode(RecordTabbedSnapshot.self, from: data),
              saved.line.version == RecordSnapshot.currentVersion else { return 0 }
        if child.allItems == nil { setupAllTabs() }

        let candidate = RecordRestorationCandidate(
            savedTabIdentifier: saved.tabIdentifier,
            screenIdentifiers: saved.line.steps.flatMap(RecordRestorationCandidate.identifiers)
        )
        let choice = plan(candidate)
        let selected: (identifier: String, provider: any RecordRouteProviding)
        let line: RecordSnapshot

        switch choice {
        case .discard:
            return 0
        case .restoreCurrentTab:
            guard let current = recordTab(at: child.activeTab),
                  current.identifier == saved.tabIdentifier else { return 0 }
            selected = current
            line = saved.line
        case .prefix(let count):
            guard count > 0,
                  let current = recordTab(at: child.activeTab),
                  current.identifier == saved.tabIdentifier else { return 0 }
            selected = current
            var remaining = count
            line = RecordSnapshot(version: saved.line.version,
                                  steps: RecordRestorationCandidate.prefix(saved.line.steps,
                                                                            remaining: &remaining))
        }

        guard let data = try? JSONEncoder().encode(line) else { return 0 }
        return await selected.provider.restoreRecordSnapshot(from: data)
    }
}

private extension RecordRestorationCandidate {
    static func identifiers(_ step: RecordSnapshot.Step) -> [String] {
        [step.identifier] + step.children.flatMap(identifiers)
    }

    static func prefix(_ steps: [RecordSnapshot.Step], remaining: inout Int) -> [RecordSnapshot.Step] {
        var result: [RecordSnapshot.Step] = []
        for step in steps where remaining > 0 {
            remaining -= 1
            let children = prefix(step.children, remaining: &remaining)
            result.append(.init(identifier: step.identifier, input: step.input, children: children))
        }
        return result
    }
}

private protocol RecordTabContentIdentity: AnyObject {}
extension Content: RecordTabContentIdentity {}

private protocol RecordTabWrapperIdentity {
    var recordContent: AnyObject { get }
}
extension TabRoute: RecordTabWrapperIdentity {
    var recordContent: AnyObject { wrappedValue }
}

@MainActor
private extension TabCoordinatable {
    func recordTab(at index: Int) -> (identifier: String, provider: any RecordRouteProviding)? {
        guard let items = child.allItems, items.indices.contains(index),
              child.startingItems.indices.contains(index),
              let route = child.startingItems[index] as? PartialKeyPath<Self>,
              let content = self[keyPath: route] as? RecordTabContentIdentity,
              let name = recordTabName(for: content),
              let provider = recordProvider(items[index].presentable) else { return nil }
        return ("\(String(describing: type(of: self))).\(name)", provider)
    }

    func recordTabName(for content: RecordTabContentIdentity) -> String? {
        var mirror: Mirror? = Mirror(reflecting: self)
        while let current = mirror {
            for child in current.children {
                guard let label = child.label, label.hasPrefix("_"),
                      let wrapper = child.value as? RecordTabWrapperIdentity,
                      wrapper.recordContent === content else { continue }
                return String(label.dropFirst())
            }
            mirror = current.superclassMirror
        }
        return nil
    }

    func recordProvider(_ presentable: ViewPresentable) -> (any RecordRouteProviding)? {
        if let direct = presentable as? any RecordRouteProviding { return direct }
        var erased = presentable as? AnyCoordinator
        while let current = erased {
            if let provider = current.baseObject as? any RecordRouteProviding { return provider }
            erased = current.baseObject as? AnyCoordinator
        }
        return nil
    }
}
