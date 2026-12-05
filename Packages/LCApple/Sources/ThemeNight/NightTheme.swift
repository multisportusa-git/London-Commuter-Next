import SwiftUI
import Presentation

/// Dark, amber-on-black like a platform departure sign. Pairs with `SignTemplate`.
public struct NightTheme: Theme {
    public init() {}
    public let name = "Night"
    public let background = Color.black
    public let rowBackground = Color(white: 0.06)
    public let primaryText = Color(red: 1.00, green: 0.71, blue: 0.00)
    public let secondaryText = Color(red: 0.70, green: 0.52, blue: 0.10)
    public let accent = Color(red: 1.00, green: 0.80, blue: 0.20)
    public let warning = Color(red: 1.00, green: 0.35, blue: 0.20)
    public let titleFont = Font.title2.monospaced().bold()
    public let rowFont = Font.body
    public let dueFont = Font.body.monospacedDigit().bold()
}
