//
//  AppHostWindow.swift
//  StinsenHostedTests
//
//  The window the hosted fixtures put their screens in. Inside the example app (TEST_HOST) a
//  window belongs on the app's scene; a `UIWindow(frame:)` with no scene is how the bare
//  XCTest host builds one, and the fixtures in `Tests/StinsenTests` do that.
//
//  Measured (U1-D-hosted, simulator iOS 26.5): a present from a scene-less `HostFixture` window
//  inside the app host reports completion after 0.005s (animated) — the transition is skipped,
//  so nothing is ever in flight. From a window on the app's scene it reports after 0.522s
//  (animated) and 0.217s (not), as a push does. The tests moved here are about what the host
//  does while a transition is in flight, so they run on the scene window.
//

import UIKit

@MainActor
enum AppHostWindow {

    /// A visible window of the app's own scene, 390 x 844 like the bare fixtures'.
    static func make() -> UIWindow {
        let frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let scene else { return UIWindow(frame: frame) }
        let window = UIWindow(windowScene: scene)
        window.frame = frame
        return window
    }
}
