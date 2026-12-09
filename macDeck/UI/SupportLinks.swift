import AppKit
import SwiftUI

/// Where to star the project and where to send donations.
enum SupportLinks {
    struct Wallet: Identifiable, Equatable {
        var currency: String
        var network: String
        var address: String
        var id: String { address }
    }

    static let repository = URL(string: "https://github.com/pluralplay/macDeck")!

    static let wallets = [
        Wallet(currency: "USDT", network: "BSC (BEP20)", address: "0x2058cBA2635a32d97A95CFd608992F078c458c07"),
        Wallet(currency: "USDT", network: "TRON (TRC20)", address: "TCAtQugsCKqV3K6QEu6LKQY4vzax5335DV"),
    ]

    static func copy(_ wallet: Wallet, to board: NSPasteboard = .general) {
        board.clearContents()
        board.setString(wallet.address, forType: .string)
    }
}

/// Settings section: version, star on GitHub, source code and the donation wallets.
struct SupportSection: View {
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("macDeck \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .font(.headline).fixedSize()
                Spacer()
                Button {
                    NSWorkspace.shared.open(SupportLinks.repository)
                } label: {
                    Label(L("Star on GitHub"), systemImage: "star.fill")
                }
                .fixedSize()
            }
            Text(L("If macDeck is useful to you, a star or a donation helps the project."))
                .font(.callout).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(SupportLinks.wallets) { wallet in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(wallet.currency) · \(wallet.network)").font(.caption).foregroundColor(.secondary)
                        Text(wallet.address).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button(copied == wallet.address ? L("Copied") : L("Copy")) {
                        SupportLinks.copy(wallet)
                        copied = wallet.address
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            if copied == wallet.address { copied = nil }
                        }
                    }
                    .frame(minWidth: 90)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(L("Send only USDT, and only on the network shown."))
                    .font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L("Source Code")) { NSWorkspace.shared.open(SupportLinks.repository) }
                    .buttonStyle(.link).font(.caption).fixedSize()
            }
        }
    }
}
