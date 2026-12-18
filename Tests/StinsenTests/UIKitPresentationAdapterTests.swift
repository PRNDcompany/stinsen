//
//  UIKitPresentationAdapterTests.swift
//  StinsenTests
//
//  `AnyPresentationType(UIKitPresentation(...))` and `AnyPresentationType(make:present:...)`
//  built from the same closures are the same presentation, whichever of the two holds the
//  closures. Every question below is asked of both, side by side: what kind it reports, where
//  the core puts its screen, whether it is the library's own, whether it is contextual, and what
//  its closures are handed.
//
//  Written before `UIKitPresentation` became an adapter, and meant to pass before and after.
//  The methods build a `UIKitPresentation` on purpose, so they are marked deprecated rather
//  than left to warn.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

@MainActor
final class UIKitPresentationAdapterTests: XCTestCase {

    private final class Seen {
        var parents: [UIViewController] = []
        var screens: [UIViewController] = []
        var contexts: [String] = []
        var dismissed: [UIViewController] = []
    }

    private struct Observation: Equatable {
        var kind: PresentationKind
        var targetIsFrontmostScreen: Bool
        var isBuiltIn: Bool
        var isContextual: Bool
        var presentCalls: Int
        var everyParentIsTheOneGiven: Bool
        var everyScreenIsTheOneMade: Bool
        var contexts: [String]
        var dismissedIsTheScreen: Bool
    }

    private func makeScreen(_ content: AnyView, _ dismiss: @escaping () -> Void) -> UIViewController {
        UIHostingController(rootView: content)
    }

    private func describe(_ context: PresentationContext) -> String {
        "animated=\(context.animated) isRestoring=\(context.isRestoring)"
    }

    /// Runs the presentation the way the core does: makes a screen, presents it with a context,
    /// presents it again through the public requirement that carries none, and dismisses it.
    private func observe(_ presentation: AnyPresentationType, seen: Seen) -> Observation {
        let screen = presentation.makeViewController(content: Text("screen"))
        let parent = UIViewController()
        presentation.presented(
            parent: parent, content: screen,
            context: PresentationContext(animated: false, isRestoring: true),
            onAppeared: {}, onDismissed: {}
        )
        presentation.presented(parent: parent, content: screen, onAppeared: {}, onDismissed: {})
        presentation.dismissed(viewController: screen)

        let isFrontmost: Bool
        if case .frontmostScreen = presentation.target { isFrontmost = true } else { isFrontmost = false }

        return Observation(
            kind: presentation.kind,
            targetIsFrontmostScreen: isFrontmost,
            isBuiltIn: presentation.isBuiltIn,
            isContextual: presentation.presentationType is ContextualPresentationType,
            presentCalls: seen.screens.count,
            everyParentIsTheOneGiven: seen.parents.allSatisfy { $0 === parent },
            everyScreenIsTheOneMade: seen.screens.allSatisfy { $0 === screen },
            contexts: seen.contexts,
            dismissedIsTheScreen: seen.dismissed.count == 1 && seen.dismissed.first === screen
        )
    }

    // MARK: - Context-taking present closure

    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testErasedAdapter_withContextualPresent_matchesTheDirectBuild() {
        let directSeen = Seen()
        let direct = AnyPresentationType(
            make: self.makeScreen,
            present: { parent, screen, context in
                directSeen.parents.append(parent)
                directSeen.screens.append(screen)
                directSeen.contexts.append(self.describe(context))
            },
            dismiss: { directSeen.dismissed.append($0) }
        )

        let adapterSeen = Seen()
        let adapter = AnyPresentationType(UIKitPresentation(
            make: self.makeScreen,
            present: { parent, screen, context in
                adapterSeen.parents.append(parent)
                adapterSeen.screens.append(screen)
                adapterSeen.contexts.append(self.describe(context))
            },
            dismiss: { adapterSeen.dismissed.append($0) },
            kind: .fullScreen
        ))

        let fromDirect = observe(direct, seen: directSeen)
        let fromAdapter = observe(adapter, seen: adapterSeen)

        // The adapter still takes a `kind`; the direct build no longer does and is `.custom`.
        var expectedFromAdapter = fromDirect
        expectedFromAdapter.kind = .fullScreen
        XCTAssertEqual(fromAdapter, expectedFromAdapter, "wrapping the adapter must not change what it does")
        XCTAssertEqual(fromDirect.kind, .custom)
        XCTAssertTrue(fromDirect.targetIsFrontmostScreen)
        XCTAssertFalse(fromDirect.isBuiltIn)
        XCTAssertTrue(fromDirect.isContextual)
        XCTAssertEqual(fromDirect.presentCalls, 2)
        XCTAssertEqual(fromDirect.contexts,
                       ["animated=false isRestoring=true", "animated=true isRestoring=false"],
                       "the context given reaches the closure; the requirement without one hands over the default")
        XCTAssertTrue(fromDirect.everyParentIsTheOneGiven)
        XCTAssertTrue(fromDirect.everyScreenIsTheOneMade)
        XCTAssertTrue(fromDirect.dismissedIsTheScreen)
    }

    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testContextualDismissClosureReceivesTheSameContextThroughDirectAndAdapterBuilds() {
        let screen = UIViewController()
        let context = PresentationContext(animated: false, isRestoring: true)
        var directReceived: [(UIViewController, Bool, Bool)] = []
        var adapterReceived: [(UIViewController, Bool, Bool)] = []

        let direct = AnyPresentationType(
            make: self.makeScreen,
            present: { _, _ in },
            dismiss: { dismissed, passed in
                directReceived.append((dismissed, passed.animated, passed.isRestoring))
            }
        )
        let adapter = AnyPresentationType(UIKitPresentation(
            make: self.makeScreen,
            present: { _, _, _ in },
            dismiss: { dismissed, passed in
                adapterReceived.append((dismissed, passed.animated, passed.isRestoring))
            }
        ))

        direct.dismissed(viewController: screen, context: context)
        adapter.dismissed(viewController: screen, context: context)

        XCTAssertEqual(directReceived.count, 1)
        XCTAssertTrue(directReceived.first?.0 === screen)
        XCTAssertEqual(directReceived.map { $0.1 }, [false])
        XCTAssertEqual(directReceived.map { $0.2 }, [true])
        XCTAssertEqual(adapterReceived.count, 1)
        XCTAssertTrue(adapterReceived.first?.0 === screen)
        XCTAssertEqual(adapterReceived.map { $0.1 }, [false])
        XCTAssertEqual(adapterReceived.map { $0.2 }, [true])
    }

    // MARK: - Present closure without a context

    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testErasedAdapter_withPlainPresent_matchesTheDirectBuild() {
        let directSeen = Seen()
        let direct = AnyPresentationType(
            make: self.makeScreen,
            present: { parent, screen in
                directSeen.parents.append(parent)
                directSeen.screens.append(screen)
            },
            dismiss: { directSeen.dismissed.append($0) }
        )

        let adapterSeen = Seen()
        let adapter = AnyPresentationType(UIKitPresentation(
            make: self.makeScreen,
            present: { parent, screen in
                adapterSeen.parents.append(parent)
                adapterSeen.screens.append(screen)
            },
            dismiss: { adapterSeen.dismissed.append($0) }
        ))

        let fromDirect = observe(direct, seen: directSeen)
        let fromAdapter = observe(adapter, seen: adapterSeen)

        XCTAssertEqual(fromAdapter, fromDirect, "wrapping the adapter must not change what it does")
        XCTAssertEqual(fromDirect.kind, .custom)
        XCTAssertTrue(fromDirect.targetIsFrontmostScreen)
        XCTAssertFalse(fromDirect.isBuiltIn)
        XCTAssertTrue(fromDirect.isContextual)
        XCTAssertEqual(fromDirect.presentCalls, 2)
        XCTAssertTrue(fromDirect.everyParentIsTheOneGiven)
        XCTAssertTrue(fromDirect.everyScreenIsTheOneMade)
        XCTAssertTrue(fromDirect.dismissedIsTheScreen)
    }

    // MARK: - Default dismiss (the two initialisers that take no dismiss closure)

    /// Puts the presentation's screen on top of a navigation stack, dismisses it through the
    /// presentation, and returns how many screens the stack holds afterwards. The default
    /// dismiss pops a pushed screen, so a stack of two goes back to one.
    private func stackDepthAfterDefaultDismiss(_ presentation: AnyPresentationType) -> Int {
        let screen = presentation.makeViewController(content: Text("screen"))
        let navigation = UINavigationController(rootViewController: UIViewController())
        navigation.setViewControllers([navigation.viewControllers[0], screen], animated: false)
        presentation.dismissed(viewController: screen)
        return navigation.viewControllers.count
    }

    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testErasedAdapter_withPlainPresentAndDefaultDismiss_matchesTheDirectBuild() {
        let directSeen = Seen()
        let direct = AnyPresentationType(
            make: self.makeScreen,
            present: { parent, screen in
                directSeen.parents.append(parent)
                directSeen.screens.append(screen)
            }
        )

        let adapterSeen = Seen()
        let adapter = AnyPresentationType(UIKitPresentation(
            make: self.makeScreen,
            present: { parent, screen in
                adapterSeen.parents.append(parent)
                adapterSeen.screens.append(screen)
            },
            kind: .modal
        ))

        let fromDirect = observe(direct, seen: directSeen)
        let fromAdapter = observe(adapter, seen: adapterSeen)

        // The adapter still takes a `kind`; the direct build no longer does and is `.custom`.
        var expectedFromAdapter = fromDirect
        expectedFromAdapter.kind = .modal
        XCTAssertEqual(fromAdapter, expectedFromAdapter, "wrapping the adapter must not change what it does")
        XCTAssertEqual(fromDirect.kind, .custom)
        XCTAssertTrue(fromDirect.targetIsFrontmostScreen)
        XCTAssertFalse(fromDirect.isBuiltIn)
        XCTAssertTrue(fromDirect.isContextual)
        XCTAssertEqual(fromDirect.presentCalls, 2)
        XCTAssertTrue(fromDirect.everyParentIsTheOneGiven)
        XCTAssertTrue(fromDirect.everyScreenIsTheOneMade)

        let directDepth = stackDepthAfterDefaultDismiss(direct)
        XCTAssertEqual(stackDepthAfterDefaultDismiss(adapter), directDepth,
                       "the adapter's default dismiss must do what the direct build's does")
        XCTAssertEqual(directDepth, 1, "the default dismiss pops a pushed screen")
    }

    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testErasedAdapter_withContextualPresentAndDefaultDismiss_matchesTheDirectBuild() {
        let directSeen = Seen()
        let direct = AnyPresentationType(
            make: self.makeScreen,
            present: { parent, screen, context in
                directSeen.parents.append(parent)
                directSeen.screens.append(screen)
                directSeen.contexts.append(self.describe(context))
            }
        )

        let adapterSeen = Seen()
        let adapter = AnyPresentationType(UIKitPresentation(
            make: self.makeScreen,
            present: { parent, screen, context in
                adapterSeen.parents.append(parent)
                adapterSeen.screens.append(screen)
                adapterSeen.contexts.append(self.describe(context))
            },
            kind: .modal
        ))

        let fromDirect = observe(direct, seen: directSeen)
        let fromAdapter = observe(adapter, seen: adapterSeen)

        // The adapter still takes a `kind`; the direct build no longer does and is `.custom`.
        var expectedFromAdapter = fromDirect
        expectedFromAdapter.kind = .modal
        XCTAssertEqual(fromAdapter, expectedFromAdapter, "wrapping the adapter must not change what it does")
        XCTAssertEqual(fromDirect.kind, .custom)
        XCTAssertTrue(fromDirect.targetIsFrontmostScreen)
        XCTAssertFalse(fromDirect.isBuiltIn)
        XCTAssertTrue(fromDirect.isContextual)
        XCTAssertEqual(fromDirect.presentCalls, 2)
        XCTAssertEqual(fromDirect.contexts,
                       ["animated=false isRestoring=true", "animated=true isRestoring=false"],
                       "the context given reaches the closure; the requirement without one hands over the default")
        XCTAssertTrue(fromDirect.everyParentIsTheOneGiven)
        XCTAssertTrue(fromDirect.everyScreenIsTheOneMade)

        let directDepth = stackDepthAfterDefaultDismiss(direct)
        XCTAssertEqual(stackDepthAfterDefaultDismiss(adapter), directDepth,
                       "the adapter's default dismiss must do what the direct build's does")
        XCTAssertEqual(directDepth, 1, "the default dismiss pops a pushed screen")
    }
}
