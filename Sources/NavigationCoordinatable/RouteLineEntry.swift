import Foundation
import SwiftUI
import os

/// A route whose input can be saved and used to open the same route again.
@preconcurrency
@MainActor
public struct RouteLineEntry {
    /// Set for a route declared with a `@Route` key path; nil for a function-call entry.
    let keyPath: AnyKeyPath?
    /// Set for a function-call entry (`init(call:replay:)`); nil for a key path entry.
    let callName: String?
    /// An app-owned identifier, independent of a route property or function name.
    let name: String?
    let transitionIdentity: (AnyObject) -> UUID?
    let encodeInput: (Any) -> Data?
    let decodeInput: (Data) -> Any?
    let reopen: (AnyObject, Data) -> RouteLineOpenResult

    public init<Coordinator: NavigationCoordinatable, Input: Codable, Output: View>(
        _ route: KeyPath<Coordinator, Transition<Coordinator, Presentation, Input, Output>>,
        name: String? = nil
    ) {
        keyPath = route
        callName = nil
        self.name = name
        transitionIdentity = { ($0 as? Coordinator)?[keyPath: route].identity }
        encodeInput = { ($0 as? Input).flatMap { try? JSONEncoder().encode($0) } }
        decodeInput = { try? JSONDecoder().decode(Input.self, from: $0) }
        reopen = { coordinator, data in
            guard let coordinator = coordinator as? Coordinator else { return .failed }
            guard let input = try? JSONDecoder().decode(Input.self, from: data) else { return .failed }
            coordinator.route(to: route, input)
            return .view
        }
    }

    public init<Coordinator: NavigationCoordinatable, Input: Codable, Output: Coordinatable>(
        _ route: KeyPath<Coordinator, Transition<Coordinator, Presentation, Input, Output>>,
        name: String? = nil
    ) {
        keyPath = route
        callName = nil
        self.name = name
        transitionIdentity = { ($0 as? Coordinator)?[keyPath: route].identity }
        encodeInput = { ($0 as? Input).flatMap { try? JSONEncoder().encode($0) } }
        decodeInput = { try? JSONDecoder().decode(Input.self, from: $0) }
        reopen = { coordinator, data in
            guard let coordinator = coordinator as? Coordinator else { return .failed }
            guard let input = try? JSONDecoder().decode(Input.self, from: data) else { return .failed }
            return .child(coordinatorInstance(coordinator.route(to: route, input)))
        }
    }

    /// A coordinator function that opens a screen, saved by name and Codable arguments
    /// instead of by `@Route` key path. The function wraps its body in `captureRouteCall` with
    /// the same `name`; restoring runs `replay`, which calls that function again.
    ///
    /// `call` is the function name with its argument labels, the same text Swift's
    /// `#function` gives (`"routeToFilter(type:meta:)"`), so overloads stay apart. The saved
    /// identifier defaults to `call`. Set `name` to an app-owned stable identifier and pass
    /// the same `name` to `captureRouteCall` inside the function to survive a function rename.
    ///
    /// `replay` runs the function body again, so the body's side effects (analytics, network)
    /// run again too; `isRestoring` tells the two runs apart. `captureRouteCall` takes a
    /// synchronous body, so an `async` function cannot be recorded.
    public init<Coordinator: NavigationCoordinatable, Args: Codable>(
        call: String,
        name: String? = nil,
        replay: @escaping (Coordinator, Args) -> Void
    ) {
        keyPath = nil
        callName = call
        self.name = name
        transitionIdentity = { _ in nil }
        encodeInput = { _ in nil }
        decodeInput = { try? JSONDecoder().decode(Args.self, from: $0) }
        reopen = { coordinator, data in
            guard let coordinator = coordinator as? Coordinator,
                  let args = try? JSONDecoder().decode(Args.self, from: data) else { return .failed }
            replay(coordinator, args)
            return .view
        }
    }
}

/// The saved input of a recorded function that takes no arguments. It encodes as `{}`,
/// so `RouteLineEntry(call:replay:)` and `captureRouteCall` have an `Args` type to name without
/// the app declaring its own empty struct.
public struct RouteLineNoArgs: Codable, Equatable {
    public init() {}
}

@MainActor
enum RouteLineOpenResult {
    case view
    case child(AnyObject)
    case failed
}

/// Keep the registered route-line entries beside their coordinator instead of in a process-wide table.
@preconcurrency
@MainActor
public protocol RouteLineProviding: NavigationCoordinatable {
    var routeLineEntries: [RouteLineEntry] { get }
}

protocol RouteLineEntryIdentity {
    var transitionIdentity: UUID { get }
}

extension NavigationRoute: RouteLineEntryIdentity {
    var transitionIdentity: UUID { wrappedValue.identity }
}

@MainActor
struct ResolvedRouteLineEntry {
    let identifier: String
    /// The declared route of a key path entry; nil for a function-call entry.
    let route: RouteKey?
    let entry: RouteLineEntry
    /// Whether a stored record is the screen this entry saved.
    let matches: (RouteRecord) -> Bool
    /// The input to save for a record that `matches`.
    let encode: (RouteRecord) -> Data?
}

@MainActor
enum RouteLineEntryMisuse {
    private static let logger = Logger(subsystem: "Stinsen", category: "route-line-entry")
    static var assertHandler: (String) -> Void = { message in
        #if DEBUG
        assertionFailure(message)
        #endif
    }
    static var observer: ((String) -> Void)?

    static func report(_ message: String) {
        logger.fault("\(message, privacy: .public)")
        observer?(message)
        assertHandler(message)
    }
}

extension RouteLineProviding {
    func resolvedRouteLineEntries() -> [ResolvedRouteLineEntry] {
        var namesByIdentity: [UUID: String] = [:]
        var mirror: Mirror? = Mirror(reflecting: self)
        while let current = mirror {
            for child in current.children {
                guard let label = child.label, label.hasPrefix("_"),
                      let wrapper = child.value as? RouteLineEntryIdentity else { continue }
                namesByIdentity[wrapper.transitionIdentity] = String(label.dropFirst())
            }
            mirror = current.superclassMirror
        }

        // Function-call entries come first: a screen opened by a recorded call is saved as
        // that call even when its body also used a registered key path route.
        let calls: [ResolvedRouteLineEntry] = routeLineEntries.compactMap { entry in
            guard let call = entry.callName else { return nil }
            let identifier = entry.name ?? call
            return ResolvedRouteLineEntry(
                identifier: identifier, route: nil, entry: entry,
                matches: { $0.routeLineCall?.identifier == identifier },
                encode: { $0.routeLineCall?.input })
        }
        let keyPaths: [ResolvedRouteLineEntry] = routeLineEntries.compactMap { entry in
            guard let keyPath = entry.keyPath else { return nil }
            guard let identity = entry.transitionIdentity(self),
                  let name = entry.name ?? namesByIdentity[identity], !name.isEmpty else {
                RouteLineEntryMisuse.report("Stinsen: a route-line entry identifier could not be found")
                return nil
            }
            let route = RouteKey.declared(keyPath)
            return ResolvedRouteLineEntry(
                identifier: name, route: route, entry: entry,
                matches: { $0.route == route },
                encode: { record in record.input.flatMap(entry.encodeInput) })
        }
        let candidates = calls + keyPaths
        let counts = Dictionary(grouping: candidates, by: \.identifier).mapValues(\.count)
        for (identifier, count) in counts where count > 1 {
            RouteLineEntryMisuse.report("Stinsen: duplicate route-line entry identifier \(identifier)")
        }
        return candidates.filter { counts[$0.identifier] == 1 }
    }
}
