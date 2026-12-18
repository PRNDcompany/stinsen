//
//  PresentationReleaseTests.swift
//  StinsenTests
//
//  Whatever shape a presentation comes in, putting a screen up with it must not keep anything
//  alive once the screen is closed, or once the coordinator that showed it is let go: not the
//  child coordinator, not the view controller, not an object the presentation's closures
//  captured, not the parent.
//
//  Each shape is shown twice. "closed" takes the screen back with `popLast()` and then lets go
//  of everything. "parentReleased" lets go of the parent while the screen is still up. Both end
//  by waiting for the weak references to clear.
//
//  Everything is let go of only after UIKit has finished the transition it started: a screen
//  UIKit is still animating is held by UIKit, and that is not the presentation's doing.
//
//  The built-in `.modal` is not here: a bare XCTest host never finishes a present transition
//  (see `PushShapedPresentationTests`), so it is asked in the app-hosted target, in
//  `Examples/App/HostedTests/PushShapedPresentationTests.swift`. The shapes that present do so
//  by pushing onto the navigation controller, which a bare host does finish; that is the
//  closure's business, and the shape under test is the initialiser.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

@MainActor
final class PresentationReleaseTests: XCTestCase {

    /// Captured by every closure of a presentation. The test holds it weakly, so it lives
    /// exactly as long as something holds those closures.
    private final class Probe {}

    /// Holds the screens weakly, so it never keeps one alive itself: the view controller
    /// `make` returned, and the one UIKit ended up showing (the same one, unless the child
    /// coordinator brings its own).
    private final class Recorder {
        weak var viewController: UIViewController?
        weak var screen: UIViewController?
    }

    private typealias Make = (AnyView, @escaping () -> Void) -> UIViewController

    private func makeHosting(_ probe: Probe, _ recorder: Recorder) -> Make {
        return { content, _ in
            withExtendedLifetime(probe) {}
            let viewController = UIHostingController(rootView: content)
            recorder.viewController = viewController
            return viewController
        }
    }

    /// Shows a child coordinator with the presentation `build` makes, optionally takes it back,
    /// lets go of everything the test holds, and expects every weak reference to clear.
    private func assertReleased(
        closing: Bool,
        file: StaticString = #filePath, line: UInt = #line,
        _ build: (Probe, Recorder) -> AnyPresentationType
    ) {
        weak var weakParent: TestNavigationCoordinator?
        weak var weakChild: TestChildCoordinator?
        weak var weakProbe: Probe?
        let recorder = Recorder()

        autoreleasepool {
            let probe = Probe()
            weakProbe = probe
            let parent = TestNavigationCoordinator()
            weakParent = parent
            let fixture = HostFixture(coordinator: parent)

            let child = parent.route(build(probe, recorder), to: TestChildCoordinator())
            weakChild = child

            // The host's own transition is over and UIKit has finished the push under it. Not failing on the
            // ceiling here: the assertion below says what was missing.
            awaitHostIdle(of: [parent.host], "the screen has arrived and UIKit has finished the push", until: { [weak fixture] in
                guard let navigation = fixture?.navigation else { return false }
                return navigation.viewControllers.count == 2 && navigation.transitionCoordinator == nil
            }, timeout: 3, failsOnTimeout: false)
            let screen: UIViewController? = fixture.navigation.viewControllers.count == 2 ? fixture.navigation.viewControllers.last : nil
            XCTAssertNotNil(screen, "the screen never arrived, so there is nothing to release", file: file, line: line)
            recorder.screen = screen

            if closing {
                parent.popLast()
                awaitHostIdle(of: [parent.host], "the screen has been taken back and UIKit has finished the pop", until: { [weak fixture] in
                    guard let navigation = fixture?.navigation else { return false }
                    return navigation.viewControllers.count == 1 && navigation.transitionCoordinator == nil
                }, timeout: 3, failsOnTimeout: false)
                XCTAssertEqual(fixture.navigation.viewControllers.count, 1,
                               "the screen was not taken back", file: file, line: line)
            }
        }

        // Nothing announces a release, so it is asked at the end of every turn. Not failing on the ceiling:
        // the assertions below name which reference was still held.
        awaitObserved("every weak reference has cleared", timeout: 3, failsOnTimeout: false, until: {
            weakParent == nil && weakChild == nil && weakProbe == nil
                && recorder.viewController == nil && recorder.screen == nil
        })

        XCTAssertNil(weakChild, "the child coordinator is still alive", file: file, line: line)
        XCTAssertNil(recorder.viewController, "the view controller `make` returned is still alive", file: file, line: line)
        XCTAssertNil(recorder.screen, "the screen UIKit showed is still alive", file: file, line: line)
        XCTAssertNil(weakProbe, "something still holds the presentation's closures", file: file, line: line)
        XCTAssertNil(weakParent, "the parent coordinator is still alive", file: file, line: line)
    }

    // MARK: - Shapes

    private func pushTwoArguments(_ probe: Probe, _ recorder: Recorder) -> AnyPresentationType {
        AnyPresentationType(
            make: makeHosting(probe, recorder),
            push: { navigation, viewController in
                withExtendedLifetime(probe) {}
                navigation.pushViewController(viewController, animated: false)
            },
            dismiss: { viewController in
                withExtendedLifetime(probe) {}
                viewController.navigationController?.popViewController(animated: false)
            }
        )
    }

    private func pushThreeArguments(_ probe: Probe, _ recorder: Recorder) -> AnyPresentationType {
        AnyPresentationType(
            make: makeHosting(probe, recorder),
            push: { navigation, viewController, _ in
                withExtendedLifetime(probe) {}
                navigation.pushViewController(viewController, animated: false)
            },
            dismiss: { viewController in
                withExtendedLifetime(probe) {}
                viewController.navigationController?.popViewController(animated: false)
            }
        )
    }

    private func presentPlain(_ probe: Probe, _ recorder: Recorder) -> AnyPresentationType {
        AnyPresentationType(
            make: makeHosting(probe, recorder),
            present: { parent, viewController in
                withExtendedLifetime(probe) {}
                parent.navigationController?.pushViewController(viewController, animated: false)
            },
            dismiss: { viewController in
                withExtendedLifetime(probe) {}
                viewController.navigationController?.popViewController(animated: false)
            }
        )
    }

    private func presentWithContext(_ probe: Probe, _ recorder: Recorder) -> AnyPresentationType {
        AnyPresentationType(
            make: makeHosting(probe, recorder),
            present: { parent, viewController, _ in
                withExtendedLifetime(probe) {}
                parent.navigationController?.pushViewController(viewController, animated: false)
            },
            dismiss: { viewController in
                withExtendedLifetime(probe) {}
                viewController.navigationController?.popViewController(animated: false)
            }
        )
    }

    // MARK: - Built-in

    func testBuiltInPush_closed_releasesEverything() {
        assertReleased(closing: true) { _, _ in .push }
    }

    func testBuiltInPush_parentReleased_releasesEverything() {
        assertReleased(closing: false) { _, _ in .push }
    }

    // MARK: - AnyPresentationType(make:push:dismiss:)

    func testPushTwoArguments_closed_releasesEverything() {
        assertReleased(closing: true, pushTwoArguments)
    }

    func testPushTwoArguments_parentReleased_releasesEverything() {
        assertReleased(closing: false, pushTwoArguments)
    }

    func testPushThreeArguments_closed_releasesEverything() {
        assertReleased(closing: true, pushThreeArguments)
    }

    func testPushThreeArguments_parentReleased_releasesEverything() {
        assertReleased(closing: false, pushThreeArguments)
    }

    // MARK: - AnyPresentationType(make:present:...)

    func testPresentPlain_closed_releasesEverything() {
        assertReleased(closing: true, presentPlain)
    }

    func testPresentPlain_parentReleased_releasesEverything() {
        assertReleased(closing: false, presentPlain)
    }

    func testPresentWithContext_closed_releasesEverything() {
        assertReleased(closing: true, presentWithContext)
    }

    func testPresentWithContext_parentReleased_releasesEverything() {
        assertReleased(closing: false, presentWithContext)
    }

    // MARK: - AnyPresentationType(UIKitPresentation(...))

    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testErasedAdapter_closed_releasesEverything() {
        assertReleased(closing: true) { probe, recorder in
            AnyPresentationType(UIKitPresentation(
                make: self.makeHosting(probe, recorder),
                present: { parent, viewController in
                    withExtendedLifetime(probe) {}
                    parent.navigationController?.pushViewController(viewController, animated: false)
                },
                dismiss: { viewController in
                    withExtendedLifetime(probe) {}
                    viewController.navigationController?.popViewController(animated: false)
                }
            ))
        }
    }

    @available(*, deprecated, message: "builds a UIKitPresentation on purpose")
    func testErasedAdapter_parentReleased_releasesEverything() {
        assertReleased(closing: false) { probe, recorder in
            AnyPresentationType(UIKitPresentation(
                make: self.makeHosting(probe, recorder),
                present: { parent, viewController in
                    withExtendedLifetime(probe) {}
                    parent.navigationController?.pushViewController(viewController, animated: false)
                },
                dismiss: { viewController in
                    withExtendedLifetime(probe) {}
                    viewController.navigationController?.popViewController(animated: false)
                }
            ))
        }
    }
}
