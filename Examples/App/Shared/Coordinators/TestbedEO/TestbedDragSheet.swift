import SwiftUI
import UIKit
import Stinsen

/// A sheet the UI tests drag by hand, and what it says about being dragged.
///
/// It exists for one question: when a screen is closed from *outside* the coordinator — here
/// by the user pulling a sheet down — what does the app see, and what does the coordinator's
/// `onDismiss` do? Two things have to be readable from a UI test, so both are
/// accessibility labels on `DragSheetReportView`:
///
/// - `onDismiss=N`: how many times the route's `onDismiss` ran.
/// - the trail: what the sheet's probe saw, in order. `willDisappear(dis= tc= ...)` is
///   what a drag *start* produces, and `tc(cancelled=)` is how its transition ended.
///
/// The report lives on the scenarios screen and not on the sheet: the sheet is gone after a
/// dismissal, and `onDismiss` is exactly what has to be read afterwards.
@MainActor
final class DragSheetReport: ObservableObject {
    static let shared = DragSheetReport()

    @Published private(set) var onDismissCount = 0
    @Published private(set) var trail: [String] = []

    func countDismiss() { onDismissCount += 1 }
    func note(_ event: String) { trail.append(event) }
}

struct DragSheetReportView: View {
    @ObservedObject private var report = DragSheetReport.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("onDismiss=\(report.onDismissCount)")
                .accessibilityIdentifier("DragSheetOnDismissCount")
            Text(report.trail.isEmpty ? "none" : report.trail.joined(separator: " | "))
                .accessibilityIdentifier("DragSheetTrail")
        }
    }
}

extension TestbedEnvironmentObjectCoordinator {

    /// A custom presentation (`kind: .custom`, so nothing about it is built in) that puts the
    /// screen up as a `pageSheet`, the way an app's own presentation would.
    static let dragSheet = AnyPresentationType(
        make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
        present: { parent, viewController in
            viewController.modalPresentationStyle = .pageSheet
            parent.present(viewController, animated: true)
        }
    )

    /// Routes to a `DragSheetViewController`. `dismissible: false` is a sheet that cannot be
    /// dragged away (`isModalInPresentation`), which is what the revolt lib's `.strong`
    /// bottom sheet is.
    @MainActor
    func showDragSheet(dismissible: Bool) {
        route(Self.dragSheet,
              to: DragSheetViewController(dismissible: dismissible),
              onDismiss: { DragSheetReport.shared.countDismiss() })
    }
}

/// A screen that behaves like the revolt lib's `PrndHostingController` where it matters here:
/// in `viewDidDisappear` of a screen being dismissed it takes every descendant view controller
/// out. UIKit forwards `viewDidDisappear` to a child only after this override returns, so the
/// probe Stinsen hangs on the screen is gone before it can hear the screen was closed.
final class DragSheetViewController: UIViewController {

    init(dismissible: Bool) {
        super.init(nibName: nil, bundle: nil)
        isModalInPresentation = !dismissible
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let label = UILabel()
        label.text = isModalInPresentation ? "Drag sheet (not dismissible)" : "Drag sheet"
        label.accessibilityIdentifier = "DragSheetScreen"
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 40),
        ])

        // A child with a hidden view, attached before the present, like `ScreenProbe`: it
        // watches from where Stinsen's probe watches.
        let observer = DragSheetObserver()
        addChild(observer)
        view.addSubview(observer.view)
        observer.didMove(toParent: self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || isBeingDismissed {
            recursiveChildren.forEach {
                $0.view.removeFromSuperview()
                $0.removeFromParent()
            }
        }
    }

    private var recursiveChildren: [UIViewController] {
        func flat(_ vc: UIViewController) -> [UIViewController] { vc.children + vc.children.flatMap(flat) }
        return flat(self)
    }
}

/// Reports what the sheet's host looks like at the moment a disappearance begins, and how the
/// transition that follows ends. Those are the two facts an outside-dismiss detector reads.
private final class DragSheetObserver: UIViewController {

    override func loadView() {
        let v = UIView(frame: .zero)
        v.isHidden = true
        v.isUserInteractionEnabled = false
        view = v
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard let host = parent else { return }
        let coordinator = host.transitionCoordinator
        DragSheetReport.shared.note(
            "willDisappear(dis=\(host.isBeingDismissed ? 1 : 0) tc=\(coordinator != nil ? 1 : 0) "
                + "interactive=\(coordinator?.isInteractive == true ? 1 : 0))"
        )
        coordinator?.animate(alongsideTransition: nil) { context in
            DragSheetReport.shared.note("tc(cancelled=\(context.isCancelled ? 1 : 0))")
        }
    }
}

/// Records only weak references so the UI test can inspect the coordinator after a real pull.
@MainActor
final class ParentlessDragReport {
    static let shared = ParentlessDragReport()

    weak var coordinator: AnyObject?
    weak var screen: UIViewController?

    func showSheet() {
        guard let presenter = TestbedEnvironmentObjectScreen.topmostViewController() else { return }
        let coordinator = ParentlessDragCoordinator()
        let screen = UIHostingController(rootView: coordinator.view())
        screen.modalPresentationStyle = .pageSheet
        self.coordinator = coordinator
        self.screen = screen
        presenter.present(screen, animated: true)
    }
}

struct ParentlessDragReportView: View {
    @State private var status = "unsampled"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Sample parentless release") {
                let report = ParentlessDragReport.shared
                status = "screenReleased=\(report.screen == nil) coordinatorReleased=\(report.coordinator == nil)"
            }
            .accessibilityIdentifier("SampleParentlessDragRelease")

            Text(status).accessibilityIdentifier("ParentlessDragRelease")
        }
    }
}

@MainActor
private final class ParentlessDragCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<ParentlessDragCoordinator>(initial: \.main)
    @Root var main = makeMain

    func makeMain() -> some View {
        Text("Parentless drag sheet")
            .accessibilityIdentifier("ParentlessDragSheetScreen")
    }
}
