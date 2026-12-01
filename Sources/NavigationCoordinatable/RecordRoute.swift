import Foundation
import SwiftUI
import os

/// A route whose input can be saved and used to open the same route again.
@MainActor
public struct RecordRoute {
    let keyPath: AnyKeyPath
    let transitionIdentity: (AnyObject) -> UUID?
    let encodeInput: (Any) -> Data?
    let decodeInput: (Data) -> Any?
    let reopen: (AnyObject, Data) -> RecordReopenResult

    public init<Coordinator: NavigationCoordinatable, Input: Codable, Output: View>(
        _ route: KeyPath<Coordinator, Transition<Coordinator, Presentation, Input, Output>>
    ) {
        keyPath = route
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
        transitionIdentity = { ($0 as? Coordinator)?[keyPath: route].identity }
        encodeInput = { ($0 as? Input).flatMap { try? JSONEncoder().encode($0) } }
        decodeInput = { try? JSONDecoder().decode(Input.self, from: $0) }
        reopen = { coordinator, data in
            guard let coordinator = coordinator as? Coordinator else { return .failed }
            guard let input = try? JSONDecoder().decode(Input.self, from: data) else { return .failed }
            return .child(coordinatorInstance(coordinator.route(to: route, input)))
        }
    }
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
    let route: RouteKey
    let entry: RecordRoute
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

        let candidates: [ResolvedRecordRoute] = recordRoutes.compactMap { entry in
            guard let identity = entry.transitionIdentity(self),
                  let name = namesByIdentity[identity], !name.isEmpty else {
                RecordRouteMisuse.report("Stinsen: a record route name could not be found")
                return nil
            }
            let identifier = "\(String(describing: type(of: self))).\(name)"
            return ResolvedRecordRoute(identifier: identifier,
                                       route: .declared(entry.keyPath), entry: entry)
        }
        let counts = Dictionary(grouping: candidates, by: \.identifier).mapValues(\.count)
        for (identifier, count) in counts where count > 1 {
            RecordRouteMisuse.report("Stinsen: duplicate record route \(identifier)")
        }
        return candidates.filter { counts[$0.identifier] == 1 }
    }
}
