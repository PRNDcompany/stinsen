//  [RevoltUISystem 복사본, U1-C-a]
//  원본: revolt-ios/Layer/RevoltUISystem/Sources/RevoltUILibrary/Coordinator/PresentationType/AnyPresentationType+Animator.swift
//  revolt-ios 커밋: 0a915943f (이 파일을 마지막으로 바꾼 커밋: 834f8aa2f)
//  바꾼 것: import만. 지운 import = CoreDesignSystem, CoreUIUtil, PrndUILibrary, AnimatorTransition. 그 모듈의 심볼은 Doubles.swift의 대역이 맡는다.
//  표시 클로저 본문(어떻게 띄우고 어떻게 닫는지)은 원본 그대로다.
//  이 파일은 `@testable` 없이 `import Stinsen`만 쓴다: Stinsen의 공개 API만으로 서는지가 증거다.
//  Copyright © 2024 PRND. All rights reserved.

import SwiftUI


import Stinsen


extension AnyPresentationType {
    // TODO: 추후 interactive도 다양한 transition 지원하도록 수정 필요 (현재는 항상 SharedFrameTransition)
    public static func animator(isInteractive: Bool = false, transitions: [AnimatorTransition] = []) -> AnyPresentationType {
        AnyPresentationType(
            UIKitPresentation(
                make: { view, dismiss in
                    PrndHostingController(rootView: view.environment(\.dismissMode, DismissModeAction(action: dismiss)))
                },
                present: { parent, viewController in
                    // Animation
                    if !transitions.isEmpty {
                        let animator = NavigationTransitionAnimator(transitions: transitions)
                        viewController.setupAnimator(animator: animator, navigationController: parent.navigationController)
                    }
                    
                    // Interaction
                    if isInteractive {
                        let interactiveAnimator = InteractiveNavigationAnimator(
                            interactionView: viewController.view,
                            dismiss: { [weak navigation = parent.navigationController] in
                                navigation?.popViewController(animated: true)
                            }
                        )
                        parent.navigationController?.setupInteraction(animator: interactiveAnimator, navigationController: parent.navigationController)
                    }
                    
                    parent.navigationController?.pushViewController(viewController, animated: true)
                },
                dismiss: {
                    $0.navigationController?.popViewController(animated: true)
                }
            )
        )
    }
    
    public static func animator(isInteractive: Bool = false, _ transitions: AnimatorTransition...) -> AnyPresentationType {
        Self.animator(isInteractive: isInteractive, transitions: transitions.map { $0 })
    }
}
