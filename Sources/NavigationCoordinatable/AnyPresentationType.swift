import Foundation
import SwiftUI
import UIKit
import os

/// Where the core puts a screen of this presentation.
///
/// Decided when the value is made and stored on `AnyPresentationType`, like `isBuiltIn`: by
/// the public initialisers, and by `builtIn(...)` for the library's own. Nothing sets it
/// afterwards. It is not a protocol requirement: the public `PresentationType` protocol
/// gains nothing, so no conformer is affected and the app cannot spell this value.
enum PresentationTarget {
    /// The frontmost screen, which is what `present:` has always been handed.
    case frontmostScreen
    /// The navigation container the core resolves. The core calls `push` with it; the
    /// presentation never goes looking for one itself. `push` says whether it pushed: one
    /// that could not (it reported why itself) is a screen that will never arrive, and the
    /// core ends it there instead of waiting out the timeout.
    case navigationContainer(push: (UINavigationController, UIViewController) -> Bool)
}

/// Reports a presentation used in a way its shape cannot honour, and a screen that was asked
/// for and never arrived.
///
/// There is deliberately no fallback behind this. A push-shaped presentation asked to
/// `present` could "work" in the common case by reaching for `parent.navigationController`,
/// and the missing core branch would then stay hidden until the one case where it fails.
/// So it says so, loudly in DEBUG and in the log in release, and does nothing.
@MainActor
enum PresentationMisuse {
    private static let logger = Logger(subsystem: "Stinsen", category: "presentation")

    /// What DEBUG does with a report. Tests replace it, because `assertionFailure` ends
    /// the process; release builds have nothing to replace.
    static var assertHandler: (String) -> Void = { message in
        #if DEBUG
        assertionFailure(message)
        #endif
    }

    /// Told of every report, in release builds too. The log line cannot be read back from
    /// a test, so this is what stands in for it: whatever reaches the logger reaches here.
    static var observer: ((String) -> Void)?

    /// Logs a presentation misuse or arrival failure, asserting in DEBUG unless `assertInDebug`
    /// is `false` (used for `.timedOut` so a slow or stuck transition logs without crashing).
    static func report(_ message: String, assertInDebug: Bool = true) {
        logger.fault("\(message, privacy: .public)")
        observer?(message)
        if assertInDebug {
            assertHandler(message)
        }
    }
}

public struct AnyPresentationType: PresentationType {

    var presentationType: PresentationType

    /// Forwarded from the wrapped presentation, so erasing does not lose it.
    public var kind: PresentationKind { presentationType.kind }

    /// Whether this library built the presentation, rather than the app.
    ///
    /// Not the same question as `kind`, and the difference matters. `kind` is *declared*
    /// by whoever built the presentation — the initialisers take it as a parameter — so an
    /// app's own presentation is free to call itself `.push`, and one that does is not a
    /// push at all. Teardown used to read `kind`: a presentation claiming `.push` was
    /// batch-popped through UIKit, and its `dismiss` closure — the reverse animation, the
    /// app's own cleanup — was skipped entirely.
    ///
    /// Only the three factories below set this, and only the file that defines them can,
    /// so it cannot be claimed from outside. `kind` keeps its declared meaning and is
    /// still what diagnostics read, which is what it is good for: "this was *meant* to be
    /// a push" is worth saying even when it is wrong.
    private(set) var isBuiltIn = false

    /// Where the core puts the screen. Set by the initialisers alone, never by the app,
    /// and kept through re-erasure — see `init(_:)`.
    private(set) var target: PresentationTarget = .frontmostScreen
    private(set) var contextualPush: ((UINavigationController, UIViewController, PresentationContext) -> Bool)?

    public init(_ presentationType: PresentationType) {
        // Erasing something already erased returns it unchanged rather than nesting.
        //
        // The imperative `route(_:to:)` overloads take an `AnyPresentationType` and pass it
        // on as a `PresentationType`, so every one of them arrived here to be wrapped a
        // second time. `kind` survived that because it is computed and forwards; anything
        // *stored* did not — a second wrapper is a fresh value with default state, and it
        // buried `isBuiltIn` under itself. So `.modal` reached the host as "not ours", and
        // the one thing the flag exists to decide was decided the wrong way. `target` is
        // stored the same way and would be lost the same way: a push-shaped value would
        // reach the host as `.frontmostScreen`.
        if let alreadyErased = presentationType as? AnyPresentationType {
            self = alreadyErased
            return
        }
        self.presentationType = presentationType
    }

    public func makePresented<T>(content: StackItemContent, nextId: Int, coordinator: T) -> ViewControllerPresented? where T: NavigationCoordinatable {
        presentationType.makePresented(content: content, nextId: nextId, coordinator: coordinator)
    }

    public func makeViewController<Content: View>(content: Content) -> UIViewController {
        presentationType.makeViewController(content: content)
    }

    public func presented(parent: UIViewController,
                          content: UIViewController,
                          onAppeared: @escaping () -> Void,
                          onDismissed: @escaping () -> Void) {
        presentationType.presented(parent: parent, content: content,
                                   onAppeared: onAppeared, onDismissed: onDismissed)
    }

    func presented(parent: UIViewController, content: UIViewController,
                   context: PresentationContext,
                   onAppeared: @escaping () -> Void,
                   onDismissed: @escaping () -> Void) {
        if let contextual = presentationType as? ContextualPresentationType {
            contextual.presented(parent: parent, content: content, context: context,
                                 onAppeared: onAppeared, onDismissed: onDismissed)
        } else {
            presented(parent: parent, content: content,
                      onAppeared: onAppeared, onDismissed: onDismissed)
        }
    }

    public func dismissed(viewController: UIViewController) {
        presentationType.dismissed(viewController: viewController)
    }

    func dismissed(viewController: UIViewController, context: PresentationContext) {
        if let contextual = presentationType as? ContextualPresentationType {
            contextual.dismissed(viewController: viewController, context: context)
        } else {
            dismissed(viewController: viewController)
        }
    }
}

// MARK: - Convenience Initializers

extension AnyPresentationType {
    /// Create an AnyPresentationType directly with closures.
    // TODO(R62): 모든 앱이 Stinsen 2.2로 오르면 deprecated를 다시 붙인다.
    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        present: @escaping (UIViewController, VC) -> Void,
        dismiss: @escaping (UIViewController) -> Void,
        kind: PresentationKind = .custom
    ) {
        self.init(ClosurePresentation(make: make, present: present, dismiss: dismiss, kind: kind))
    }

    /// Create an AnyPresentationType with closures (default dismiss behavior).
    // TODO(R62): 모든 앱이 Stinsen 2.2로 오르면 deprecated를 다시 붙인다.
    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        present: @escaping (UIViewController, VC) -> Void,
        kind: PresentationKind = .custom
    ) {
        self.init(ClosurePresentation(make: make, present: present, kind: kind))
    }

    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        present: @escaping (UIViewController, VC, PresentationContext) -> Void,
        dismiss: @escaping (UIViewController) -> Void,
        kind: PresentationKind = .custom
    ) {
        self.init(ClosurePresentation(make: make, present: present, dismiss: dismiss, kind: kind))
    }

    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        present: @escaping (UIViewController, VC) -> Void,
        dismiss: @escaping (UIViewController, PresentationContext) -> Void,
        kind: PresentationKind = .custom
    ) {
        self.init(ClosurePresentation(make: make, present: present, dismiss: dismiss, kind: kind))
    }

    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        present: @escaping (UIViewController, VC, PresentationContext) -> Void,
        dismiss: @escaping (UIViewController, PresentationContext) -> Void,
        kind: PresentationKind = .custom
    ) {
        self.init(ClosurePresentation(make: make, present: present, dismiss: dismiss, kind: kind))
    }

    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        present: @escaping (UIViewController, VC, PresentationContext) -> Void,
        kind: PresentationKind = .custom
    ) {
        self.init(ClosurePresentation(make: make, present: present, kind: kind))
    }

    /// Create an AnyPresentationType that pushes onto a navigation container the core
    /// provides, rather than onto one it finds for itself.
    ///
    /// `present:` hands the closure the frontmost screen and leaves it to work out where
    /// that screen's navigation controller is — and that guess is what a push gets wrong.
    /// Here the closure is handed the `UINavigationController` to push onto, so there is
    /// nothing left to look up.
    ///
    /// - Parameter push: Puts `viewController` onto `navigationController`.
    /// - Parameter dismiss: Takes the screen back out.
    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        push: @escaping (_ navigationController: UINavigationController, _ viewController: VC) -> Void,
        dismiss: @escaping (UIViewController) -> Void
    ) {
        // The inner `present` is a trap, not a fallback. It is only reachable by calling
        // the public `presented(parent:content:onAppeared:onDismissed:)` directly, which
        // bypasses the core branch that hands `push` its navigation controller.
        self.init(ClosurePresentation(
            make: make,
            present: { _, viewController in
                PresentationMisuse.report("""
                    Stinsen: a push-shaped presentation (kind: \(PresentationKind.push)) was asked to \
                    `present` \(type(of: viewController)) from a parent screen. It pushes \
                    onto a navigation controller the core hands it, and nothing did. \
                    Nothing will happen; there is deliberately no fallback to \
                    `parent.navigationController`.
                    """)
            },
            dismiss: dismiss,
            kind: .push
        ))
        target = .navigationContainer(push: { navigationController, viewController in
            guard let typedViewController = viewController as? VC else {
                PresentationMisuse.report("""
                    Stinsen: this presentation can only push \(VC.self), but it was given \
                    \(type(of: viewController)). A presentation built with \
                    `AnyPresentationType(make:push:dismiss:)` is typed to whatever `make` \
                    returns, so it cannot push a view controller of another type.
                    """)
                return false
            }
            push(navigationController, typedViewController)
            return true
        })
    }

    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        push: @escaping (_ navigationController: UINavigationController, _ viewController: VC, _ context: PresentationContext) -> Void,
        dismiss: @escaping (UIViewController) -> Void
    ) {
        self.init(ClosurePresentation(
            make: make,
            present: { _, _, _ in
                PresentationMisuse.report("Stinsen: a push-shaped presentation was asked to present")
            },
            dismiss: dismiss,
            kind: .push
        ))
        target = .navigationContainer(push: { navigationController, viewController in
            guard let typedViewController = viewController as? VC else { return false }
            push(navigationController, typedViewController, PresentationContext())
            return true
        })
        contextualPush = { navigationController, viewController, context in
            guard let typedViewController = viewController as? VC else {
                PresentationMisuse.report("Stinsen: a push-shaped presentation received the wrong view controller type")
                return false
            }
            push(navigationController, typedViewController, context)
            return true
        }
    }

    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        push: @escaping (_ navigationController: UINavigationController, _ viewController: VC) -> Void,
        dismiss: @escaping (UIViewController, PresentationContext) -> Void
    ) {
        self.init(ClosurePresentation(
            make: make,
            present: { _, viewController in
                PresentationMisuse.report("""
                    Stinsen: a push-shaped presentation (kind: \(PresentationKind.push)) was asked to \
                    `present` \(type(of: viewController)) from a parent screen. It pushes \
                    onto a navigation controller the core hands it, and nothing did. \
                    Nothing will happen; there is deliberately no fallback to \
                    `parent.navigationController`.
                    """)
            },
            dismiss: dismiss,
            kind: .push
        ))
        target = .navigationContainer(push: { navigationController, viewController in
            guard let typedViewController = viewController as? VC else {
                PresentationMisuse.report("""
                    Stinsen: this presentation can only push \(VC.self), but it was given \
                    \(type(of: viewController)). A presentation built with \
                    `AnyPresentationType(make:push:dismiss:)` is typed to whatever `make` \
                    returns, so it cannot push a view controller of another type.
                    """)
                return false
            }
            push(navigationController, typedViewController)
            return true
        })
    }

    public init<VC: UIViewController>(
        make: @escaping (AnyView, @escaping () -> Void) -> VC,
        push: @escaping (_ navigationController: UINavigationController, _ viewController: VC, _ context: PresentationContext) -> Void,
        dismiss: @escaping (UIViewController, PresentationContext) -> Void
    ) {
        self.init(ClosurePresentation(
            make: make,
            present: { _, _, _ in
                PresentationMisuse.report("Stinsen: a push-shaped presentation was asked to present")
            },
            dismiss: dismiss,
            kind: .push
        ))
        target = .navigationContainer(push: { navigationController, viewController in
            guard let typedViewController = viewController as? VC else { return false }
            push(navigationController, typedViewController, PresentationContext())
            return true
        })
        contextualPush = { navigationController, viewController, context in
            guard let typedViewController = viewController as? VC else {
                PresentationMisuse.report("Stinsen: a push-shaped presentation received the wrong view controller type")
                return false
            }
            push(navigationController, typedViewController, context)
            return true
        }
    }
}

// MARK: - Standard Presentation Types

// The built-in presentations are typed to `UIViewController`, not to the
// `UIHostingController` their `make` closure happens to return.
//
// `ClosurePresentation` casts the content down to its `ViewController` parameter before
// handing it to `present`, so a presentation typed to `UIHostingController<AnyView>` can
// only ever present SwiftUI content the library built itself — a view controller the app
// supplied fails the cast and hits an assertion. Widening the parameter is what lets
// `route(.push, to: MyViewController())` work at all, and it costs nothing: `make` may
// still return whatever subclass it likes.
extension AnyPresentationType {

    /// The same closures as the public initialiser, plus the one thing an app cannot
    /// claim for itself: that this presentation is the library's own, and so its teardown
    /// is ours to collapse.
    private static func builtIn(
        make: @escaping (AnyView, @escaping () -> Void) -> UIViewController,
        present: @escaping (UIViewController, UIViewController, PresentationContext) -> Void,
        kind: PresentationKind,
        target: PresentationTarget = .frontmostScreen,
        contextualPush: ((UINavigationController, UIViewController, PresentationContext) -> Bool)? = nil
    ) -> AnyPresentationType {
        var presentation = AnyPresentationType(make: make, present: present, kind: kind)
        presentation.isBuiltIn = true
        presentation.target = target
        presentation.contextualPush = contextualPush
        return presentation
    }

    /// Push presentation using UINavigationController.
    ///
    /// Pushes onto the navigation container the core hands it, and keeps the default
    /// dismiss. Its `present` is the same trap as any push-shaped presentation's: it used to
    /// push through `parent.navigationController`, which is a second rule for where a push
    /// goes, and when the frontmost screen had no navigation controller it did nothing.
    public static var push: AnyPresentationType {
        builtIn(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { _, viewController, _ in
                PresentationMisuse.report("""
                    Stinsen: the built-in .push was asked to `present` \(type(of: viewController)) \
                    from a parent screen. It pushes onto a navigation controller the core \
                    hands it, and nothing did. There is deliberately no fallback to \
                    `parent.navigationController`.
                    """)
            },
            kind: .push,
            target: .navigationContainer(push: { navigationController, viewController in
                navigationController.pushViewController(viewController, animated: true)
                return true
            }),
            contextualPush: { navigationController, viewController, context in
                navigationController.pushViewController(viewController, animated: context.animated)
                return true
            }
        )
    }

    /// Modal presentation.
    public static var modal: AnyPresentationType {
        builtIn(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController, context in
                parent.present(viewController, animated: context.animated)
            },
            kind: .modal
        )
    }

    /// Full-screen modal presentation.
    public static var fullScreen: AnyPresentationType {
        builtIn(
            make: { content, _ -> UIViewController in
                let vc = UIHostingController(rootView: content)
                vc.modalPresentationStyle = .fullScreen
                return vc
            },
            present: { parent, viewController, context in
                viewController.modalPresentationStyle = .fullScreen
                parent.present(viewController, animated: context.animated)
            },
            kind: .fullScreen
        )
    }
}
