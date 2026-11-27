//  [U2에서 RevoltUISystem이 옮겨 갈 모양, 원본 아님. U1-C-b]
//  옮겨 갈 모양을 미리 시험하려고 만든 것이다. RevoltUISystem의 파일이 아니다.
//  견본: 옆의 AnyPresentationType+Push.swift (원본 복사본, 바꾸지 않았다).
//  바꾼 것: 원본 push()의 `AnyPresentationType(UIKitPresentation(make:present:dismiss:))`를
//    새 계약 생성자 `AnyPresentationType(make:push:dismiss:)`로 옮겼다.
//    - make의 본문(PrndHostingController, dismissMode, NavigationContext 처리)과
//      dismiss의 본문은 원본 그대로다.
//    - present: 대신 push:. 코어가 넘긴 nav에 push할 뿐이다. 원본에 있던
//      getNearestNavigationController()와 guard return이 없다.
//  덧붙인 것: `onPush`. 테스트가 push 클로저가 불린 횟수와 받은 nav를 보려는 관찰 훅이다.
//    기본값 nil이고, 있으면 push 직전에 받은 nav를 넘길 뿐 동작을 바꾸지 않는다.
//    U2에 옮길 때는 이 인자를 뺀다.
//  이 파일은 `@testable` 없이 `import Stinsen`만 쓴다: Stinsen의 공개 API만으로 서는지가 증거다.
//  Copyright © 2022 PRND. All rights reserved.

import SwiftUI


import Stinsen


extension AnyPresentationType {
    public static func pushNewContract(
        onPush: ((UINavigationController) -> Void)? = nil
    ) -> AnyPresentationType {
        AnyPresentationType(
            make: { content, dismiss in
                weak var controller: UIViewController?
                let viewController = PrndHostingController(
                    rootView: content
                        .environment(\.dismissMode, DismissModeAction(action: dismiss))
                        .modifier(NavigationContextModifier(controller: controller))
                )
                controller = viewController
                return viewController
            },
            push: { navigationController, viewController in
                onPush?(navigationController)
                navigationController.pushViewController(viewController, animated: true)
            },
            dismiss: { viewController in
                guard let navigationController = viewController.navigationController else {
                    return
                }
                
                guard navigationController.viewControllers.count > 1 else {
                    return viewController.dismiss(animated: true)
                }
                
                guard let previousViewController = navigationController.previousViewController(of: viewController) else {
                    navigationController.popViewController(animated: true)
                    return
                }
                
                navigationController.popToViewController(previousViewController, animated: true)
            }
        )
    }
}
