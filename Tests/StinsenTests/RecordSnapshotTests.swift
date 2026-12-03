import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
final class RecordSnapshotTests: XCTestCase {
    func testCoveredRootKeepsNavigationContainerWindow() {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.route(to: \.a, "A")
        settle(fixture, coordinator: coordinator, count: 2)
        print("RESTORE_GATE baseWindow=\(fixture.base.viewIfLoaded?.window != nil) navWindow=\(fixture.base.navigationController?.viewIfLoaded?.window != nil)")
        XCTAssertNil(fixture.base.viewIfLoaded?.window)
        XCTAssertNotNil(fixture.base.navigationController?.viewIfLoaded?.window)
    }

    func testAsyncSourcePushWaitsForArrival() async {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.route(to: \.a, "A")
        await waitForArrival(coordinator)
        XCTAssertFalse(coordinator.host.hasActiveTransition)
        coordinator.route(to: \.b, "B")
        await waitForArrival(coordinator)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(coordinator.recordSnapshot().steps.map(\.identifier),
                       ["SnapshotCoordinator.a", "SnapshotCoordinator.b"])
    }

    func testCurrentUIKitLineAndUnrecordedBoundary() throws {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.route(to: \.a, "A")
        settle(fixture, coordinator: coordinator, count: 2)
        coordinator.route(to: \.b, "B")
        settle(fixture, coordinator: coordinator, count: 3)
        coordinator.route(to: \.unrecorded, "C")
        settle(fixture, coordinator: coordinator, count: 4)
        coordinator.route(to: \.d, "D")
        settle(fixture, coordinator: coordinator, count: 5)

        XCTAssertEqual(coordinator.recordSnapshot().steps.map(\.identifier),
                       ["SnapshotCoordinator.a", "SnapshotCoordinator.b"])

        fixture.navigation.popViewController(animated: false)
        fixture.navigation.popViewController(animated: false)
        fixture.settle(until: { fixture.navigation.viewControllers.count == 3 })
        coordinator.route(to: \.d, "D")
        settle(fixture, coordinator: coordinator, count: 4)
        XCTAssertEqual(coordinator.recordSnapshot().steps.map(\.identifier),
                       ["SnapshotCoordinator.a", "SnapshotCoordinator.b", "SnapshotCoordinator.d"])
    }

    func testGrandchildAppearsOnceInSnapshot() throws {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let childBox = coordinator.route(to: \.child, "child")
        settle(fixture, coordinator: coordinator, count: 2)
        let child = try XCTUnwrap(childBox.unwrap(SnapshotChildCoordinator.self))
        let grandchildBox = child.route(to: \.grandchild, "grandchild")
        settle(fixture, coordinator: child, count: 3)
        let grandchild = try XCTUnwrap(grandchildBox.unwrap(SnapshotGrandchildCoordinator.self))
        grandchild.route(to: \.leaf, "leaf")
        settle(fixture, coordinator: grandchild, count: 4)

        let snapshot = coordinator.recordSnapshot()
        XCTAssertEqual(snapshot.steps.map(\.identifier), ["SnapshotCoordinator.child"])
        guard snapshot.steps.count == 1 else { return }
        XCTAssertEqual(snapshot.steps[0].children.map(\.identifier), ["SnapshotChildCoordinator.grandchild"])
        guard snapshot.steps[0].children.count == 1 else { return }
        XCTAssertEqual(snapshot.steps[0].children[0].children.map(\.identifier),
                       ["SnapshotGrandchildCoordinator.leaf"])
    }

    func testVoidAndImperativeRoutesEndSnapshot() {
        let voidCoordinator = SnapshotCoordinator()
        let voidFixture = HostFixture(coordinator: voidCoordinator)
        voidCoordinator.route(to: \.a, "A")
        settle(voidFixture, coordinator: voidCoordinator, count: 2)
        voidCoordinator.route(to: \.withoutInput)
        settle(voidFixture, coordinator: voidCoordinator, count: 3)
        voidCoordinator.route(to: \.d, "D")
        settle(voidFixture, coordinator: voidCoordinator, count: 4)
        XCTAssertEqual(voidCoordinator.recordSnapshot().steps.map(\.identifier), ["SnapshotCoordinator.a"])

        let imperativeCoordinator = SnapshotCoordinator()
        let imperativeFixture = HostFixture(coordinator: imperativeCoordinator)
        imperativeCoordinator.route(to: \.a, "A")
        settle(imperativeFixture, coordinator: imperativeCoordinator, count: 2)
        imperativeCoordinator.route(.push, to: Text("imperative"), id: "imperative")
        settle(imperativeFixture, coordinator: imperativeCoordinator, count: 3)
        imperativeCoordinator.route(to: \.d, "D")
        settle(imperativeFixture, coordinator: imperativeCoordinator, count: 4)
        XCTAssertEqual(imperativeCoordinator.recordSnapshot().steps.map(\.identifier),
                       ["SnapshotCoordinator.a"])

        let externalCoordinator = SnapshotCoordinator()
        let externalFixture = HostFixture(coordinator: externalCoordinator)
        externalCoordinator.route(to: \.a, "A")
        settle(externalFixture, coordinator: externalCoordinator, count: 2)
        externalFixture.navigation.pushViewController(UIViewController(), animated: false)
        externalFixture.settle(until: { externalFixture.navigation.viewControllers.count == 3 })
        XCTAssertEqual(externalCoordinator.recordSnapshot().steps.map(\.identifier),
                       ["SnapshotCoordinator.a"])
    }

    func testUnrecordedChildEndsParentLine() throws {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let childBox = coordinator.route(to: \.child, "child")
        settle(fixture, coordinator: coordinator, count: 2)
        let child = try XCTUnwrap(childBox.unwrap(SnapshotChildCoordinator.self))
        child.route(to: \.unrecorded, "unrecorded")
        settle(fixture, coordinator: child, count: 3)
        coordinator.route(to: \.d, "after child")
        settle(fixture, coordinator: coordinator, count: 4)

        let snapshot = coordinator.recordSnapshot()
        XCTAssertEqual(snapshot.steps.map(\.identifier), ["SnapshotCoordinator.child"])
        XCTAssertEqual(snapshot.steps.first?.children.count, 0)
    }

    func testRestoresCodableInputAndStopsAtMissingIDOrBadInput() async throws {
        let source = SnapshotCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.route(to: \.a, "saved input")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 2)
        source.route(to: \.b, "second")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 3)
        let snapshot = source.recordSnapshot()
        XCTAssertEqual(snapshot.steps.count, 2)
        guard snapshot.steps.count == 2 else { return }

        let restored = SnapshotCoordinator()
        let restoredFixture = HostFixture(coordinator: restored)
        let restoredCount = await restored.restoreRecordSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(restoredCount, 2)
        XCTAssertEqual(restoredFixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(restored.received, ["saved input", "second"])
        XCTAssertTrue(restored.stack.isInStack(\SnapshotCoordinator.b))
        XCTAssertEqual(restored.stack.currentRouteKey, .declared(\SnapshotCoordinator.b))

        let missing = RecordSnapshot(steps: [snapshot.steps[0],
            .init(identifier: "SnapshotCoordinator.renamed", input: snapshot.steps[1].input)])
        let partial = SnapshotCoordinator()
        let partialFixture = HostFixture(coordinator: partial)
        let partialCount = await partial.restoreRecordSnapshot(from: try JSONEncoder().encode(missing))
        XCTAssertEqual(partialCount, 1)
        XCTAssertEqual(partialFixture.navigation.viewControllers.count, 2)

        let bad = RecordSnapshot(steps: [snapshot.steps[0],
            .init(identifier: snapshot.steps[1].identifier, input: Data("wrong".utf8))])
        let decoded = SnapshotCoordinator()
        let decodedFixture = HostFixture(coordinator: decoded)
        let decodedCount = await decoded.restoreRecordSnapshot(from: try JSONEncoder().encode(bad))
        XCTAssertEqual(decodedCount, 1)
        XCTAssertEqual(decodedFixture.navigation.viewControllers.count, 2)
    }

    func testRejectsVersionAndMalformedPayloadBeforeOpening() async throws {
        let entry = RecordSnapshot.Step(identifier: "SnapshotCoordinator.a",
                                        input: try JSONEncoder().encode("A"))
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let wrongVersionCount = await coordinator.restoreRecordSnapshot(from: try JSONEncoder().encode(RecordSnapshot(version: 99, steps: [entry])))
        let malformedCount = await coordinator.restoreRecordSnapshot(from: Data("{".utf8))
        XCTAssertEqual(wrongVersionCount, 0)
        XCTAssertEqual(malformedCount, 0)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1)
    }

    func testUnboundRestoreEndsWithoutLeavingPendingScreen() async throws {
        let coordinator = SnapshotCoordinator()
        coordinator.host.transitionTimeoutForTesting = 0.05
        let entry = RecordSnapshot.Step(identifier: "SnapshotCoordinator.a",
                                        input: try JSONEncoder().encode("A"))
        let count = await coordinator.restoreRecordSnapshot(from: try JSONEncoder().encode(RecordSnapshot(steps: [entry])))
        XCTAssertEqual(count, 0)
        XCTAssertTrue(coordinator.stack.value.isEmpty)
    }

    func testRestoreStartedBeforeWindowAttachResumesAfterAnchorAppears() async throws {
        let coordinator = SnapshotCoordinator()
        let snapshot = RecordSnapshot(steps: [
            .init(identifier: "SnapshotCoordinator.a", input: try JSONEncoder().encode("A")),
            .init(identifier: "SnapshotCoordinator.b", input: try JSONEncoder().encode("B"))
        ])
        let data = try JSONEncoder().encode(snapshot)
        let task = Task { await coordinator.restoreRecordSnapshot(from: data) }
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertTrue(coordinator.stack.value.isEmpty)

        let fixture = HostFixture(coordinator: coordinator)
        let count = await task.value
        XCTAssertEqual(count, 2)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(coordinator.received, ["A", "B"])
    }

    func testRestoresChildCoordinatorThroughErasure() async throws {
        let source = SnapshotCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        let erased = source.route(to: \.child, "flow")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 2)
        let child = try XCTUnwrap(erased.unwrap(SnapshotChildCoordinator.self))
        child.route(to: \.leaf, "leaf input")
        await waitForArrival(child)
        XCTAssertTrue(child.stack.value.first?.viewController?.isAttachedToHierarchy == true)
        let snapshot = source.recordSnapshot()
        XCTAssertEqual(snapshot.steps.map(\.identifier), ["SnapshotCoordinator.child"])
        XCTAssertEqual(snapshot.steps.first?.children.map(\.identifier), ["SnapshotChildCoordinator.leaf"])

        let restored = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRecordSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count, 2)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        let restoredChild = try XCTUnwrap(restored.stack.value.first?.childObject as? SnapshotChildCoordinator)
        XCTAssertEqual(restoredChild.received, ["leaf input"])
    }

    func testContextualAndLegacyPushesReplayAfterPriorArrival() async throws {
        let source = SnapshotTransitionCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.route(to: \.contextual, "first")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 2)
        source.route(to: \.legacy, "second")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 3)
        let snapshot = source.recordSnapshot()
        XCTAssertEqual(snapshot.steps.count, 2)

        SnapshotTransitionLog.events = []
        let restored = SnapshotTransitionCoordinator()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRecordSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count, 2)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(SnapshotTransitionLog.events, ["contextual:false:1", "legacy:2"])
        XCTAssertEqual(restored.factoryFlags, [true, true])
    }

    func testModalNavigationThenPushReplaysInOrder() async throws {
        let source = SnapshotModalCoordinator()
        let sourceFixture = SnapshotAppearingFixture(coordinator: source)
        await waitForAppearance(sourceFixture.base)
        XCTAssertTrue(sourceFixture.base.didArrive)
        source.route(to: \.modal, "sheet")
        await waitForArrival(source)
        let sourceModal = source.stack.value.first?.viewController as? SnapshotObservedNavigationController
        XCTAssertTrue(sourceModal?.didArrive == true)
        source.route(to: \.pushed, "detail")
        let sourceDeadline = Date().addingTimeInterval(3)
        while sourceModal?.viewControllers.count != 2 && Date() < sourceDeadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        await waitForArrival(source)
        let snapshot = source.recordSnapshot()
        XCTAssertEqual(sourceModal?.viewControllers.count, 2)
        XCTAssertEqual(snapshot.steps.map(\.identifier),
                       ["SnapshotModalCoordinator.modal", "SnapshotModalCoordinator.pushed"])
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 1)

        let restored = SnapshotModalCoordinator()
        let fixture = SnapshotAppearingFixture(coordinator: restored)
        await waitForAppearance(fixture.base)
        XCTAssertTrue(fixture.base.didArrive)
        let count = await restored.restoreRecordSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count, 2)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1)
        let modalNavigation = restored.stack.value.first?.viewController as? UINavigationController
        XCTAssertEqual(modalNavigation?.viewControllers.count, 2)
        XCTAssertEqual(restored.pushSawModalArrived, [true])
    }

    private func settle<T: NavigationCoordinatable>(_ fixture: HostFixture, coordinator: T, count: Int) {
        fixture.settle(until: { fixture.navigation.viewControllers.count == count &&
            !coordinator.host.hasActiveTransition &&
            fixture.navigation.transitionCoordinator == nil &&
            fixture.navigation.topViewController?.viewIfLoaded?.window != nil })
        XCTAssertEqual(fixture.navigation.viewControllers.count, count)
    }

    private func waitForArrival<T: NavigationCoordinatable>(_ coordinator: T) async {
        let deadline = Date().addingTimeInterval(3)
        while coordinator.host.hasActiveTransition && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func waitForAppearance(_ base: SnapshotAppearingViewController) async {
        let deadline = Date().addingTimeInterval(3)
        while !base.didArrive && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

@MainActor
private final class SnapshotCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<SnapshotCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var a = makeA
    @Route(.push) var b = makeB
    @Route(.push) var unrecorded = makeUnrecorded
    @Route(.push) var d = makeD
    @Route(.push) var child = makeChild
    @Route(.push) var withoutInput = makeWithoutInput
    var received: [String] = []
    var recordRoutes: [RecordRoute] {
        [RecordRoute(\SnapshotCoordinator.a), RecordRoute(\SnapshotCoordinator.b),
         RecordRoute(\SnapshotCoordinator.d), RecordRoute(\SnapshotCoordinator.child)]
    }
    func makeRoot() -> some View { Text("root") }
    func makeA(_ input: String) -> some View { received.append(input); return Text(input) }
    func makeB(_ input: String) -> some View { received.append(input); return Text(input) }
    func makeUnrecorded(_ input: String) -> some View { Text(input) }
    func makeD(_ input: String) -> some View { received.append(input); return Text(input) }
    func makeChild(_ input: String) -> SnapshotChildCoordinator { SnapshotChildCoordinator() }
    func makeWithoutInput() -> some View { Text("void") }
}

@MainActor
private final class SnapshotChildCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<SnapshotChildCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var leaf = makeLeaf
    @Route(.push) var grandchild = makeGrandchild
    @Route(.push) var unrecorded = makeUnrecorded
    var received: [String] = []
    var recordRoutes: [RecordRoute] {
        [RecordRoute(\SnapshotChildCoordinator.leaf),
         RecordRoute(\SnapshotChildCoordinator.grandchild)]
    }
    func makeRoot() -> some View { Text("child root") }
    func makeLeaf(_ input: String) -> some View { received.append(input); return Text(input) }
    func makeGrandchild(_ input: String) -> SnapshotGrandchildCoordinator {
        SnapshotGrandchildCoordinator()
    }
    func makeUnrecorded(_ input: String) -> some View { Text(input) }
}

@MainActor
private final class SnapshotGrandchildCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<SnapshotGrandchildCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var leaf = makeLeaf
    var recordRoutes: [RecordRoute] { [RecordRoute(\SnapshotGrandchildCoordinator.leaf)] }
    func makeRoot() -> some View { Text("grandchild root") }
    func makeLeaf(_ input: String) -> some View { Text(input) }
}

@MainActor
private enum SnapshotTransitionLog {
    static var events: [String] = []
    static var contextual: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in UIHostingController(rootView: content) },
            push: { navigation, screen, context in
                events.append("contextual:\(context.animated):\(navigation.viewControllers.count)")
                navigation.pushViewController(screen, animated: context.animated)
            },
            dismiss: { _ in }
        )
    }
    static var legacy: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in UIHostingController(rootView: content) },
            push: { navigation, screen in
                events.append("legacy:\(navigation.viewControllers.count)")
                navigation.pushViewController(screen, animated: true)
            },
            dismiss: { _ in }
        )
    }
}

@MainActor
private final class SnapshotTransitionCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<SnapshotTransitionCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(SnapshotTransitionLog.contextual) var contextual = makeContextual
    @Route(SnapshotTransitionLog.legacy) var legacy = makeLegacy
    var factoryFlags: [Bool] = []
    var recordRoutes: [RecordRoute] {
        [RecordRoute(\SnapshotTransitionCoordinator.contextual),
         RecordRoute(\SnapshotTransitionCoordinator.legacy)]
    }
    func makeRoot() -> some View { Text("root") }
    func makeContextual(_ input: String) -> some View {
        factoryFlags.append(isRestoring)
        return Text(input)
    }
    func makeLegacy(_ input: String) -> some View {
        factoryFlags.append(isRestoring)
        return Text(input)
    }
}

@MainActor
private enum SnapshotModalPresentation {
    static var navigation: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in
                SnapshotObservedNavigationController(rootViewController: UIHostingController(rootView: content))
            },
            present: { parent, navigation in
                parent.present(navigation, animated: true)
            },
            dismiss: { $0.dismiss(animated: false) },
            kind: .modal
        )
    }
}

@MainActor
private final class SnapshotObservedNavigationController: UINavigationController, ScreenLifecycleReporting {
    var didArrive = false
    let screenLifecycleReporter = ScreenLifecycleReporter()

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        screenLifecycleReporter.viewWillAppear(self, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        didArrive = true
        screenLifecycleReporter.viewDidAppear(self, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        screenLifecycleReporter.viewWillDisappear(self, animated: animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        screenLifecycleReporter.viewDidDisappear(self, animated: animated)
    }
}

@MainActor
private final class SnapshotAppearingViewController: UIViewController {
    var didArrive = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        didArrive = true
    }
}

@MainActor
private final class SnapshotAppearingFixture {
    let window: UIWindow
    let navigation: UINavigationController
    let base = SnapshotAppearingViewController()

    init<T: NavigationCoordinatable>(coordinator: T) {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        navigation = UINavigationController(rootViewController: base)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        base.loadViewIfNeeded()
        window.layoutIfNeeded()
        coordinator.host.bind(base: base)
        DeferredMisuseReportLifetime.register(coordinator.host)
        precondition(base.viewIfLoaded?.window != nil)
    }

    deinit {
        window.isHidden = true
    }
}

@MainActor
private final class SnapshotModalCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<SnapshotModalCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(SnapshotModalPresentation.navigation) var modal = makeModal
    @Route(.push) var pushed = makePushed
    var pushSawModalArrived: [Bool] = []
    var recordRoutes: [RecordRoute] {
        [RecordRoute(\SnapshotModalCoordinator.modal),
         RecordRoute(\SnapshotModalCoordinator.pushed)]
    }
    func makeRoot() -> some View { Text("root") }
    func makeModal(_ input: String) -> some View { Text(input) }
    func makePushed(_ input: String) -> some View {
        let modal = stack.value.first?.viewController as? SnapshotObservedNavigationController
        pushSawModalArrived.append(modal?.didArrive == true)
        return Text(input)
    }
}
