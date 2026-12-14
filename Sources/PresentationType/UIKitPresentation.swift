//
//  UIKitPresentation.swift
//  
//
//  Created by wani on 2022/04/25.
//

import SwiftUI



// TODO(R62): 공용 lib의 UIKitPresentation 직접 호출 11곳이 AnyPresentationType으로 옮겨 가고, 모든 앱이 이 어댑터가 들어간 Stinsen 버전 이상이면 이 파일을 지운다.
public struct UIKitPresentation<ViewController: UIViewController>: ContextualPresentationType {


    public typealias MakeUIViewControllerHandler = (_ content: AnyView, _ dismissHandler: @escaping () -> Void) -> ViewController
    public typealias DismissHandler = (_ viewController: UIViewController) -> Void
    public typealias ContextualDismissHandler = (_ viewController: UIViewController, _ context: PresentationContext) -> Void
    public typealias PresentHandler = (_ parent: UIViewController, _ viewController: ViewController) -> Void
    public typealias ContextualPresentHandler = (_ parent: UIViewController, _ viewController: ViewController, _ context: PresentationContext) -> Void


    // A thin adapter. The closures, and everything done with them, live in
    // `ClosurePresentation`, which `AnyPresentationType`'s own initialisers build directly.
    // This type keeps its public shape for code that already builds it, and passes every
    // call on.
    private let presentation: ClosurePresentation<ViewController>

    public let kind: PresentationKind

    @available(*, deprecated, message: "Build presentations with AnyPresentationType(make:present:dismiss:) or AnyPresentationType(make:push:dismiss:). UIKitPresentation stays for existing code.")
    public init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
                present presentHandler: @escaping PresentHandler,
                dismiss dismissHandler: @escaping DismissHandler,
                kind: PresentationKind = .custom) {
        self.presentation = ClosurePresentation(make: makeUIViewController, present: presentHandler,
                                                dismiss: dismissHandler, kind: kind)
        self.kind = kind
    }

    @available(*, deprecated, message: "Build presentations with AnyPresentationType(make:present:dismiss:) or AnyPresentationType(make:push:dismiss:). UIKitPresentation stays for existing code.")
    public init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
                present presentHandler: @escaping PresentHandler,
                kind: PresentationKind = .custom) {
        self.presentation = ClosurePresentation(make: makeUIViewController, present: presentHandler, kind: kind)
        self.kind = kind
    }

    @available(*, deprecated, message: "Build presentations with AnyPresentationType(make:present:dismiss:) or AnyPresentationType(make:push:dismiss:). UIKitPresentation stays for existing code.")
    public init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
                present presentHandler: @escaping ContextualPresentHandler,
                dismiss dismissHandler: @escaping DismissHandler,
                kind: PresentationKind = .custom) {
        self.presentation = ClosurePresentation(make: makeUIViewController, present: presentHandler,
                                                dismiss: dismissHandler, kind: kind)
        self.kind = kind
    }

    @available(*, deprecated, message: "Build presentations with AnyPresentationType(make:present:dismiss:) or AnyPresentationType(make:push:dismiss:). UIKitPresentation stays for existing code.")
    public init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
                present presentHandler: @escaping PresentHandler,
                dismiss dismissHandler: @escaping ContextualDismissHandler,
                kind: PresentationKind = .custom) {
        self.presentation = ClosurePresentation(make: makeUIViewController, present: presentHandler,
                                                dismiss: dismissHandler, kind: kind)
        self.kind = kind
    }

    @available(*, deprecated, message: "Build presentations with AnyPresentationType(make:present:dismiss:) or AnyPresentationType(make:push:dismiss:). UIKitPresentation stays for existing code.")
    public init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
                present presentHandler: @escaping ContextualPresentHandler,
                dismiss dismissHandler: @escaping ContextualDismissHandler,
                kind: PresentationKind = .custom) {
        self.presentation = ClosurePresentation(make: makeUIViewController, present: presentHandler,
                                                dismiss: dismissHandler, kind: kind)
        self.kind = kind
    }

    @available(*, deprecated, message: "Build presentations with AnyPresentationType(make:present:dismiss:) or AnyPresentationType(make:push:dismiss:). UIKitPresentation stays for existing code.")
    public init(make makeUIViewController: @escaping MakeUIViewControllerHandler,
                present presentHandler: @escaping ContextualPresentHandler,
                kind: PresentationKind = .custom) {
        self.presentation = ClosurePresentation(make: makeUIViewController, present: presentHandler, kind: kind)
        self.kind = kind
    }

    public func makePresented<T: NavigationCoordinatable>(content: StackItemContent, nextId: Int, coordinator: T) -> ViewControllerPresented? {
        presentation.makePresented(content: content, nextId: nextId, coordinator: coordinator)
    }

    public func makeViewController<Content>(content: Content) -> UIViewController where Content : View {
        presentation.makeViewController(content: content)
    }

    /// - Parameter onDismissed: no longer called; kept because it is a public protocol requirement.
    public func presented(parent: UIViewController, content: UIViewController, onAppeared: @escaping () -> Void, onDismissed: @escaping () -> Void) {
        presentation.presented(parent: parent, content: content, onAppeared: onAppeared, onDismissed: onDismissed)
    }

    func presented(parent: UIViewController, content: UIViewController,
                   context: PresentationContext,
                   onAppeared: @escaping () -> Void, onDismissed: @escaping () -> Void) {
        presentation.presented(parent: parent, content: content, context: context,
                               onAppeared: onAppeared, onDismissed: onDismissed)
    }

    public func dismissed(viewController: UIViewController) {
        presentation.dismissed(viewController: viewController)
    }

    func dismissed(viewController: UIViewController, context: PresentationContext) {
        presentation.dismissed(viewController: viewController, context: context)
    }

}
