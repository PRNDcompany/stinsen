//
//  ClosurePresentation.swift
//
//  A presentation made of closures: how to make the view controller, how to put it up, how
//  to take it back. This is what `AnyPresentationType`'s closure initialisers build, and
//  what the deprecated adapter in `PresentationType/` holds and hands every call to.
//

import SwiftUI

struct ClosurePresentation<ViewController: UIViewController>: ContextualPresentationType {

    typealias MakeUIViewControllerHandler = (_ content: AnyView, _ dismissHandler: @escaping () -> Void) -> ViewController
    typealias DismissHandler = (_ viewController: UIViewController) -> Void
    typealias ContextualDismissHandler = (_ viewController: UIViewController, _ context: PresentationContext) -> Void
    typealias PresentHandler = (_ parent: UIViewController, _ viewController: ViewController) -> Void
    typealias ContextualPresentHandler = (_ parent: UIViewController, _ viewController: ViewController, _ context: PresentationContext) -> Void

    var makeUIViewController: MakeUIViewControllerHandler
    var presentHandler: ContextualPresentHandler
    var dismissHandler: ContextualDismissHandler

    let kind: PresentationKind

    init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
         present presentHandler: @escaping PresentHandler,
         dismiss dismissHandler: @escaping DismissHandler,
         kind: PresentationKind) {
        self.makeUIViewController = makeUIViewController
        self.presentHandler = { parent, content, _ in presentHandler(parent, content) }
        self.dismissHandler = { viewController, _ in dismissHandler(viewController) }
        self.kind = kind
    }

    init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
         present presentHandler: @escaping PresentHandler,
         kind: PresentationKind) {
        self.makeUIViewController = makeUIViewController
        self.presentHandler = { parent, content, _ in presentHandler(parent, content) }
        self.kind = kind
        self.dismissHandler = Self.defaultDismiss
    }

    init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
         present presentHandler: @escaping ContextualPresentHandler,
         dismiss dismissHandler: @escaping DismissHandler,
         kind: PresentationKind) {
        self.makeUIViewController = makeUIViewController
        self.presentHandler = presentHandler
        self.dismissHandler = { viewController, _ in dismissHandler(viewController) }
        self.kind = kind
    }

    init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
         present presentHandler: @escaping ContextualPresentHandler,
         kind: PresentationKind) {
        self.init(make: makeUIViewController, present: presentHandler,
                  dismiss: Self.defaultDismiss, kind: kind)
    }

    init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
         present presentHandler: @escaping PresentHandler,
         dismiss dismissHandler: @escaping ContextualDismissHandler,
         kind: PresentationKind) {
        self.makeUIViewController = makeUIViewController
        self.presentHandler = { parent, content, _ in presentHandler(parent, content) }
        self.dismissHandler = dismissHandler
        self.kind = kind
    }

    init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
         present presentHandler: @escaping ContextualPresentHandler,
         dismiss dismissHandler: @escaping ContextualDismissHandler,
         kind: PresentationKind) {
        self.makeUIViewController = makeUIViewController
        self.presentHandler = presentHandler
        self.dismissHandler = dismissHandler
        self.kind = kind
    }

    private static func defaultDismiss(_ viewController: UIViewController, context: PresentationContext) {
        // `> 1`, not `> 2`: a root plus this one screen already means there is
        // something to go back to. With the old threshold the first pushed screen
        // fell through to `dismiss(animated:)`, which does nothing at all to a
        // *pushed* view controller — so "go back" silently did nothing at depth one.
        if let navigationController = viewController.navigationController,
           navigationController.viewControllers.count > 1 {
            navigationController.popViewController(animated: context.animated)
        } else {
            // NOTE: Dismiss from presenting VC to close any presented VCs at once
            if viewController.presentedViewController != nil {
                viewController.presentingViewController?.dismiss(animated: context.animated)
            } else {
                viewController.dismiss(animated: context.animated)
            }
        }
    }

    func makePresented<T: NavigationCoordinatable>(content: StackItemContent, nextId: Int, coordinator: T) -> ViewControllerPresented? {
        // The content is turned into a view controller as it is. It used to be wrapped in
        // another `NavigationCoordinatableView` carrying `nextId`, whose only job was to
        // introspect its way to a view controller so *the next* level could be presented
        // from it. `NavigationHost` owns every level now, so there is nothing left for
        // the wrapper to do — and `nextId` names a position that no longer exists.
        ViewControllerPresented(
            viewController: content.makeViewController(using: AnyPresentationType(self)),
            presentationType: self
        )
    }

    func makeViewController<Content>(content: Content) -> UIViewController where Content : View {
        weak var dismissViewController: UIViewController?
        let viewController = makeUIViewController(AnyView(content), {
            guard let targetViewController = dismissViewController else { return }
            dismissed(viewController: targetViewController)
        })
        dismissViewController = viewController
        return viewController
    }

    /// - Parameter onDismissed: no longer called. Disappearance is observed rather than
    ///   inferred — see the note below. Kept in the signature because it is a public
    ///   protocol requirement and removing it would break every conformer.
    func presented(parent: UIViewController, content: UIViewController, onAppeared: @escaping () -> Void, onDismissed: @escaping () -> Void) {
        presented(parent: parent, content: content, context: PresentationContext(),
                  onAppeared: onAppeared, onDismissed: onDismissed)
    }

    func presented(parent: UIViewController, content: UIViewController,
                   context: PresentationContext,
                   onAppeared: @escaping () -> Void, onDismissed: @escaping () -> Void) {
        // `onDismissed` used to be driven by an associated object whose `deinit` fired
        // it. That was the only way to notice a screen going away before the coordinator
        // could ask UIKit — but it depended on ARC: it arrived whenever the view
        // controller was finally released, in no particular order, and never at all if
        // anything still retained it. `ScreenProbe` reports the disappearance with a
        // reason, and `reconcile()` re-derives from UIKit on every operation, so nothing
        // is left for it to do.
        //
        // It also planted a hidden object on a view controller the app may own, which
        // stops being defensible the moment app-supplied view controllers can be screens.
        guard let typedContent = content as? ViewController else {
            assertionFailure("""
                Stinsen: this presentation can only present \(ViewController.self), but \
                it was given \(type(of: content)). A presentation built with \
                `AnyPresentationType(make:present:)` is typed to whatever `make` returns, \
                so it cannot be used to present a view controller of another type.
                """)
            return
        }
        presentHandler(
            parent,
            typedContent,
            context
        )

        // A run loop hop, not a transition completion — the accurate signal is the
        // screen's own `viewDidAppear`, which `NavigationHost` observes through its probe.
        DispatchQueue.main.async {
            onAppeared()
        }
    }

    func dismissed(viewController: UIViewController) {
        dismissed(viewController: viewController, context: PresentationContext())
    }

    func dismissed(viewController: UIViewController, context: PresentationContext) {
        dismissHandler(viewController, context)
    }

}
