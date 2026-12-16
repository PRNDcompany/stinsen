//
//  ChainDismissHopTests.swift
//  StinsenHostedTests
//
//  U1-D-dismissB, (b). Pure UIKit, no Stinsen. The one measurement the outside-dismiss design
//  (advice/r62-u1-dismiss-signal.md, section 5) still lacks: in a CHAIN (L2 presented over L1,
//  both over `base`), is each level already detached when a `DispatchQueue.main.async` hop
//  taken from inside its transition coordinator's completion runs?
//
//  The design reports a dismissal from that hop only `if !viewController.isAttachedToHierarchy`.
//  The earlier experiment (`DismissSignalExperiments`, scenarios C1/C2) saw L1 still attached AT
//  completion (att=1) and never measured the hop. If this test's assertion breaks, that is the
//  result: the "still attached, so fall back to the next operation" path of condition 2 is the
//  one that runs.
//
//  The rig is the experiment's, reduced to what the question needs: the same probe stand-in (a
//  child VC with a hidden view, attached before the present like `ScreenProbe`), the same
//  `PrndHostingController` stand-in (drops every descendant VC in `viewDidDisappear` of a screen
//  being dismissed), the same `isAttachedToHierarchy` formula (`Sources/Core/ScreenChain.swift`),
//  the same dismiss from `base`. What is new is where the hook hangs: the probe's
//  `viewWillDisappear` registers on `host.transitionCoordinator`, and the hop is taken inside
//  that completion, as the design's code sketch does.
//
//  Each reading is printed as `CHAIN_HOP|<scenario>|<level>|...` and the whole run is attached
//  to the test as an XCTAttachment.
//

import XCTest
import SwiftUI
import UIKit

// MARK: - Recorder

@MainActor
private final class ChainRec {
    let scenario: String
    var armed = false
    var t0: CFTimeInterval = 0

    struct Reading {
        let attAtCompletion: Bool
        let attAtHop: Bool
        let tCompletion: Double
        let tHop: Double
    }

    private(set) var lines: [String] = []
    /// Level ("L1", "L2") to what its hop saw. A level with no entry never reached a hop.
    private(set) var readings: [String: Reading] = [:]

    init(_ scenario: String) { self.scenario = scenario }

    /// The formula of `UIViewController.isAttachedToHierarchy` in `Sources/Core/ScreenChain.swift`.
    static func attached(_ vc: UIViewController) -> Bool {
        vc.isBeingPresented
            || vc.presentingViewController != nil
            || vc.presentedViewController != nil
            || vc.parent != nil
            || vc.navigationController != nil
            || vc.tabBarController != nil
            || vc.splitViewController != nil
            || vc.viewIfLoaded?.window != nil
    }

    private func state(_ vc: UIViewController) -> String {
        "dis=\(vc.isBeingDismissed ? 1 : 0) pres=\(vc.presentingViewController != nil ? 1 : 0) "
            + "prsd=\(vc.presentedViewController != nil ? 1 : 0) par=\(vc.parent != nil ? 1 : 0) "
            + "win=\(vc.viewIfLoaded?.window != nil ? 1 : 0) att=\(Self.attached(vc) ? 1 : 0)"
    }

    func now() -> Double { CACurrentMediaTime() - t0 }

    func emit(_ level: String, _ signal: String, _ vc: UIViewController) {
        guard armed else { return }
        let line = String(format: "CHAIN_HOP|%@|%@|t=%.3f|%@|%@", scenario, level, now(), signal, state(vc))
        lines.append(line)
        print(line)
    }

    func note(_ text: String) {
        let line = "CHAIN_HOP|\(scenario)|\(text)"
        lines.append(line)
        print(line)
    }

    /// Called after a level's reading is recorded, so a test can end its wait on the hop itself.
    var onReading: (() -> Void)?

    func record(_ level: String, _ reading: Reading) {
        readings[level] = reading
        onReading?()
    }
}

// MARK: - Probe stand-in

/// A child VC with a hidden view, attached to the host before it is presented, like
/// `ScreenProbe`. On `viewWillDisappear` of a host that is being dismissed it hangs the hook the
/// design describes: completion of the host's transition coordinator, then one main-queue hop.
@MainActor
private final class ChainProbe: UIViewController {
    let level: String
    let rec: ChainRec

    init(level: String, rec: ChainRec) {
        self.level = level
        self.rec = rec
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let v = UIView(frame: .zero)
        v.isHidden = true
        v.isUserInteractionEnabled = false
        view = v
    }

    /// The same attach order as `ScreenProbe.attach`.
    func attach(to host: UIViewController) {
        host.addChild(self)
        host.view.addSubview(view)
        didMove(toParent: host)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard rec.armed, let host = parent else { return }
        rec.emit(level, "probe.willDisappear", host)
        guard host.isBeingDismissed else { return }
        guard let coordinator = host.transitionCoordinator else {
            rec.emit(level, "noTransitionCoordinator", host)
            return
        }
        let level = self.level
        let rec = self.rec
        coordinator.animate(alongsideTransition: nil) { [weak host] context in
            guard let host else {
                rec.note("\(level)|hostGoneAtCompletion")
                return
            }
            let attAtCompletion = ChainRec.attached(host)
            let tCompletion = rec.now()
            rec.emit(level, "tcCompletion(cancelled=\(context.isCancelled))", host)
            guard !context.isCancelled else { return }
            // The hop holds the host strongly for the one turn it takes, as the design says to.
            DispatchQueue.main.async {
                rec.emit(level, "hop", host)
                rec.record(level, .init(attAtCompletion: attAtCompletion,
                                        attAtHop: ChainRec.attached(host),
                                        tCompletion: tCompletion,
                                        tHop: rec.now()))
            }
        }
    }
}

// MARK: - PrndHostingController stand-in

/// What `PrndHostingController` does: on `viewDidDisappear` of a screen being dismissed (or moved
/// off its parent) it takes every descendant view controller out. UIKit forwards that callback
/// to a child only after this override returns, so the probe is gone before it can hear it.
private final class PrndLikeHost: UIHostingController<Color> {

    init() { super.init(rootView: Color.teal) }
    @MainActor @preconcurrency required dynamic init?(coder aDecoder: NSCoder) { fatalError() }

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

// MARK: - Tests

@MainActor
final class ChainDismissHopTests: XCTestCase {

    private var windows: [UIWindow] = []

    override func tearDown() {
        windows.forEach { $0.isHidden = true }
        windows = []
        super.tearDown()
    }

    func testChainHop_fullScreen_dismissFromBottom_bothLevelsDetachedAtHop() {
        run("chain-fullScreen", .fullScreen)
    }

    func testChainHop_pageSheet_dismissFromBottom_bothLevelsDetachedAtHop() {
        run("chain-pageSheet", .pageSheet)
    }

    // MARK: Rig

    private func run(_ name: String, _ style: UIModalPresentationStyle) {
        let rec = ChainRec(name)
        let window = AppHostWindow.make()
        windows.append(window)
        let base = UIViewController()
        base.view.backgroundColor = .systemBackground
        let navigation = UINavigationController(rootViewController: base)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()
        Await.awaitObserved("\(name) base reached a window", timeout: 3) { base.viewIfLoaded?.window != nil }

        var hosts: [UIViewController] = []
        var probes: [ChainProbe] = []
        var presenter: UIViewController = base

        for level in 1...2 {
            let label = "L\(level)"
            let host = PrndLikeHost()
            host.modalPresentationStyle = style

            // Attach in the order Stinsen does: observer first, then present.
            host.loadViewIfNeeded()
            let probe = ChainProbe(level: label, rec: rec)
            probe.attach(to: host)

            // The present's own completion is the end of its transition.
            Await.awaitCallback("\(name) \(label) finished presenting", timeout: 4) { fulfill in
                presenter.present(host, animated: true) { fulfill() }
            }
            XCTAssertNotNil(host.viewIfLoaded?.window, "\(name) \(label) never reached a window")

            hosts.append(host)
            probes.append(probe)
            presenter = host
        }

        // Arm and dismiss from the bottom: both levels go in one transition.
        rec.armed = true
        rec.t0 = CACurrentMediaTime()
        // The reading of a level is taken on its hop, so the hop of both levels ends the wait.
        Await.awaitCallback("\(name) both levels reached their hop", timeout: 4) { fulfill in
            rec.onReading = { if rec.readings.count == 2 { fulfill() } }
            base.dismiss(animated: true) { [weak top = hosts.last] in
                if let top { rec.emit("both", "dismissCompletion", top) }
            }
        }

        for (index, host) in hosts.enumerated() {
            rec.emit("L\(index + 1)", "settled", host)
        }

        let attachment = XCTAttachment(string: rec.lines.joined(separator: "\n"))
        attachment.name = "CHAIN_HOP \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)

        // The assertion is the record of an observation, not a requirement on UIKit: if it
        // breaks, a level was still attached when its hop ran.
        for level in ["L1", "L2"] {
            guard let reading = rec.readings[level] else {
                XCTFail("\(name) \(level): no hop was reached (no transition coordinator, or its completion never ran). See the CHAIN_HOP lines.")
                continue
            }
            print(String(format: "CHAIN_HOP|%@|%@|SUMMARY|attAtCompletion=%d attAtHop=%d tCompletion=%.3f tHop=%.3f",
                         name, level, reading.attAtCompletion ? 1 : 0, reading.attAtHop ? 1 : 0,
                         reading.tCompletion, reading.tHop))
            XCTAssertFalse(reading.attAtHop,
                           "\(name) \(level): STILL ATTACHED at the hop (attAtCompletion=\(reading.attAtCompletion)). The design's 'still attached, fall back to the next operation' path of condition 2 would run here.")
        }

        withExtendedLifetime((probes, hosts)) {}
    }
}
