//
//  IntrospectionUIViewController.swift
//  
//
//  Created by wani on 2022/04/25.
//

import UIKit

class IntrospectionUIViewController: UIViewController, ScreenLifecycleReporting {

    /// This is a library screen, so it reports its own appearance to the host bound to it
    /// (`bind(base:)`) instead of being watched by an injected child probe.
    let screenLifecycleReporter = ScreenLifecycleReporter()

    var handler: ((IntrospectionUIViewController) -> Void)? = nil

    required init() {
        super.init(nibName: nil, bundle: nil)
        view = IntrospectionUIView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        handler?(self)
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        handler?(self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        handler?(self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        screenLifecycleReporter.viewWillAppear(self, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        handler?(self)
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
