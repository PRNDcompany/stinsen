import Foundation
import UIKit

/// Debug-only memory leak detector for coordinators
@MainActor
final class CoordinatorMemoryLeakDetector {
    static let shared = CoordinatorMemoryLeakDetector()
    
    private init() {}

    #if DEBUG
    /// The window the alerts are shown in, kept so that several leaks stack in it. It is not the key window.
    private var alertWindow: UIWindow?
    #endif
    
    /// Track a coordinator that should be deallocated soon
    func trackCoordinator<T: Coordinatable>(_ coordinator: T, file: String, line: Int, function: String) {
        #if DEBUG
        let coordinatorType = String(describing: type(of: coordinator))
        
        // Check after a delay to see if it was deallocated (the coordinator is captured weakly)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self, weak coordinator] in
            if coordinator != nil {
                self?.showMemoryLeakAlert(
                    coordinatorType: coordinatorType,
                    file: file,
                    line: line,
                    function: function
                )
            }
        }
        #endif
    }
    
    private func showMemoryLeakAlert(coordinatorType: String, file: String, line: Int, function: String) {
        #if DEBUG
        let fileName = (file as NSString).lastPathComponent
        let message = """
        ⚠️ Memory Leak Detected!
        
        Coordinator: \(coordinatorType)
        Location: \(fileName):\(line)
        Function: \(function)
        
        This coordinator was popped but is still in memory after 2 seconds.
        Check for retain cycles or strong references.
        """
        
        // Show alert on iOS, in a window of its own: it is not part of the app's presentation chain.
        DispatchQueue.main.async {
            self.present(message: message)
        }
        #endif
    }

    #if DEBUG
    private func present(message: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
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
        top.present(alert, animated: true)
    }
    #endif
}

// Extension to make tracking easier
extension Coordinatable {
    /// Call this when a coordinator is being dismissed/popped to track potential memory leaks
    @MainActor
    func trackForMemoryLeak(file: String = #file, line: Int = #line, function: String = #function) {
        #if DEBUG
        CoordinatorMemoryLeakDetector.shared.trackCoordinator(self, file: file, line: line, function: function)
        #endif
    }
}
