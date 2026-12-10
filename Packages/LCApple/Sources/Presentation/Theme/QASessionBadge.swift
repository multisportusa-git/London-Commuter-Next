import Application
import Domain
import SwiftUI

#if DEBUG
public struct QASessionBadge: View {
    public let active: Bool
    public init(active: Bool) { self.active = active }
    public var body: some View {
        if active {
            Text("QA")
                .font(.caption2.bold())
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .foregroundStyle(Color.white)
                .background(Color.red.opacity(0.9), in: RoundedRectangle(cornerRadius: 4))
                .padding(6)
        }
    }
}
#endif
