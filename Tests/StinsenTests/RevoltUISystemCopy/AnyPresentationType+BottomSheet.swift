//  [RevoltUISystem 복사본, U1-C-a]
//  원본: revolt-ios/Layer/RevoltUISystem/Sources/RevoltUILibrary/Coordinator/PresentationType/AnyPresentationType+BottomSheet.swift
//  revolt-ios 커밋: 0a915943f (이 파일을 마지막으로 바꾼 커밋: 54936f211)
//  바꾼 것: import만. 지운 import = CoreDesignSystem, DesignSystemAsset, PrndUILibrary. 그 모듈의 심볼은 Doubles.swift의 대역이 맡는다.
//  표시 클로저 본문(어떻게 띄우고 어떻게 닫는지)은 원본 그대로다.
//  이 파일은 `@testable` 없이 `import Stinsen`만 쓴다: Stinsen의 공개 API만으로 서는지가 증거다.
//  Copyright © 2024 PRND. All rights reserved.

import SwiftUI


import Stinsen


extension AnyPresentationType {
    /// - Parameter onDidDismiss: 시트가 완전히 사라진 뒤(`viewDidDisappear`) 호출된다.
    ///   닫힘에 이어서 다른 화면을 띄워야 할 때 사용한다
    public static func bottomSheet(
        configure: BottomSheetConfigure,
        onDidDismiss: (() -> Void)? = nil
    ) -> AnyPresentationType {
        AnyPresentationType(UIKitPresentation(
            make: { content, dismiss in
                BottomSheetController(
                    content: content
                        .environment(\.dismissMode, DismissModeAction(action: dismiss)),
                    configure: configure,
                    onDidDismiss: onDidDismiss
                )
            },
            present: { parent, viewController in
                parent.present(viewController, animated: true)
            },
            dismiss: { viewController in
                viewController.dismiss(animated: isActiveState)
            }
        ))
    }
    
    private static var isActiveState: Bool {
        UIApplication.shared.applicationState == .active
    }
}

public extension BottomSheetController {
    /// NOTE: 아래 초기화를 이용해야 appBar가 configure에 알맞게 들어갑니다.
    public convenience init<T: View>(
        content: T,
        configure: BottomSheetConfigure,
        onDidDismiss: (() -> Void)? = nil
    ) where Content == ModifiedContent<T, BottomSheetBarViewModifier> {
        self.init(
            rootView: content
                .modifier(BottomSheetBarViewModifier(bar: configure.bar)),
            configurable: configure,
            onDidDismiss: onDidDismiss
        )
    }
}
