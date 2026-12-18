import Foundation
import UIKit
import SwiftUI

import Stinsen

@main
struct MainApp {
    /// Boots the same coordinator through either runtime's entry point.
    ///
    /// `--uikit-entry` starts from a `SceneDelegate` that sets
    /// `window.rootViewController = MainCoordinator().viewController()`; without it the
    /// app starts from a SwiftUI `App` rendering `MainCoordinator().view()`.
    ///
    /// This exists so the UI tests can run **unchanged** against both. The screens, the
    /// routes and the assertions are identical either way — which is precisely the claim
    /// being made, and it is not one that can be checked by reading the code.
    static func main() {
        let usesRecordDemoEntry = UserDefaults.standard.string(forKey: "StinsenExampleEntry") == "uikit-record"
        let usesUIKitEntry = CommandLine.arguments.contains("--uikit-entry") || usesRecordDemoEntry

        if #available(iOS 14.0, *), !usesUIKitEntry {
            StinsenApp.main()
        } else {
            UIApplicationMain(
                CommandLine.argc,
                CommandLine.unsafeArgv,
                nil,
                NSStringFromClass(AppDelegate.self))
        }
    }
}

class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Override point for customization after application launch.
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Called when a new scene session is being created.
        // Use this method to select a configuration to create the new scene with.
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
    
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        // Called when the user discards a scene session.
        // If any sessions were discarded while the application was not running, this will be called shortly after application:didFinishLaunchingWithOptions.
        // Use this method to release any resources that were specific to the discarded scenes, as they will not return.
    }
}

class DefaultSceneDelegate: UIResponder, UIWindowSceneDelegate {
    private static let restorationActivityType = "se.rundfunk.stinsenapp.record-demo"
    private static let restorationPayloadKey = "recordSnapshot"

    var window: UIWindow?
    private var coordinator: MainCoordinator?
    private var recordDemoCoordinator: RecordDemoCoordinator?
    private var restorationTask: Task<Void, Never>?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        AppEntryMarker.mode = "uikit"

        let window = UIWindow(windowScene: windowScene)
        // No `UIHostingController` in sight. This used to read
        // `UIHostingController(rootView: MainCoordinator().view())` — a UIKit app had to
        // host the coordinator itself, because SwiftUI was the only way in.
        if CommandLine.arguments.contains("--record-demo") ||
            UserDefaults.standard.string(forKey: "StinsenExampleEntry") == "uikit-record" {
            let coordinator = RecordDemoCoordinator()
            recordDemoCoordinator = coordinator
            window.rootViewController = coordinator.viewController()
        } else {
            let coordinator = MainCoordinator()
            self.coordinator = coordinator
            window.rootViewController = coordinator.viewController()
        }
        self.window = window
        window.makeKeyAndVisible()

        // A URL supplied with this cold connection wins over the saved screen line.
        if let url = connectionOptions.urlContexts.first?.url ??
            connectionOptions.userActivities.compactMap(\.webpageURL).first {
            coordinator?.handle(url)
            recordDemoCoordinator?.handle(url)
            return
        }
        guard connectionOptions.userActivities.isEmpty,
              let recordDemoCoordinator,
              let activity = session.stateRestorationActivity,
              activity.activityType == Self.restorationActivityType,
              let data = activity.userInfo?[Self.restorationPayloadKey] as? Data else { return }
        restorationTask = Task { [weak recordDemoCoordinator] in
            guard let recordDemoCoordinator else { return }
            _ = await recordDemoCoordinator.restoreRouteLineSnapshot(from: data)
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else { return }
        restorationTask?.cancel()
        restorationTask = nil
        coordinator?.handle(url)
        recordDemoCoordinator?.handle(url)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard userActivity.activityType != Self.restorationActivityType else { return }
        restorationTask?.cancel()
        restorationTask = nil
        if let url = userActivity.webpageURL {
            coordinator?.handle(url)
            recordDemoCoordinator?.handle(url)
        }
    }

    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        guard let recordDemoCoordinator,
              let data = try? JSONEncoder().encode(recordDemoCoordinator.captureRouteLineSnapshot()) else { return nil }
        if CommandLine.arguments.contains("--c2-activity-signal") {
            NSLog("C2_RECORD_ACTIVITY_SAVED bytes=%ld", data.count)
        }
        let activity = NSUserActivity(activityType: Self.restorationActivityType)
        activity.userInfo = [Self.restorationPayloadKey: data]
        activity.isEligibleForSearch = false
        activity.isEligibleForHandoff = false
        return activity
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        restorationTask?.cancel()
        restorationTask = nil
    }
}

/// Opt-in UIKit scene example, separate from the authentication demo above.
@MainActor
private final class RecordDemoCoordinator: RouteLineProviding {
    let stack = Stinsen.NavigationStack<RecordDemoCoordinator>(initial: \.start)

    @Root var start = makeStart
    @Route(.push) var carList = makeCarList
    @Route(.push) var carDetail = makeCarDetail

    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\RecordDemoCoordinator.carList),
         RouteLineEntry(\RecordDemoCoordinator.carDetail)]
    }

    func handle(_ url: URL) {
        guard url.scheme == "stinsenapp", url.host == "record-demo",
              url.path == "/cars" else { return }
        route(to: \.carList, "market")
    }

    func makeStart() -> UIViewController {
        let content = VStack {
            Text("Record demo start").accessibilityIdentifier("record-demo-start")
            Button("Car list") { self.route(to: \.carList, "market") }
                .accessibilityIdentifier("record-demo-open-list")
        }
        return UINavigationController(rootViewController: UIHostingController(rootView: content))
    }

    func makeCarList(_ market: String) -> some View {
        VStack {
            Text("Car list: \(market)").accessibilityIdentifier("record-demo-list")
            Button("Car detail") { self.route(to: \.carDetail, "car-123") }
                .accessibilityIdentifier("record-demo-open-detail")
        }
    }

    func makeCarDetail(_ carHashId: String) -> some View {
        Text("Car detail: \(carHashId)").accessibilityIdentifier("record-demo-detail")
    }
}
