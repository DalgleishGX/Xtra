import SwiftUI

// Always call through the concrete type. Swift prefers members declared
// directly on XtraPro in Pro.swift over these protocol extension defaults.
protocol EditionDefaults {}
enum XtraPro: EditionDefaults {
    static let freeAccountLimit = 3
}

extension EditionDefaults {
    static var isEnabled: Bool { false }
}

extension EditionDefaults {
    static func start() {}
    static func isTestFlight() async -> Bool { false }
    static var settings: some View { EmptyView() }
    static var icons: some View { EmptyView() }
    static var currentIcon: UIImage? { UIImage(named: "Xtra-icon") }
    static var importPrefix: String { "Continue and " }
    static var limitMessage: String { "You can track up to \(XtraPro.freeAccountLimit) accounts." }
}

extension View {
    func accountLimitAlert(isPresented: Binding<Bool>) -> some View {
        alert("Account Limit Reached", isPresented: isPresented) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(XtraPro.limitMessage)
        }
    }
}
