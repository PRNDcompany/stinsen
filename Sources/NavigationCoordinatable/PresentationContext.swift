import UIKit

/// Information passed to a presentation when it opens or closes a screen.
public struct PresentationContext: Sendable {
    public let animated: Bool
    public let isRestoring: Bool

    public init(animated: Bool = true, isRestoring: Bool = false) {
        self.animated = animated
        self.isRestoring = isRestoring
    }
}

@MainActor
protocol ContextualPresentationType: PresentationType {
    func presented(parent: UIViewController, content: UIViewController,
                   context: PresentationContext,
                   onAppeared: @escaping () -> Void,
                   onDismissed: @escaping () -> Void)
    func dismissed(viewController: UIViewController, context: PresentationContext)
}

extension ContextualPresentationType {
    func dismissed(viewController: UIViewController, context: PresentationContext) {
        dismissed(viewController: viewController)
    }
}
