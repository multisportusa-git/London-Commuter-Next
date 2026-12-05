import SwiftUI
import Application

/// Line and destination left, minutes right.
public struct ListTemplate: BoardTemplate {
    public init() {}
    @MainActor public func row(_ row: BoardRow, theme: any Theme) -> AnyView {
        AnyView(
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.destination).font(theme.rowFont).foregroundStyle(theme.primaryText)
                    Text(row.platform.isEmpty ? row.line : "\(row.line) · Platform \(row.platform)")
                        .font(.caption).foregroundStyle(theme.secondaryText)
                    if let status = row.status {
                        Text(status).font(.caption).foregroundStyle(theme.warning)
                    }
                }
                Spacer()
                Text(row.due).font(theme.dueFont).foregroundStyle(theme.accent)
            }
            .padding(.vertical, 6)
        )
    }
}

/// A station departure-sign row: platform, destination, due, in one line.
public struct SignTemplate: BoardTemplate {
    public init() {}
    @MainActor public func row(_ row: BoardRow, theme: any Theme) -> AnyView {
        AnyView(
            HStack(spacing: 12) {
                Text(row.platform.isEmpty ? "-" : row.platform).frame(width: 28, alignment: .leading)
                Text(row.destination).lineLimit(1)
                Spacer()
                Text(row.status == nil ? row.due : "\(row.due)*")
            }
            .font(theme.rowFont.monospaced())
            .foregroundStyle(theme.primaryText)
            .padding(.vertical, 4)
        )
    }
}
