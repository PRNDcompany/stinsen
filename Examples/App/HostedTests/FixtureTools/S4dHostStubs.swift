import SwiftUI

// Stand-in (c): the customer lib defines this key in its screen-log module, which this host does not
// copy. HiddenNavigationView.swift (copied byte for byte) reads it.
extension EnvironmentValues {
    @Entry var isScreenLogSuppressed: Bool = false
}
