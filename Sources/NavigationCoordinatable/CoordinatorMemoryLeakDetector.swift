import Foundation
import UIKit

/// Debug-only memory leak detector for coordinators.
///
/// A coordinator that Stinsen has let go of — closed by any path, or taken out as a root — must be
/// gone from memory shortly after. Anything still alive two seconds later is reported: one line on
/// the console, and an alert in a window of its own unless `showsAlert` is off.
///
/// The check is made in one place (`trackClosed`), and it is called wherever a coordinator leaves
/// Stinsen's hands: `NavigationHost.release(_:)` and `fail(...)` for a screen's coordinator, the root switch
/// for the outgoing root, and the teardown cascade for the roots and tabs that have no screen record.
/// Nothing here runs in a Release build.
///
/// The one public member is `showsAlert`.
@MainActor
public final class CoordinatorMemoryLeakDetector {
    static let shared = CoordinatorMemoryLeakDetector()

    private init() {}

    /// Whether a leak also raises an alert window. On by default.
    ///
    /// Only used in DEBUG builds. Turning it off removes the alert and nothing else: the line on the
    /// console is still printed. Release builds do not check, so this has no effect there; it is
    /// declared in every configuration so the API is the same.
    public static var showsAlert = true

    #if DEBUG
    /// How long a coordinator has to be gone. Not a setting.
    private static let delay: TimeInterval = 2.0

    /// What one leak says, in the words the console line and the alert both use.
    struct Report: Equatable {
        /// The coordinator's own type, never the `AnyCoordinator` box around it.
        let coordinatorType: String
        /// Why Stinsen let go of it: `popped`, `dismissed`, `detached`, `replaced`, or the
        /// `ScreenPresentationFailure` case that took its route back.
        let reason: String
        let parentType: String
        let route: String

        var line: String {
            "Stinsen: \(coordinatorType) is still in memory 2s after it was closed (\(reason)), "
                + "opened by \(parentType) as \(route)"
        }
    }

    /// Every leak reported since the last `resetForTesting()`, in the order they were found.
    private(set) var reports: [Report] = []

    /// Called when a check has run to its end, with the type of the coordinator it was for and the report if
    /// it found a leak. The event a test waits on: a check that found nothing says nothing else.
    var checkDidFinish: ((_ coordinatorType: String, _ report: Report?) -> Void)?

    /// Called when every alert that was asked for has been presented.
    var alertsDidSettle: (() -> Void)?

    /// What is waiting for its two seconds, so an object that arrives by two paths is checked once.
    /// The object is held weakly; an entry whose object is gone (or is another one that was given the
    /// same address since) does not stand for the new arrival.
    private var pending: [ObjectIdentifier: WeakObject] = [:]

    private final class WeakObject {
        weak var object: AnyObject?
        init(_ object: AnyObject) { self.object = object }
    }

    /// The window the alerts are shown in, kept so that several leaks stack in it. It is not the key window.
    private var alertWindow: UIWindow?
    private var queuedMessages: [String] = []
    private var isPresentingAlert = false
    /// Bumped by `resetForTesting()`, so a presentation that began before it does not carry on after it.
    private var generation = 0
    #endif

    /// Checks, two seconds from now, that `object` is gone.
    ///
    /// `object` is unwrapped from any `AnyCoordinator` box first and held weakly: the box is dropped
    /// along with the screen record, so a weak reference to it would read as gone whatever the
    /// coordinator inside it did.
    func trackClosed(_ object: AnyObject, reason: String, parent: AnyObject?, route: String) {
        #if DEBUG
        let target = coordinatorInstance(object: object)
        let id = ObjectIdentifier(target)
        if let known = pending[id], known.object === target { return }
        pending[id] = WeakObject(target)
        trackUnrecordedChildren(of: target, reason: reason)

        let report = Report(
            coordinatorType: String(describing: type(of: target)),
            reason: reason,
            parentType: parent.map { String(describing: type(of: coordinatorInstance(object: $0))) } ?? "no parent",
            route: route
        )
        let generation = self.generation
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay) { [weak self, weak target] in
            guard let self, self.generation == generation else { return }
            if let known = self.pending[id], known.object == nil || known.object === target {
                self.pending[id] = nil
            }
            guard target != nil else {
                self.finish(report.coordinatorType, nil)
                return
            }
            self.reports.append(report)
            print(report.line)
            if Self.showsAlert { self.present(message: Self.message(for: report)) }
            self.finish(report.coordinatorType, report)
        }
        #endif
    }

    #if DEBUG
    /// What hangs beneath a coordinator that has no screen record to be reached from: the coordinators it shows as
    /// its root, the tabs of a tab coordinator, what a wrapper wraps. They go when it goes, so each is checked for
    /// the same reason, with the closed coordinator as its parent. One that a record already reached is checked
    /// once, by whichever came first (the record's own reason when it is closed by an unwind, this one otherwise).
    private func trackUnrecordedChildren(of target: AnyObject, reason: String) {
        if let navigation = target as? any NavigationCoordinatable {
            for root in navigation.rootCoordinators {
                trackClosed(root, reason: reason, parent: target, route: "root")
            }
        } else if let tabs = target as? any TabCoordinatable {
            for (index, item) in (tabs.child.allItems ?? []).enumerated() {
                guard let tab = item.presentable as? any Coordinatable else { continue }
                trackClosed(coordinatorInstance(tab), reason: reason, parent: target, route: "tab \(index)")
            }
        } else if let exposing = target as? ChildCoordinatorExposing {
            for child in exposing.childCoordinators {
                trackClosed(child, reason: reason, parent: target, route: "child")
            }
        }
    }

    private func finish(_ coordinatorType: String, _ report: Report?) {
        checkDidFinish?(coordinatorType, report)
    }

    private static func message(for report: Report) -> String {
        """
        ⚠️ Memory Leak Detected!

        Coordinator: \(report.coordinatorType)
        Closed: \(report.reason)
        Opened by: \(report.parentType)
        Route: \(report.route)

        This coordinator was closed but is still in memory after 2 seconds.
        Check for retain cycles or strong references.
        """
    }

    /// Shows an alert in a window of its own: it is not part of the app's presentation chain.
    /// Alerts stack, one on top of the next, each put up once the one under it has finished
    /// appearing (UIKit drops a presentation made while another is still being presented).
    private func present(message: String) {
        queuedMessages.append(message)
        presentNext()
    }

    private func presentNext() {
        // A window that was taken away (hidden) under a presentation in flight never completes it.
        if isPresentingAlert, alertWindow?.isHidden != false { isPresentingAlert = false }
        guard !isPresentingAlert else { return }
        guard !queuedMessages.isEmpty else {
            alertsDidSettle?()
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            queuedMessages.removeAll()
            return
        }
        let message = queuedMessages.removeFirst()
        let window = alertWindow ?? UIWindow(windowScene: scene)
        if window.rootViewController == nil {
            window.windowLevel = .alert + 1
            window.rootViewController = UIViewController()
            window.rootViewController?.view.backgroundColor = .clear
        }
        alertWindow = window
        guard let root = window.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        let isFirst = top === root
        let alert = UIAlertController(title: "Memory Leak Detected", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            if isFirst { self?.alertWindow?.isHidden = true; self?.alertWindow = nil }
        })
        window.isHidden = false
        isPresentingAlert = true
        let generation = self.generation
        top.present(alert, animated: true) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.isPresentingAlert = false
            self.presentNext()
        }
    }

    /// Puts the detector back as a new process would have it, for a test: nothing reported, nothing
    /// waiting, no alert on screen, and no one listening.
    func resetForTesting() {
        generation += 1
        reports = []
        checkDidFinish = nil
        alertsDidSettle = nil
        pending = [:]
        queuedMessages = []
        isPresentingAlert = false
        Self.showsAlert = true
        if let window = alertWindow {
            window.rootViewController?.presentedViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        alertWindow = nil
    }

    /// The alerts on screen, the one under the others first. For a test.
    var alertsOnScreen: [UIAlertController] {
        var chain: [UIAlertController] = []
        var top = alertWindow?.rootViewController?.presentedViewController
        while let current = top {
            if let alert = current as? UIAlertController { chain.append(alert) }
            top = current.presentedViewController
        }
        return chain
    }
    #endif
}

// MARK: - Tracking from a coordinator

extension Coordinatable {
    /// Checks, in DEBUG, that this coordinator is gone two seconds from now. For a coordinator that has just
    /// been closed; Stinsen does this itself wherever it lets one go.
    @MainActor
    func trackForMemoryLeak(reason: String = "closed", parent: AnyObject? = nil, route: String = "unknown") {
        #if DEBUG
        CoordinatorMemoryLeakDetector.shared.trackClosed(self, reason: reason, parent: parent, route: route)
        #endif
    }
}
