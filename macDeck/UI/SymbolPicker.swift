import SwiftUI

/// Button showing the current symbol; opens a searchable grid of symbols.
struct SymbolPicker: View {
    @Binding var symbol: String?
    @State private var open = false
    @State private var query = ""

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol ?? "square.dashed").frame(width: 20)
                Text(symbol ?? L("No symbol")).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.caption).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                TextField(L("Search symbols"), text: $query).textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 6), count: 7), spacing: 6) {
                        ForEach(SymbolCatalog.search(query), id: \.self) { name in
                            Button { symbol = name; open = false } label: {
                                Image(systemName: name).font(.system(size: 18))
                                    .frame(width: 40, height: 40)
                                    .background(RoundedRectangle(cornerRadius: 7)
                                        .fill(symbol == name ? Color.accentColor.opacity(0.35) : Color.secondary.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                            .help(name)
                        }
                    }
                }
                .frame(height: 260)
                HStack {
                    Button(L("No symbol")) { symbol = nil; open = false }
                    Spacer()
                    Button(L("All SF Symbols…")) { NSWorkspace.shared.open(URL(string: "https://developer.apple.com/sf-symbols/")!) }
                }
            }
            .padding(12)
            .frame(width: 336)
        }
    }
}
