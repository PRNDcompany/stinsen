//
//  NavlessHostFixture.swift
//  StinsenTests
//
//  A window whose root is the coordinator's anchor and nothing else: no navigation
//  controller anywhere, so the frontmost screen has no navigation container and a push has
//  nowhere to go.
//
//  This is how a test gets "the frontmost screen is outside any navigation controller"
//  without putting a modal up. A bare XCTest host never finishes a present transition (see
//  `NavigationCoordinatableTests`, "In a bare XCTest host the presentation animation never
//  completes"), so a screen presented over `HostFixture` stays `isBeingPresented` and the
//  host keeps waiting for it. With the anchor as the window's root nothing is presented and
//  nothing waits, and the core meets the same input: a frontmost screen that neither sits in
//  nor holds a `UINavigationController`.
//
//  What it cannot say is that a modal *covers* a navigation controller underneath. That is a
//  rule about `ScreenChain.navigationContainer(for:)` and is asked of it directly, in
//  `ScreenChainTests`.
//

import UIKit
@testable import Stinsen

@MainActor
final class NavlessHostFixture {

    let window: UIWindow

    /// The screen the coordinator hangs its own off. It is the window's root and sits in
    /// nothing.
    let base = UIViewController()

    init<T: NavigationCoordinatable>(coordinator: T) {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = base
        window.makeKeyAndVisible()
        base.loadViewIfNeeded()
        window.layoutIfNeeded()

        coordinator.host.bind(base: base)
        DeferredMisuseReportLifetime.register(coordinator.host)
        precondition(base.viewIfLoaded?.window != nil,
                     "fixture is not on screen; the coordinator would have nowhere to present")
    }

    deinit {
        window.isHidden = true
    }
}
