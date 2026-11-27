//  [RevoltUISystem 복사본, U1-C-a]
//  원본: revolt-ios/Layer/RevoltUISystem/Sources/RevoltUILibrary/Coordinator/PresentationType/AnyPresentationType+Sheet.swift
//  revolt-ios 커밋: 0a915943f (이 파일을 마지막으로 바꾼 커밋: 834f8aa2f)
//  바꾼 것: import만. 지운 import = CoreDesignSystem, PrndUILibrary. 그 모듈의 심볼은 Doubles.swift의 대역이 맡는다.
//  표시 클로저 본문(어떻게 띄우고 어떻게 닫는지)은 원본 그대로다.
//  이 파일은 `@testable` 없이 `import Stinsen`만 쓴다: Stinsen의 공개 API만으로 서는지가 증거다.
//  Copyright © 2021 PRND. All rights reserved.

import SwiftUI


import Stinsen


extension AnyPresentationType {
    public static func sheet() -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, dismiss in
                PrndHostingController(rootView: content.environment(\.dismissMode, DismissModeAction(action: dismiss)))
            },
            present: { parent, viewController in
                parent.present(viewController, animated: true)
            },
            dismiss: { viewController in
                viewController.dismiss(animated: true)
            }
        ))
    }
}
