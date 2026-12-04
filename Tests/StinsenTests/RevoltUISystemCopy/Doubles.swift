//
//  Doubles.swift
//  StinsenTests / RevoltUISystemCopy
//
//  U1-C-a. Test doubles for the modules the copied RevoltUISystem presentations import
//  (PrndUILibrary, CoreDesignSystem, CoreUIUtil, AnimatorTransition, Hero). The copies
//  themselves are in this folder, `AnyPresentationType+*.swift`, and their presentation
//  closures are the originals.
//
//  Sources, all read-only:
//    revolt-ios                 0a915943f  (Layer/RevoltUISystem)
//    revolt-ios `lib` submodule 3ec32c552  (the pin; lib/PrndUISystem, lib/PreOpenSourceUIComponent, lib/CoreUIUtil)
//
//  Every section says which of the two it is:
//
//    [원본 그대로]  The original code, copied. Only what had to change to compile here is
//                  listed next to it (an import, an availability check, a design token).
//                  What it does to UIKit is what the app's does.
//    [대체]        A stand-in. It exists so the copies compile and run; what it does is
//                  not what the original does, and the section says which promise it
//                  therefore cannot be evidence for.
//
//  Nothing here is `@testable`: this file reaches Stinsen through its public API, as
//  RevoltUISystem does. The one Stinsen type used is `WeakMapTable`, which is public.
//

import SwiftUI
import UIKit
import Combine

import Stinsen

// MARK: - CoreUIUtil: eraseToAnyView
// [원본 그대로] lib/CoreUIUtil/Sources/CoreUIUtil/SwiftUI/View+AnyView.swift

extension View {
    func eraseToAnyView() -> AnyView {
        AnyView(self)
    }
}

// MARK: - PrndUILibrary: DismissMode
// [원본 그대로] lib/PrndUISystem/Sources/PrndUILibrary/SwiftUI/EnvironmentValues/DismissModeKey.swift

public struct DismissModeAction {
    let action: () -> Void

    public init(action: @escaping () -> Void) {
        self.action = action
    }

    @MainActor
    public func callAsFunction() {
        action()
    }
}

struct DismissModeKey: EnvironmentKey {
    static var defaultValue: DismissModeAction? = nil
}

extension EnvironmentValues {
    public var dismissMode: DismissModeAction {
        get {
            guard let dismiss = self[DismissModeKey.self] else {
                return DismissModeAction(action: { self.dismiss() })
            }
            return dismiss
        }
        set { self[DismissModeKey.self] = newValue }
    }

    public var ignoreDismissMode: Void {
        get { return }
        set { self[DismissModeKey.self] = nil }
    }
}

// MARK: - PrndUILibrary: NavigationContext
// [원본 그대로] lib/PrndUISystem/Sources/PrndUILibrary/SwiftUI/Navigation/NavigationContext.swift
//               lib/PrndUISystem/Sources/PrndUILibrary/SwiftUI/Navigation/NavigationContextModifier.swift

public protocol NavigationContext {
    func canGoBack() -> Bool
}

extension NavigationContext {
    public func canGoBack() -> Bool {
        false
    }
}

struct EmptyNavigationContext: NavigationContext {}

extension EnvironmentValues {
    @Entry public var navigationContext: NavigationContext = EmptyNavigationContext()
}

public struct NavigationContextModifier: ViewModifier {
    @State private var context = Context()
    private let controller: () -> UIViewController?

    public init(controller: @autoclosure @escaping () -> UIViewController?) {
        self.controller = controller
    }

    public func body(content: Self.Content) -> some View {
        content
            .environment(\.navigationContext, context)
            .onAppear(perform: setupNavigationIndex)
    }

    func setupNavigationIndex() {
        guard let controller = controller(),
              let navigationController = controller.navigationController else {
            return
        }
        context.navigationIndex = navigationController.viewControllers.firstIndex(of: controller)
    }
}

private struct Context: Equatable, NavigationContext {
    var navigationIndex: Int?
    func canGoBack() -> Bool {
        guard let navigationIndex else { return false }
        return navigationIndex > 0
    }
}

// MARK: - PrndUILibrary: PrndHostingController
// [원본 그대로] lib/PrndUISystem/Sources/PrndUILibrary/UIKit/ViewController/PrndHostingController/*.swift
//               lib/PrndUISystem/Sources/PrndUILibrary/SwiftUI/Controller/PRNDController.swift
//               lib/PrndUISystem/Sources/PrndUILibrary/SwiftUI/Controller/EnvironmentValues+PRNDController.swift
//
// What it does to a screen, and so to Stinsen: forwards appearance callbacks the ordinary
// way (so Stinsen's probe, a child view controller, hears it), and on `viewDidDisappear` of
// a screen that is moving from its parent or being dismissed it takes every descendant view
// controller out (`removeChildren`) — Stinsen's probe is one of them. The back-swipe hook
// (`onDidSwipeBackAction`) is only armed when screen content registers one through
// `PRNDController.onDidSwipeBack`, which nothing in these tests does, so the swipe path is
// code that is present and never entered: no evidence for a swipe either way.
//
// Changed to compile at an iOS 15 deployment target, nothing else: `scrollDismissesKeyboard`
// and the `setNeedsUpdateOfSupportedInterfaceOrientations` override are iOS 16 and are
// behind an availability check.

protocol PrndHostingDelegate: AnyObject {
    // iOS 16 availability added: the witness is `UIViewController`'s own, which is iOS 16.
    @available(iOS 16.0, *)
    func setNeedsUpdateOfSupportedInterfaceOrientations()
}

final class PRNDHostingContext: ObservableObject {
    typealias LifecycleState = PRNDController.LifecycleState
    weak var delegate: PrndHostingDelegate?
    weak var rootView: UIView?
    var supportedInterfaceOrientations: UIInterfaceOrientationMask = .portrait

    @Published var lifeCycleState: LifecycleState = .unowned

    var onDidSwipeBackAction: (() -> Void)?

}

public struct PRNDController: Sendable {
    public enum LifecycleState {
        case unowned
        case didAppear
        case willAppear
        case didDisappear
        case willDisappear
    }
    // NOTE: 초기에 항상 context 존재한다 weak 이기때문에 Optional이다
    weak var context: PRNDHostingContext?
    public var lifecycleState: LifecycleState

    init(context: PRNDHostingContext? = nil) {
        self.context = context
        lifecycleState = context?.lifeCycleState ?? .unowned
    }

    public var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        context?.supportedInterfaceOrientations ?? .portrait
    }

    public func updateSupportedInterfaceOrientations(orientation: UIInterfaceOrientationMask) {
        context?.supportedInterfaceOrientations = orientation
        if #available(iOS 16.0, *) {
            context?.delegate?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }

    func backgroundColor(_ color: Color) {
        context?.rootView?.backgroundColor = UIColor(color)
    }

    func onDidSwipeBack(_ action: @escaping () -> Void) {
        context?.onDidSwipeBackAction = action
    }

    public var orientation: UIDeviceOrientation {
        UIDevice.current.safeOrientation
    }
}

private extension UIDevice {
    var safeOrientation: UIDeviceOrientation {
        let orientation = orientation
        switch orientation {
        case .unknown:
            return interfaceOrientation
        default:
            return orientation
        }
    }

    var interfaceOrientation: UIDeviceOrientation {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene else {
            return .unknown
        }

        switch windowScene.interfaceOrientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return .unknown
        }
    }
}

extension EnvironmentValues {
    @Entry public var controller = PRNDController()
}

open class PrndHostingController<Content: View>: UIHostingController<ModifiedContent<Content, PrndHostingModifier>>, PrndHostingDelegate {

    private let context: PRNDHostingContext
    private var isSwipeBackCommitted = false

    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        context.supportedInterfaceOrientations
    }

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        context.lifeCycleState = .willAppear
    }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        context.lifeCycleState = .didAppear
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        context.lifeCycleState = .willDisappear

        guard let onDidSwipeBackAction = context.onDidSwipeBackAction else { return
        }

        guard isMovingFromParent,
              let coordinator = transitionCoordinator,
              coordinator.isInteractive else { return }

        coordinator.notifyWhenInteractionChanges { [weak self] context in
            self?.isSwipeBackCommitted = !context.isCancelled
        }
    }

    open override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        context.lifeCycleState = .didDisappear

        if isMovingFromParent || isBeingDismissed {
            removeChildren()
        }

        if isSwipeBackCommitted {
            context.onDidSwipeBackAction?()
            isSwipeBackCommitted = false
        }
    }

    public init(rootView: Content) {
        let context = PRNDHostingContext()
        self.context = context
        super.init(rootView: rootView.modifier(PrndHostingModifier(context: context)))
        context.delegate = self
        context.rootView = view
    }

    @MainActor @preconcurrency required dynamic public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open override func viewDidLoad() {
        super.viewDidLoad()

        // NOTE: iOS 26에서 과한 cornerRaidus 제거 (BottomSheet 에서 사용하는 radius값 적용 12)
        // TODO: HDI-14574: [라이브러리] [xcode 26] preferredCornerRadius 처리 수정
        // adjustPreferredCornerRadius()
    }

    // iOS 16 (the original has no availability check; its deployment target is higher).
    @available(iOS 16.0, *)
    open override func setNeedsUpdateOfSupportedInterfaceOrientations() {
        super.setNeedsUpdateOfSupportedInterfaceOrientations()
        context.objectWillChange.send()
    }

    func adjustPreferredCornerRadius() {
        switch modalPresentationStyle {
        case .formSheet, .pageSheet:
            sheetPresentationController?.preferredCornerRadius = 12
        default: return
        }
    }

    /// pop / dismiss 시 하위 VC 계층을 명시적으로 정리한다.
    private func removeChildren() {
        recursiveChildren.forEach {
            $0.view.removeFromSuperview()
            $0.removeFromParent()
        }
    }
}

private extension UIViewController {
    /// self 제외, 모든 하위 VC를 깊이우선으로 평탄화
    var recursiveChildren: [UIViewController] {
        children + children.flatMap { $0.recursiveChildren }
    }
}

public struct PrndHostingModifier: ViewModifier {

    @ObservedObject private var context: PRNDHostingContext

    init(context: PRNDHostingContext) {
        self.context = context
    }

    // iOS 16 availability branch added; the original is the single chain without it.
    @ViewBuilder
    public func body(content: Self.Content) -> some View {
        let base = content.environment(\.controller, PRNDController(context: context))
        if #available(iOS 16.0, *) {
            base.scrollDismissesKeyboard(.immediately)
        } else {
            base
        }
    }
}

// MARK: - RevoltUILibrary: the navigation helpers the push closures call
// [원본 그대로] Layer/RevoltUISystem/Sources/RevoltUILibrary/UIKit/Extensions/UINavigationController+Extensions.swift
//
// `getNearestNavigationController()` is the search the push closures do for themselves —
// the one this branch's `AnyPresentationType(make:push:dismiss:)` is meant to take off
// them. It is kept verbatim because the copied `push()` and `heroPush()` still call it:
// that is what `testPushStillSearchesForItsNavigationController_CurrentBehavior_revoltCopy`
// pins.
//
// [U1-C-b] The one change: each call is counted in `NearestNavigationSearchCount`, so a
// test can say "nothing searched" (the new-contract copy) or "searched once" (the old one).
// The search itself is the original, unchanged.

@MainActor
enum NearestNavigationSearchCount {
    static var calls = 0
}

extension UIViewController {
    func getNearestNavigationController() -> UINavigationController? {
        NearestNavigationSearchCount.calls += 1

        if let navigationController {
            return navigationController
        }

        if let navigationController = self as? UINavigationController {
            return navigationController
        }

        let viewController = children
            .first { $0 is UINavigationController || $0.navigationController != nil }

        return viewController as? UINavigationController ?? viewController?.navigationController
    }
}

extension UINavigationController {
    func previousViewController(of viewController: UIViewController) -> UIViewController? {
        guard let index = viewControllers.firstIndex(of: viewController), viewControllers.count > index else {
            return nil
        }
        let previousIndex = max(0, index - 1)
        return viewControllers[previousIndex]
    }
}

// MARK: - RevoltUILibrary: popup modal
// [원본 그대로] Layer/RevoltUISystem/Sources/RevoltUILibrary/ViewController/Modal/ModalHostingController.swift
//               Layer/RevoltUISystem/Sources/RevoltUILibrary/ViewController/Modal/PresentrController.swift
//
// The popup is a `.custom` presentation: `ModalHostingController` is its own
// `transitioningDelegate` and hands UIKit a `PresentrController` (a plain
// `UIPresentationController`). One change, a colour: the original asks the design system
// for `.asset(.materialDimmer)`; here it is a fixed dimmer, which is only the paint of
// the backdrop. The programmatic dismiss, `dismissMode` and the `viewDidDisappear` hook are
// the original.

public protocol ModalHostingControllerDelegate: AnyObject {
    var onDismissHandler: (() -> Void)? { get }
}

public final class ModalHostingController: UIHostingController<AnyView>,
                                     UIViewControllerTransitioningDelegate,
                                     ModalHostingControllerDelegate {
    public var onDismissHandler: (() -> Void)?
    public let onDisappeared: (() -> Void)?

    public init<Root: View>(
        rootView: Root,
        alignment: Alignment = .center,
        allowsTapToDismiss: Bool = false,
        onDisappeared: (() -> Void)? = nil,
        dismissMode: (() -> Void)? = nil
    ) {
        self.onDisappeared = onDisappeared

        weak var viewController: UIViewController?

        let dismissHandler = {
            guard let dismissMode = dismissMode else {
                viewController?.dismiss(animated: true)
                return
            }
            dismissMode()
        }

        let content = ZStack(alignment: alignment) {
            Color.black.opacity(0.001).onTapGesture {
                guard allowsTapToDismiss else { return }
                dismissHandler()
            }

            rootView.environment(\.dismissMode, DismissModeAction(action: dismissHandler))
        }

        super.init(rootView: content.eraseToAnyView())
        viewController = self
        setup()
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        if isBeingDismissed || isMovingFromParent {
            onDisappeared?()
        }
    }

    public override init(rootView: AnyView) {
        onDisappeared = nil

        weak var viewController: UIViewController?
        let dismissAction = DismissModeAction(action: { viewController?.dismiss(animated: true) })

        super.init(rootView: rootView
            .environment(\.dismissMode, dismissAction)
            .eraseToAnyView()
        )
        viewController = self
        setup()
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func presentationController(forPresented presented: UIViewController, presenting: UIViewController?, source: UIViewController) -> UIPresentationController? {
        PresentrController(
            presentedViewController: presented,
            presentingViewController: presenting,
            hostingControllerDelegate: self,
            // 대체: `.asset(.materialDimmer)`
            backgroundColor: UIColor.black.withAlphaComponent(0.4)
        )
    }

    func onDismiss(_ handler: (() -> Void)?) -> Self {
        onDismissHandler = handler
        return self
    }

    func setup() {
        transitioningDelegate = self
        modalPresentationStyle = .custom
        view.backgroundColor = .clear
    }

}

/// Presentr's custom presentation controller. Handles the position and sizing for the view controller's.
public class PresentrController: UIPresentationController, UIAdaptivePresentationControllerDelegate {

    fileprivate var keyboardIsShowing: Bool = false
    fileprivate weak var hostingControllerDelegate: ModalHostingControllerDelegate?
    // MARK: Background Views

    // 터치 이벤트만 받는 뷰
    fileprivate lazy var backgroundView: PassthroughView = {
        let view = PassthroughView()
        view.shouldPassthrough = true
        view.passthroughViews = []
        return view
    }()


    fileprivate lazy var chromeView: UIView = {
        return UIView()
    }()

    // MARK: - Init

    public init(presentedViewController: UIViewController,
                presentingViewController: UIViewController?,
                backgroundColor: UIColor) {
        super.init(presentedViewController: presentedViewController,
                   presenting: presentingViewController)

        setupBackground(backgroundColor)
    }

    init(presentedViewController: UIViewController,
         presentingViewController: UIViewController?,
         hostingControllerDelegate: ModalHostingControllerDelegate,
         backgroundColor: UIColor) {
        super.init(presentedViewController: presentedViewController,
                   presenting: presentingViewController)

        self.hostingControllerDelegate = hostingControllerDelegate

        setupBackground(backgroundColor)
    }

    // MARK: - Setup

    private func setupBackground(_ backgroundColor: UIColor) {
        chromeView.backgroundColor = backgroundColor
    }

}

// MARK: - UIPresentationController

public extension PresentrController {

    override func containerViewWillLayoutSubviews() {
        guard !keyboardIsShowing else {
            return // prevent resetting of presented frame when the frame is being translated
        }

        chromeView.frame = frameOfPresentedViewInContainerView
        backgroundView.frame = frameOfPresentedViewInContainerView
        presentedView?.frame = frameOfPresentedViewInContainerView
    }


    // MARK: Animation

    override func presentationTransitionWillBegin() {
        guard let containerView = containerView else {
            return
        }

        chromeView.frame = containerView.bounds

        backgroundView.frame = containerView.bounds

        containerView.insertSubview(chromeView, at: 0)

        chromeView.alpha = 0.0

        guard let coordinator = presentedViewController.transitionCoordinator else {
            chromeView.alpha = 1.0
            return
        }

        coordinator.animate(alongsideTransition: { context in
            self.chromeView.alpha = 1.0
        })
    }

    override func dismissalTransitionWillBegin() {
        guard let coordinator = presentedViewController.transitionCoordinator else {
            chromeView.alpha = 0.0
            return
        }

        coordinator.animate(alongsideTransition: { context in
            self.chromeView.alpha = 0.0
        }, completion: nil)
    }
}

final class PassthroughView: UIView {

    var shouldPassthrough = true

    var passthroughViews: [UIView] = []

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        var view = super.hitTest(point, with: event)

        if view == self && shouldPassthrough {
            for passthroughView in passthroughViews.filter({ $0 != self }) {
                view = passthroughView.hitTest(convert(point, to: passthroughView), with: event)
                if view != nil {
                    break
                }
            }
        }
        return view
    }
}

// MARK: - Bottom sheet
// [대체. 단, 수명 주기(화면이 닫힐 때 불리는 부분)는 원본] lib/PrndUISystem/.../BottomSheet/BottomSheetController.swift
//                              lib/PrndUISystem/.../BottomSheet/BottomSheetConfigurable.swift
//                              Layer/RevoltUISystem/.../BottomSheet/BottomSheetConfigure.swift
//                              Layer/RevoltUISystem/.../BottomSheet/BottomSheetBarViewModifier.swift
//
// The bottom sheet is UIKit's own sheet (`UISheetPresentationController`), so what matters
// to Stinsen is kept as the original has it:
//   - it is a `PrndHostingController` subclass presented with `present(_:animated:)`;
//   - it owns `sheetPresentationController.delegate`, whose
//     `presentationControllerShouldDismiss` answers `allowsToDismiss`;
//   - `viewDidDisappear` calls `onDidDismiss` when it was being dismissed.
// What is left out is layout and paint, none of which touches who closes the screen: the
// content-size measurement (`BottomSheetProxy`, GeometryReader, the `backport.onChange`),
// the dimmed overlay lookup and the keyboard publisher. The detent is the original's
// custom one with the content height never measured, so it is the maximum height. The bar
// view modifier (`BottomSheetBarViewModifier`, drag handle / app bar) is an empty wrapper.
//
// Not evidence for: sheet sizing, dimming, the app bar, or any interactive (swipe-down)
// dismissal, which a unit test cannot drive — a programmatic `dismiss` never asks
// `presentationControllerShouldDismiss`.

/// 대체: the design system's colour asset, reduced to the colour.
public struct ColorAsset {
    let color: UIColor

    public static let backgroundNormal = ColorAsset(color: .systemBackground)
    public static let materialDimmer = ColorAsset(color: UIColor.black.withAlphaComponent(0.4))
}

public protocol BottomSheetConfigurable {
    var backgroundColor: ColorAsset { get }
    var dimmedBackgroundColor: ColorAsset { get }
    var allowsToDismiss: Bool { get }
    var topSpacing: CGFloat? { get }
    var cornerRadius: CGFloat { get }
    var contentInsets: EdgeInsets { get }
}

public struct BottomSheetConfigure: BottomSheetConfigurable {
    public enum Bar {
        case drag
        case appBar(title: String?, backgroundColor: ColorAsset)
    }

    let bar: Bar?
    public let backgroundColor: ColorAsset
    public let dimmedBackgroundColor: ColorAsset = .materialDimmer
    public let allowsToDismiss: Bool
    public let topSpacing: CGFloat? = nil
    // 대체: `.pt(.x1_5)`, the design token; 12 is what `PrndHostingController`'s own
    // comment gives as the bottom sheet radius.
    public let cornerRadius: CGFloat = 12
    public let contentInsets: EdgeInsets = EdgeInsets()

    public init(bar: Bar?, backgroundColor: ColorAsset, allowsToDismiss: Bool) {
        self.bar = bar
        self.backgroundColor = backgroundColor
        self.allowsToDismiss = allowsToDismiss
    }
}

public extension BottomSheetConfigure {
    static func weak(
        bar: Bar? = .appBar(title: nil, backgroundColor: .backgroundNormal),
        backgroundColor: ColorAsset = .backgroundNormal
    ) -> BottomSheetConfigure {
        BottomSheetConfigure(
            bar: bar,
            backgroundColor: backgroundColor,
            allowsToDismiss: true
        )
    }

    static func strong(backgroundColor: ColorAsset = .backgroundNormal) -> BottomSheetConfigure {
        BottomSheetConfigure(
            bar: nil,
            backgroundColor: backgroundColor,
            allowsToDismiss: false
        )
    }
}

/// 대체: draws no bar.
public struct BottomSheetBarViewModifier: ViewModifier {
    let bar: BottomSheetConfigure.Bar?

    public func body(content: Self.Content) -> some View {
        content
    }
}

public class BottomSheetController<Content: View>: PrndHostingController<BottomSheetController._Content> {
    /// 대체: the original measures its content here and publishes the size to a proxy.
    public struct _Content: View {
        let content: Content

        public var body: some View {
            content
        }
    }

    public var onDidDismiss: (() -> Void)?
    private var context = BottomSheetHostingContext()

    public init(
        rootView: Content,
        configurable configure: BottomSheetConfigurable,
        onDidDismiss: (() -> Void)?
    ) {
        self.onDidDismiss = onDidDismiss
        super.init(rootView: _Content(content: rootView))

        view.backgroundColor = configure.backgroundColor.color
        context.setup(configure: configure)
        setup(configure: configure)
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || isMovingFromParent else { return }
        onDidDismiss?()
    }

    @MainActor @preconcurrency required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private extension BottomSheetController {

    func setup(configure: BottomSheetConfigurable) {
        guard let sheetPresentationController else { return }

        sheetPresentationController.delegate = context
        sheetPresentationController.preferredCornerRadius = configure.cornerRadius
        // iOS 16 (`Detent.custom`); the original has no availability check.
        if #available(iOS 16.0, *) {
            sheetPresentationController.detents = [.custom(identifier: .large) { [weak self] context in
                let maxHeight = context.maximumDetentValue
                let contentHeight = self?.context.contentHeight ?? maxHeight
                return min(contentHeight, maxHeight)
            }]
        }
    }
}

private final class BottomSheetHostingContext: NSObject {
    var contentHeight: CGFloat?
    private(set) var configure: BottomSheetConfigurable?

    func setup(configure: BottomSheetConfigurable) {
        self.configure = configure
    }
}

extension BottomSheetHostingContext: UISheetPresentationControllerDelegate {
    @objc func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        configure?.allowsToDismiss ?? true
    }
}

// MARK: - Hero (heroPush only)
// [대체] The Hero library, and `HeroHostingController`.
//
// Hero is a third-party transition library that takes over the navigation controller's
// delegate, and it is not a dependency of this test target (and cannot be: `Package.swift`
// is not touched). What is here is the shape `heroPush()` compiles against —
// `viewController.hero.navigation = navigation` and the `animated` flag of
// `HeroNavigation` — and nothing of what Hero does to UIKit. `HeroHostingController` in the
// original switches Hero on and off on the navigation controller as it appears and
// disappears; here it is a `PrndHostingController` and does nothing more.
//
// So `heroPush()` in this folder is evidence for: its push / pop closures, including
// `animated: false` when `navigation.insertion` is `.none`. It is NOT evidence for anything
// about the delegate slot (promise 7): the real thing would hold it, this does not. That
// stays with the app's build (U2).

public enum HeroAnimationType {
    case push
    case fade
    case none

    public var animated: Bool {
        self != .none
    }
}

public struct HeroNavigation {
    public let insertion: HeroAnimationType
    public let removal: HeroAnimationType

    public init(insertion: HeroAnimationType, removal: HeroAnimationType) {
        self.insertion = insertion
        self.removal = removal
    }

    public static let push: HeroNavigation = HeroNavigation(insertion: .push, removal: .push)
    public static let fade: HeroNavigation = HeroNavigation(insertion: .fade, removal: .fade)
}

public struct HeroExtension<Base> {
    let base: Base

    init(_ base: Base) {
        self.base = base
    }
}

extension UIViewController {
    public var hero: HeroExtension<UIViewController> {
        get { HeroExtension(self) }
        set {}
    }

    fileprivate struct HeroAssociatedKeys {
        static var navigation = "navigation"
    }
}

public extension HeroExtension where Base: UIViewController {

    // [원본 그대로] lib/.../HeroNavigation/HeroNavigation.swift, the associated-object store.
    var navigation: HeroNavigation? {
        get {
            withUnsafePointer(to: &UIViewController.HeroAssociatedKeys.navigation) {
                objc_getAssociatedObject(base, $0)
            } as? HeroNavigation
        }
        set {
            withUnsafePointer(to: &UIViewController.HeroAssociatedKeys.navigation) {
                objc_setAssociatedObject(base, $0, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
        }
    }
}

public class HeroHostingController<Content: View>: PrndHostingController<Content> {}

// MARK: - AnimatorTransition
// [원본 그대로, 한 곳만 대체] lib/PreOpenSourceUIComponent/Sources/AnimatorTransition/
//     AnimatorTransition.swift, Transitionable.swift, SupportingFiles/Animator.swift,
//     UINavigationController+Animator.swift,
//     AnimatorTransitionImpl/SharedFrame/SharedFrameAnimation/NavigationTransitionAnimator.swift,
//     AnimatorTransitionImpl/SharedFrame/SharedFrameInteraction/InteractiveNavigationAnimator.swift,
//     AnimatorTransitionImpl/SharedFrame/Utils/UIApplication+KeyWindow.swift
//
// Everything that decides what happens to the navigation controller's `delegate` is the
// original: `previousDelegate` saved from `navigationController?.delegate` (which, on a
// container Stinsen made, reads back as Stinsen's proxy), `revertDelegate` run from the
// animator's `deinit`, `switchDelegate` and its stack, the animator's references kept on
// the pushed view controller in a weak map table, and the `willShow` / `didShow` /
// `animationControllerFor` calls handed on to `previousDelegate`. The `WeakMapTable` is
// Stinsen's public one. It is not byte-for-byte lib's: lib's has two more methods
// (`value(forKey:default:)`, `forceCastedValue`) that nothing here calls, and the rest differs
// in `self.` prefixes and access modifiers only. `value(forKey:)`, `setValue(_:forKey:)`, the
// weak key and the dealloc hook that releases the animator are the same logic (full `diff`
// read in U1-C-a).
//
// The one substitution is `SharedTransitionInteractionController`, the interactive
// transition's driver (a shared-frame pan transition). It is a no-op here, so an interactive
// pan completes nothing. That is the gesture, not the delegate handling, and no test here
// drives it. `_Animator` is original and animates through whatever `Transitionable` it is
// given; the tests give it one that completes at once.
//
// Evidence for promise 7: how `setupAnimator` borrows the delegate slot and gives it back,
// and that Stinsen goes on noticing. NOT evidence for: the stacking of two animators on
// one navigation controller (`setupAnimator`, then `setupInteraction`), which the DRI
// handed to U2.

public struct AnimatorTransition {
    var insertion: Transitionable
    var removal: Transitionable

    init(insertion: Transitionable, removal: Transitionable) {
        self.insertion = insertion
        self.removal = removal
    }

    /// symmetric
    public init(transition: Transitionable) {
        insertion = transition
        removal = transition
    }

    public static func asymmetric(insertion: Transitionable, removal: Transitionable) -> AnimatorTransition {
        .init(insertion: insertion, removal: removal)
    }
}

public protocol Transitionable {
    var duration: Double { get }
    func checkAnimatablity(from source: UIViewController, to target: UIViewController) -> Bool
    func animate(from source: UIViewController, to target: UIViewController, completion: @escaping (Bool) -> Void)
}

public extension Transitionable {
    func checkAnimatablity(from source: UIViewController, to target: UIViewController) -> Bool {
        true
    }
}

final class _Animator: NSObject, UIViewControllerAnimatedTransitioning {
    enum AnimationType {
        case insert
        case remove
    }

    var animationType: AnimationType
    let transitions: [AnimatorTransition]

    init(animationType: AnimationType, transitions: [AnimatorTransition]) {
        self.animationType = animationType
        self.transitions = transitions
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        switch animationType {
        case .insert:
            TimeInterval(transitions.map(\.insertion.duration).max() ?? 0.3)

        case .remove:
            TimeInterval(transitions.map(\.removal.duration).max() ?? 0.3)
        }
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        guard let source = transitionContext.viewController(forKey: .from),
              let target = transitionContext.viewController(forKey: .to),
              let sourceView = source.view,
              let targetView = target.view else {
            transitionContext.completeTransition(false)
            return
        }

        let containerView = transitionContext.containerView

        switch animationType {
        case .insert:
            containerView.addSubview(targetView)
            targetView.updateConstraints()
            targetView.layoutIfNeeded()

            performTransitions(
                from: source,
                to: target,
                transitions: transitions.map(\.insertion),
                completion: {
                    transitionContext.completeTransition($0)
                }
            )

        case .remove:
            containerView.insertSubview(targetView, belowSubview: sourceView)
            performTransitions(
                from: source,
                to: target,
                transitions: transitions.map(\.removal),
                completion: {
                    transitionContext.completeTransition($0)
                }
            )
        }
    }

    private func performTransitions(
        from source: UIViewController,
        to target: UIViewController,
        transitions: [Transitionable],
        completion: @escaping (Bool) -> Void
    ) {
        let dispatchGroup = DispatchGroup()
        var isAnimationFailed: Bool = false

        transitions.forEach {
            dispatchGroup.enter()
            $0.animate(from: source, to: target, completion: { isCompleted in
                dispatchGroup.leave()

                if !isCompleted {
                    isAnimationFailed = true
                    source.view?.removeFromSuperview()
                    completion(false)
                }
            })
        }

        dispatchGroup.notify(queue: .main) {
            guard !isAnimationFailed else { return }
            completion(true)
        }
    }
}

public final class NavigationTransitionAnimator: NSObject {
    var previousDelegate: UINavigationControllerDelegate?
    let animator: _Animator
    var revertDelegate: ((UINavigationControllerDelegate?) -> Void)?

    deinit { revertDelegate?(previousDelegate) }

    public init(transitions: [AnimatorTransition]) {
        animator = _Animator(animationType: .insert, transitions: transitions)
        super.init()
    }
}

extension NavigationTransitionAnimator: UINavigationControllerDelegate {
    public func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        switch operation {
        case .push:
            let canAnimate = animator.transitions.allSatisfy { $0.insertion.checkAnimatablity(from: fromVC, to: toVC) }
            guard canAnimate else { return nil }
            animator.animationType = .insert

        case .pop:
            let canAnimate = animator.transitions.allSatisfy({ $0.removal.checkAnimatablity(from: fromVC, to: toVC) })
            guard canAnimate else { return nil }
            animator.animationType = .remove

        case .none:
            return nil

        @unknown default:
            return nil
        }

        return animator
    }

    // MARK: Propagate

    public func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        previousDelegate?.navigationController?(navigationController, didShow: viewController, animated: animated)
    }

    public func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        previousDelegate?.navigationController?(navigationController, willShow: viewController, animated: animated)
    }
}

public final class InteractiveNavigationAnimator: NSObject {

    var previousDelegate: UINavigationControllerDelegate?
    var dismiss: () -> Void
    var revertDelegate: ((UINavigationControllerDelegate?) -> Void)?

    private var isPoppping: Bool = false
    private var interactionController: SharedTransitionInteractionController?
    lazy var recognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan))

    deinit { revertDelegate?(previousDelegate) }

    public init(interactionView: UIView, dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        super.init()

        recognizer.delegate = self
        interactionView.addGestureRecognizer(recognizer)
    }
}


// MARK: UINavigationControllerDelegate

extension InteractiveNavigationAnimator: UINavigationControllerDelegate {
    public func navigationController(_ navigationController: UINavigationController, interactionControllerFor animationController: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? {
        return interactionController
    }

    // MARK: Propagate

    public func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        previousDelegate?.navigationController?(navigationController, animationControllerFor: operation, from: fromVC, to: toVC)
    }

    public func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        previousDelegate?.navigationController?(navigationController, didShow: viewController, animated: animated)
    }

    public func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        previousDelegate?.navigationController?(navigationController, willShow: viewController, animated: animated)
    }
}

// MARK: UIGestureRecognizerDelegate

extension InteractiveNavigationAnimator: UIGestureRecognizerDelegate {
    @objc
    func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let window = UIApplication.keyWindow else { return }

        let oldPopping: Bool = isPoppping
        let newPoppping: Bool = recognizer.velocity(in: window).x > 0
        isPoppping = newPoppping

        switch recognizer.state {
        case .began:
            let velocity = recognizer.velocity(in: window)
            guard abs(velocity.x) > abs(velocity.y) else { return }
            generateHaptic(isPopping: true)
            interactionController = SharedTransitionInteractionController()
            dismiss()

        case .changed:
            if newPoppping != oldPopping {
                generateHaptic(isPopping: newPoppping)
            }
            interactionController?.update(recognizer)

        case .ended:
            if recognizer.velocity(in: window).x > 0 {
                interactionController?.finish()
            } else {
                interactionController?.cancel()
            }
            interactionController = nil
            isPoppping = false

        default:
            interactionController?.cancel()

            interactionController = nil
            isPoppping = false
        }
    }

    func generateHaptic(isPopping: Bool) {
        if isPoppping {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if otherGestureRecognizer is UIPanGestureRecognizer {
            return false
        }

        if let scrollView = otherGestureRecognizer.view as? UIScrollView, scrollView.gestureRecognizers?.contains(otherGestureRecognizer) == true {
            return false
        }

        return true
    }
}

/// 대체: the shared-frame interactive transition driver. Does nothing.
final class SharedTransitionInteractionController: NSObject, UIViewControllerInteractiveTransitioning {
    var wantsInteractiveStart: Bool { false }

    func startInteractiveTransition(_ transitionContext: UIViewControllerContextTransitioning) {
        transitionContext.completeTransition(false)
    }

    func update(_ recognizer: UIPanGestureRecognizer) {}
    func cancel() {}
    func finish() {}
}

extension UIApplication {
    static var keyWindow: UIWindow? {
        UIApplication.shared
            .connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }
}

public extension UIViewController {
    public func setupAnimator(
        animator: NavigationTransitionAnimator,
        navigationController: UINavigationController?
    ) {
        animator.previousDelegate = navigationController?.delegate
        animator.revertDelegate = { [weak navigationController] in
            navigationController?.delegate = $0
        }
        _animatorDelegate = animator
        switchDelegate(to: animator, navigationController: navigationController)
    }

    public func setupInteraction(
        animator: InteractiveNavigationAnimator,
        navigationController: UINavigationController?
    ) {
        animator.previousDelegate = navigationController?.delegate
        animator.revertDelegate = { [weak navigationController] in
            navigationController?.delegate = $0
        }
        _interactionDelegate = animator
        switchDelegate(to: animator, navigationController: navigationController)
    }
}

extension UIViewController {
    func switchDelegate(
        to newDelegate: UINavigationControllerDelegate,
        navigationController: UINavigationController?
    ) {
        let currentDelegate = navigationController?.delegate
        if currentDelegate !== newDelegate {
            delegateStack.append(currentDelegate)
        }
        navigationController?.delegate = newDelegate
    }

    private struct AssociatedKeys {
        static var delegateStackKey = "delegateStackKey"
    }

    private var delegateStack: [UINavigationControllerDelegate?] {
        get {
            objc_getAssociatedObject(self, &AssociatedKeys.delegateStackKey) as? [UINavigationControllerDelegate?] ?? []
        }
        set {
            objc_setAssociatedObject(self, &AssociatedKeys.delegateStackKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}


// MARK: Animator reference 유지

enum UIViewControllerMapTables {
    static let _animatorDelegate = WeakMapTable<UIViewController, Any>()
    static let _interactionDelegate = WeakMapTable<UIViewController, Any>()
}

extension UIViewController {
    var _animatorDelegate: NavigationTransitionAnimator? {
        get { UIViewControllerMapTables._animatorDelegate.value(forKey: self) as? NavigationTransitionAnimator }
        set { UIViewControllerMapTables._animatorDelegate.setValue(newValue, forKey: self) }
    }

    var _interactionDelegate: InteractiveNavigationAnimator? {
        get { UIViewControllerMapTables._interactionDelegate.value(forKey: self) as? InteractiveNavigationAnimator }
        set { UIViewControllerMapTables._interactionDelegate.setValue(newValue, forKey: self) }
    }
}
