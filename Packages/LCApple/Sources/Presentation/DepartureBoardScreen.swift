import SwiftUI
import Application

/// The departures board. Lays out what Application worded, in the theme and template it is given.
public struct DepartureBoardScreen: View {
    @State private var store: BoardStore
    @Environment(\.theme) private var theme
    @Environment(\.boardTemplate) private var template

    public init(store: BoardStore) {
        _store = State(initialValue: store)
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(theme.background)
            .task { await store.load() }
            .refreshable { await store.load() }
    }

    @ViewBuilder private var content: some View {
        switch store.state {
        case .loading:
            ProgressView().padding(.top, 40)
        case let .empty(title):
            header(title)
            Text("No departures right now.").foregroundStyle(theme.secondaryText).padding()
        case let .failed(title, reason):
            header(title)
            Text(reason).foregroundStyle(theme.warning).padding()
        case let .loaded(title, rows, messages):
            List {
                Section {
                    ForEach(rows) { row in
                        template.row(row, theme: theme).listRowBackground(theme.rowBackground)
                    }
                } header: {
                    header(title)
                } footer: {
                    ForEach(messages, id: \.self) { Text($0).foregroundStyle(theme.secondaryText) }
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(theme.titleFont).foregroundStyle(theme.primaryText).textCase(nil)
    }
}
