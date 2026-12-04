import Foundation
import SwiftUI
import os

/// A route whose input can be saved and used to open the same route again.
@MainActor
public struct RecordRoute {
    /// Set for a route declared with a `@Route` key path; nil for a function-call entry.
    let keyPath: AnyKeyPath?
    /// Set for a function-call entry (`init(call:replay:)`); nil for a key path entry.
    let callName: String?
    let transitionIdentity: (AnyObject) -> UUID?
    let encodeInput: (Any) -> Data?
    let decodeInput: (Data) -> Any?
    let reopen: (AnyObject, Data) -> RecordReopenResult

    public init<Coordinator: NavigationCoordinatable, Input: Codable, Output: View>(
        _ route: KeyPath<Coordinator, Transition<Coordinator, Presentation, Input, Output>>
    ) {
        keyPath = route
        callName = nil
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
        _ route: KeyPath<Coordinator, Transition<Coordinator, Presentation, Input, Output>>
    ) {
        keyPath = route
        callName = nil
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
    /// instead of by `@Route` key path. The function wraps its body in `recordCall` with
    /// the same `name`; restoring runs `replay`, which calls that function again.
    ///
    /// `name` is the function name with its argument labels, the same text Swift's
    /// `#function` gives (`"routeToFilter(type:meta:)"`), so overloads stay apart. The saved
    /// identifier is `name` itself, in the same namespace as key path entries (a property name
    /// without its leading underscore). It carries no type name, so renaming the coordinator
    /// type keeps older snapshots working; renaming the function or its labels makes them
    /// stop there.
    ///
    /// `replay` runs the function body again, so the body's side effects (analytics, network)
    /// run again too; `isRestoring` tells the two runs apart. `recordCall` takes a
    /// synchronous body, so an `async` function cannot be recorded.
    public init<Coordinator: NavigationCoordinatable, Args: Codable>(
        call name: String,
        replay: @escaping (Coordinator, Args) -> Void
    ) {
        keyPath = nil
        callName = name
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
/// so `RecordRoute(call:replay:)` and `recordCall` have an `Args` type to name without
/// the app declaring its own empty struct.
public struct RecordNoArgs: Codable, Equatable {
    public init() {}
}

@MainActor
enum RecordReopenResult {
    case view
    case child(AnyObject)
    case failed
}

/// Keep the recordable routes beside their coordinator instead of in a process-wide table.
@MainActor
public protocol RecordRouteProviding: NavigationCoordinatable {
    var recordRoutes: [RecordRoute] { get }
}

protocol RecordRouteIdentity {
    var transitionIdentity: UUID { get }
}

extension NavigationRoute: RecordRouteIdentity {
    var transitionIdentity: UUID { wrappedValue.identity }
}

@MainActor
struct ResolvedRecordRoute {
    let identifier: String
    /// The declared route of a key path entry; nil for a function-call entry.
    let route: RouteKey?
    let entry: RecordRoute
    /// Whether a stored record is the screen this entry saved.
    let matches: (RouteRecord) -> Bool
    /// The input to save for a record that `matches`.
    let encode: (RouteRecord) -> Data?
}

@MainActor
enum RecordRouteMisuse {
    private static let logger = Logger(subsystem: "Stinsen", category: "record-route")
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

extension RecordRouteProviding {
    func resolvedRecordRoutes() -> [ResolvedRecordRoute] {
        var namesByIdentity: [UUID: String] = [:]
        var mirror: Mirror? = Mirror(reflecting: self)
        while let current = mirror {
            for child in current.children {
                guard let label = child.label, label.hasPrefix("_"),
                      let wrapper = child.value as? RecordRouteIdentity else { continue }
                namesByIdentity[wrapper.transitionIdentity] = String(label.dropFirst())
            }
            mirror = current.superclassMirror
        }

        // Function-call entries come first: a screen opened by a recorded call is saved as
        // that call even when its body also used a registered key path route.
        let calls: [ResolvedRecordRoute] = recordRoutes.compactMap { entry in
            guard let name = entry.callName else { return nil }
            let identifier = name
            return ResolvedRecordRoute(
                identifier: identifier, route: nil, entry: entry,
                matches: { $0.recordedCall?.identifier == identifier },
                encode: { $0.recordedCall?.input })
        }
        let keyPaths: [ResolvedRecordRoute] = recordRoutes.compactMap { entry in
            guard let keyPath = entry.keyPath else { return nil }
            guard let identity = entry.transitionIdentity(self),
                  let name = namesByIdentity[identity], !name.isEmpty else {
                RecordRouteMisuse.report("Stinsen: a record route name could not be found")
                return nil
            }
            let route = RouteKey.declared(keyPath)
            return ResolvedRecordRoute(
                identifier: name, route: route, entry: entry,
                matches: { $0.route == route },
                encode: { record in record.input.flatMap(entry.encodeInput) })
        }
        let candidates = calls + keyPaths
        let counts = Dictionary(grouping: candidates, by: \.identifier).mapValues(\.count)
        for (identifier, count) in counts where count > 1 {
            RecordRouteMisuse.report("Stinsen: duplicate record route \(identifier)")
        }
        return candidates.filter { counts[$0.identifier] == 1 }
    }
}
