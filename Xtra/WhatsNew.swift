import SwiftUI

// MARK: - What's New
//
// Shown once, the first time an existing user opens the app after this update.
// Never shown when no account has been added yet.
//
// Hook it up with one line on the dashboard's root view (the one that is on screen once the app
// has loaded, and that is only reached after onboarding):
//
//     .xtraWhatsNew(viewModel: viewModel)
//
// To show it again for the next big update, change `XtraWhatsNew.seenKey` (for example to "...seen.v5").

enum XtraWhatsNew {
    static let seenKey = "com.xtra.whatsNew.seen.v4"
}

/// One row on the sheet.
private struct WhatsNewFeature: Identifiable {
    let id = UUID()
    let symbol: String
    let title: String
    let detail: String
}

private let whatsNewFeatures: [WhatsNewFeature] = [
    WhatsNewFeature(
        symbol: "chart.pie",
        title: "New Tiles",
        detail: "Engagement Mix, Quotes and Saves tracking, and Averages per Post now sit alongside your other stats."
    ),
    WhatsNewFeature(
        symbol: "square.grid.2x2",
        title: "Customizable Dashboard",
        detail: "Choose your tiles and arrange them the way you like."
    ),
    WhatsNewFeature(
        symbol: "calendar",
        title: "Dashboard Range",
        detail: "Look back over 7 days, 30 days, 90 days or a year, and every tile follows along."
    ),
    WhatsNewFeature(
        symbol: "sparkles",
        title: "Posts Review",
        detail: "Look back through your posts and see how each one did."
    ),
    WhatsNewFeature(
        symbol: "arrow.left.arrow.right",
        title: "Compare Accounts",
        detail: "Put two accounts side by side, week by week or month by month."
    )
]

// MARK: - Sheet

/// Laid out like Apple's own "What's New" screens (Photos, Music): a bold title2 title, rows with an
/// outline symbol and callout/subheadline text, and a full-width accent Continue button.
struct XtraWhatsNewView: View {
    var onContinue: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                Text("What's New in Xtra")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 22) {
                    ForEach(whatsNewFeatures) { feature in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: feature.symbol)
                                .font(.system(size: 28))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 36, height: 36)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title)
                                    .font(.callout.weight(.semibold))
                                Text(feature.detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 48)
            .padding(.bottom, 24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Button(action: onContinue) {
                Text("Continue")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color.accentColor, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .interactiveDismissDisabled()
    }
}

// MARK: - Presentation

private struct XtraWhatsNewModifier: ViewModifier {
    var viewModel: XtraDashboardViewModel

    @AppStorage(XtraWhatsNew.seenKey) private var seen = false
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .task { await evaluate() }
            // Resetting the flag in Developer settings shows it again as soon as nothing else is open.
            .onChange(of: seen) { _, isSeen in
                if !isSeen { Task { await evaluate() } }
            }
            .onChange(of: viewModel.activeSheet) { _, sheet in
                if sheet == nil { Task { await evaluate() } }
            }
            .sheet(isPresented: $isPresented) {
                XtraWhatsNewView { isPresented = false }
                    .presentationSizing(.form)
                    .preferredColorScheme(viewModel.theme.colorScheme)
                    // Only counts as seen once it is really on screen.
                    .onAppear { seen = true }
            }
    }

    private func evaluate() async {
        guard !seen, !isPresented, viewModel.activeSheet == nil else { return }
        // Nobody has added an account yet, so this is a fresh install, not an update.
        // Mark it as seen so it doesn't pop up on the first account they add later.
        guard !viewModel.store.trackedHandles.isEmpty else {
            seen = true
            return
        }
        // A sheet asked for on the very first frame can be dropped, so give the screen a moment.
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard !seen, viewModel.activeSheet == nil else { return }
        isPresented = true
    }
}

extension View {
    /// Presents the What's New sheet once for existing users. See the note at the top of this file.
    func xtraWhatsNew(viewModel: XtraDashboardViewModel) -> some View {
        modifier(XtraWhatsNewModifier(viewModel: viewModel))
    }
}

#Preview {
    Color.clear
        .sheet(isPresented: .constant(true)) {
            XtraWhatsNewView {}
        }
}
