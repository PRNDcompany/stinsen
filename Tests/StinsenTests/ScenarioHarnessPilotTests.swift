import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

// The presentation is deliberately shaped like an app/lib extension. Both 2.1.1 and the
// new core compile this constructor; a built-in .push would not exercise that boundary.
@MainActor
private enum ScenarioHarnessPresentation {
    static func push() -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, _ in
                let controller = UIHostingController(rootView: content)
                controller.title = "detail"
                return controller
            },
            present: { parent, controller in
                parent.navigationController?.pushViewController(controller, animated: false)
            },
            dismiss: { controller in
                controller.navigationController?.popViewController(animated: false)
            }
        ))
    }
}

@MainActor
private final class ScenarioHarnessCoordinator: NavigationCoordinatable {
    let stack = NavigationStack<ScenarioHarnessCoordinator>(initial: \.main)

    @Root var main = makeMain
    @Route(ScenarioHarnessPresentation.push()) var detail = makeDetail

    func makeMain() -> some View { Text("main") }
    func makeDetail() -> some View { Text("detail") }
}

final class ScenarioHarnessPilotTests: XCTestCase {
    @MainActor
    func testPilot_customPushThenPop_emitsComparableEvent() throws {
        let coordinator = ScenarioHarnessCoordinator()
        let root = UIHostingController(rootView: coordinator.view())
        root.title = "root"
        let navigation = UINavigationController(rootViewController: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()

        var screens = [screenNames(in: navigation)]
        var onDismiss = 0
        var completion = 0
        let completionRan = expectation(description: "popLast's completion ran")
        let dismissRan = expectation(description: "the route's onDismiss ran")
        coordinator.route(to: \.detail, onDismiss: {
            onDismiss += 1
            if onDismiss == 1 { dismissRan.fulfill() }
        })
        awaitHostIdle(of: [coordinator.host], "the custom push put the detail screen on the navigation controller",
                      until: { navigation.viewControllers.count == 2 }, timeout: 3)
        screens.append(screenNames(in: navigation))

        coordinator.popLast {
            completion += 1
            if completion == 1 { completionRan.fulfill() }
        }
        wait(for: [completionRan], timeout: 3)
        awaitHostIdle(of: [coordinator.host], "the navigation controller is back to the root",
                      until: { navigation.viewControllers.count == 1 }, timeout: 3)
        // The old core ties dismissal notification to the screen's release, which may
        // follow the UIKit completion. Compare after that callback has had a chance to run.
        wait(for: [dismissRan], timeout: 3)
        screens.append(screenNames(in: navigation))

        let failures = navigation.viewControllers.count == 1 && screens.contains("root>detail")
            ? [String]() : ["custom presentation did not arrive or leave"]
        let event: [String: Any] = [
            "case_id": "HARNESS-PILOT",
            "screens": screens,
            "on_dismiss": onDismiss,
            "completion": completion,
            "failures": failures,
        ]
        let data = try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys])
        print("SCENARIO_EVENT " + String(decoding: data, as: UTF8.self))
        XCTAssertTrue(screens.contains("root>detail"), "custom presentation never pushed")
        window.isHidden = true
    }

    @MainActor
    private func screenNames(in navigation: UINavigationController) -> String {
        navigation.viewControllers.map { $0.title ?? "untitled" }.joined(separator: ">")
    }
}
