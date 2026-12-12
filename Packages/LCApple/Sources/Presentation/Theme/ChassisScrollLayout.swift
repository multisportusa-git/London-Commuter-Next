import Application
import SwiftUI

/// M0 audit U-2: how far the end of a page's scrolling content stays clear of the floating tab bar. The host's TabView draws
/// its glass bar over the bottom of every tab's screen and does not inset a ScrollView or List nested in a stack, so the
/// last row slid under the bar with its text showing through. Every scroll host (`ChassisScroll`, the Board's fallback list,
/// Near me's list) applies this as a bottom content margin.
public enum ChassisScrollLayout {
    /// The bar's height plus a little, and more at the accessibility sizes, where the bar's labels grow.
    public static func floatingBarClearance(_ size: DynamicTypeSize) -> CGFloat {
        size >= .accessibility1 ? 128 : size >= .xxxLarge ? 112 : 100
    }

    /// The bottom margin a scroll host applies: the clearance where the floating bar is on screen, none elsewhere.
    public static func bottomMargin(barShown: Bool, _ size: DynamicTypeSize) -> CGFloat { barShown ? floatingBarClearance(size) : 0 }
}
