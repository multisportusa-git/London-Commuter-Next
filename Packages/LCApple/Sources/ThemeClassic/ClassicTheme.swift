import SwiftUI
import Presentation

/// Light, calm, London-transport blue.
public struct ClassicTheme: Theme {
    public init() {}
    public let name = "Classic"
    public let background = Color(red: 0.95, green: 0.96, blue: 0.98)
    public let rowBackground = Color.white
    public let primaryText = Color(red: 0.07, green: 0.09, blue: 0.16)
    public let secondaryText = Color(red: 0.38, green: 0.42, blue: 0.50)
    public let accent = Color(red: 0.00, green: 0.19, blue: 0.53)
    public let warning = Color(red: 0.80, green: 0.36, blue: 0.00)
    public let titleFont = Font.title2.bold()
    public let rowFont = Font.body
    public let dueFont = Font.title3.monospacedDigit().bold()
}
