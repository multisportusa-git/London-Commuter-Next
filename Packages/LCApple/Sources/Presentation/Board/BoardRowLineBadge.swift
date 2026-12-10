import Application
import Domain
import Foundation

extension ChassisGlyphKey {
    /// A key from a mode and the line or route it names (a template holds the key, never the wire types).
    public init(mode: WireMode?, lineID: String?, lineName: String?) {
        self.mode = mode
        self.lineID = lineID
        self.lineName = lineName
    }
}

extension BoardRowModel {
    /// What a row's line or route is called in its official colour, for a plate (P1-C-8); nil when the row names an operator, not a
    /// line (National Rail, a rail replacement bus) or nothing we know (unknown, walking). Decided here once, for every template.
    public var lineBadgeKey: ChassisGlyphKey? {
        switch mode {
        case .nationalRail, .replacementBus, .unknown, .walking: nil
        default: ChassisGlyphKey(mode: mode, lineID: line.value, lineName: line.value)
        }
    }
}
