import Foundation
import SwiftUI
import Combine
import UIKit


/// A coordinator's root screen, and the anchor its later screens hang off.
///
/// There is one of these per coordinator now, not one per stack level. Levels used to
/// recurse — each presented screen was wrapped in another `NavigationCoordinatableView`
/// carrying the next depth index — because in the SwiftUI implementation each level
/// genuinely was a separate view value with no identity of its own. Over UIKit the
/// presented view controllers *are* the levels, so the recursion (and the index it
/// existed to carry) is gone.
struct NavigationCoordinatableView<T: NavigationCoordinatable>: View {
    var coordinator: T
    @ObservedObject var root: NavigationRoot

    var body: some View {
        coordinator
            .customize(AnyView(
                NavigationRootView(
                    root: root,
                    coordinator: coordinator
                )
                // The introspection view controller *is* the anchor — it is not used to
                // go looking for someone else's — and it lives *inside* `customize(_:)`
                // rather than outside it (while staying out of `NavigationRootView`,
                // which `CoordinatorNavigationViewController` also renders with itself
                // as the anchor).
                //
                // Placing it inside `customize(_:)` puts the anchor inside whatever
                // container `customize(_:)` wraps around the root (`HiddenNavigationView`,
                // `NavigationView`, `FloatingPanelRoot`, …), so `navigationController`
                // resolves naturally through UIKit containment instead of landing
                // alongside the container on the outer hosting controller.
                //
                // Keeping a representable per coordinator also keeps siblings isolated:
                //
                //     VStack { Text("…"); ChildCoordinator().view() }
                //
                // Walking up to an enclosing controller would give each child the *same*
                // anchor as its parent, and with it the parent's probe and idea of what
                // is in front. Here each representable gets a view controller of its own,
                // through which `navigationController`, `present` and
                // `navigationStackEntry` resolve via containment.
                .background(UIKitIntrospectionViewController(selector: { $0 }) {
                    coordinator.host.bind(base: $0)
                })
            ))
            // This is the `view()` entry: no `CoordinatorNavigationViewController` runs a
            // containment transition here, so nothing else empties the slot an animated
            // switch left, and its item would keep the outgoing coordinator alive until the
            // next switch overwrote it. The renderer reads only the active slot, and
            // SwiftUI keeps the outgoing view value itself for its removal transition.
            .onChange(of: root.activeSlotIndex) { _ in
                root.releaseInactiveSlot()
            }
    }

    init(coordinator: T) {
        self.coordinator = coordinator

        if coordinator.stack.root == nil {
            coordinator.setupRoot()
        }

        self.root = coordinator.stack.root
    }
}


// MARK: - NavigationRootView

/// Renders the two-slot root view with animated transitions.
///
/// Two-slot design is intentional: each slot independently holds its own
/// NavigationRootItem, preventing the "two B views" bug that a single
/// .id()-based approach causes. The onChange two-phase commit ensures
/// SwiftUI applies the removal transition on the visible slot before
/// swapping activeSlot.
struct NavigationRootView<T: NavigationCoordinatable>: View {
    @ObservedObject var root: NavigationRoot
    @StateObject var context = Context()

    let coordinator: T

    @Environment(\.dismiss) var dismissAction

    var body: some View {
        ZStack {
            slotView
        }
        .onAppear {
            // Released by its parent: the close was carried out, only the screen is still
            // on its way off. Neither the flag nor the parent is this view's to restore.
            if coordinator.stack.parent == nil && coordinator.stack.hasHadParent { return }
            // Shown again: a close asked for before this rendering has nothing left to
            // protect. A forward that reached no one (a wrapper with no parent yet, a proxy
            // with nothing to close) cannot report that, and a parent that stayed the same
            // would not clear the flag either.
            coordinator.stack.dismissalRequested = false
            guard coordinator.stack.parent == nil else { return }
            context.dismissProxy.dismissAction = dismissAction
            // `host`는 지금(onAppear 시점)이 아니라 나중에 실제로 dismiss가 호출되는
            // 시점에 base를 읽는다 — introspection VC의 바인딩이 이 onAppear보다
            // 늦게 끝날 수 있어서, 참조 그 자체(host)를 넘기고 base는 lazy하게 조회한다.
            context.dismissProxy.host = coordinator.host
            coordinator.stack.parent = context.dismissProxy
        }
    }

    @ViewBuilder
    var slotView: some View {
        if let slot = root.activeSlot {
            slot.item.child.view()
                .zIndex(slot.zIndex)
                .transition(slot.transition)
        }
    }

    @MainActor
    final class Context: ObservableObject {
        let dismissProxy = DismissProxy()
    }
}



/// Lightweight ChildDismissable that wraps SwiftUI's DismissAction.
/// Used as fallback parent when a coordinator has no real parent (e.g., root modal).
///
/// SwiftUI's `DismissAction` only understands two things: its own declarative
/// presentation graph (`.sheet`, `NavigationStack`, …), and one hop into raw UIKit —
/// "was my own hosting controller itself presented?" It cannot see through an extra
/// UIKit layer, such as being installed as the *root* of a `UINavigationController`
/// that was itself presented rather than pushed. In that shape, `self` was never
/// pushed (nothing to pop to) and was never presented (the nav was), so `dismiss()`
/// finds nothing to act on and silently does nothing.
///
/// `host` gives this a UIKit-native path for the coordinator's bound navigation entry
/// or presentation. It works before SwiftUI installs this proxy and for UIKit's
/// `viewController()` entry, which never installs one. When there is no bound UIKit
/// target, the proxy still uses `dismissAction` for SwiftUI presentations.
@MainActor
final class DismissProxy: ChildDismissable {
    var dismissAction: DismissAction?
    weak var host: NavigationHost?

    func dismissChild<T: Coordinatable>(coordinator: T, action: (() -> Void)?) {
        if let host, Self.dismissFromBoundHost(host, action: action) {
            return
        }
        dismissAction?()
        guard let action else { return }
        // SwiftUI says when it dismissed, not when the dismissal ended, so this is an
        // approximation: a turn after asking, and once the UIKit transition under this
        // coordinator's anchor, if there is one, has ended.
        NavigationHost.afterSettles(
            watching: { [weak host] in
                host?.base?.transitionCoordinator ?? host?.base?.navigationController?.transitionCoordinator
            },
            then: action
        )
    }

    /// Uses the bound anchor before SwiftUI's `onAppear` installs a proxy, including
    /// `viewController()`, which has no SwiftUI lifecycle callback. A coordinator embedded
    /// inside an app-owned presented hosting controller shares that controller's boundary;
    /// the caller cannot yet distinguish it from owning the whole presentation.
    static func dismissFromBoundHost(
        _ host: NavigationHost,
        context: PresentationContext = PresentationContext(),
        action: (() -> Void)?
    ) -> Bool {
        guard let base = host.base else { return false }

        if let navigationController = base.navigationController {
            guard let entry = base.navigationStackEntry,
                  let index = navigationController.viewControllers.firstIndex(of: entry) else {
                return false
            }
            if index > 0 {
                navigationController.popToViewController(
                    navigationController.viewControllers[index - 1], animated: context.animated
                )
                afterPop(of: navigationController, action)
                return true
            }
            if let (outerNav, previous) = enclosingNavigationPopTarget(for: navigationController) {
                outerNav.popToViewController(previous, animated: context.animated)
                afterPop(of: outerNav, action)
                return true
            }
            if let presenting = navigationController.presentingViewController {
                presenting.dismiss(animated: context.animated, completion: action)
                return true
            }
            return false
        }

        // The SwiftUI `view()` path can put the anchor inside a hosting controller that
        // was presented directly. Follow only containment ancestors of that anchor.
        var current: UIViewController? = base
        while let controller = current {
            if let presenting = controller.presentingViewController {
                presenting.dismiss(animated: context.animated, completion: action)
                return true
            }
            current = controller.parent
        }
        return false
    }

    /// Runs `action` once the pop just asked of `navigationController` has finished: when the
    /// transition that pop started completes (finished or cancelled), or a run loop turn later
    /// when it started none (not animated) or its coordinator will not take a completion.
    private static func afterPop(of navigationController: UINavigationController, _ action: (() -> Void)?) {
        guard let action else { return }
        // Never before the call returns: a pop that started no transition runs it a turn later.
        guard let transition = navigationController.transitionCoordinator else {
            DispatchQueue.main.async { action() }
            return
        }
        if !transition.animate(alongsideTransition: nil, completion: { _ in action() }) {
            DispatchQueue.main.async { action() }
        }
    }

    /// Returns the enclosing navigation controller and preceding stack entry when
    /// `navigationController` sits inside a pushed (non-root) entry of an outer navigation
    /// controller. Popping there closes only the pushed coordinator instead of letting
    /// `presentingViewController` dismiss a modal that hosts the outer navigation controller,
    /// or letting SwiftUI's `dismissAction` stop at the inner navigation boundary.
    private static func enclosingNavigationPopTarget(
        for navigationController: UINavigationController
    ) -> (UINavigationController, UIViewController)? {
        var current = navigationController.parent
        while let ancestor = current {
            if let outerNav = ancestor.navigationController,
               let entry = ancestor.navigationStackEntry,
               let index = outerNav.viewControllers.firstIndex(of: entry),
               index > 0 {
                return (outerNav, outerNav.viewControllers[index - 1])
            }
            current = ancestor.parent
        }
        return nil
    }
}
