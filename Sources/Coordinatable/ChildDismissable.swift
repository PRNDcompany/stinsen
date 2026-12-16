import Foundation

@preconcurrency
@MainActor
public protocol ChildDismissable: AnyObject {
    /// Closes `coordinator`, one of this object's children. `action` follows the completion
    /// contract written on `NavigationCoordinatable.dismissCoordinator(_:)`.
    func dismissChild<T: Coordinatable>(coordinator: T, action: (() -> Void)?)
}
