import WidgetKit
import SwiftUI

// ⚠️ Target membership: XtraWidget (extension) ONLY.
// Reuses XtraEntry and XtraProvider from XtraWidget.swift, so it gets the same live refresh
// and the same follower logging as your Home Screen widget.

// MARK: - View

struct XtraInlineWidgetView: View {
    let entry: XtraEntry

    /// Inline widgets only have room for one short line, so big numbers are shortened (12.5M).
    private var countText: String {
        let number: String
        if entry.followers >= 1_000_000 {
            number = entry.followers.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
        } else {
            number = entry.followers.formatted(.number)
        }
        return "\(number) \(entry.followers == 1 ? "Follower" : "Followers")"
    }

    var body: some View {
        Group {
            if entry.handle != nil {
                Label(countText, systemImage: "person.2.fill")
            } else {
                Text("Open Xtra")
            }
        }
        .containerBackground(.clear, for: .widget)
        .accessibilityLabel(entry.handle == nil ? "Open Xtra to add an account" : countText)
    }
}

// MARK: - Widget

struct XtraInlineWidget: Widget {
    let kind = "XtraInlineWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: XtraProvider()) { entry in
            XtraInlineWidgetView(entry: entry)
        }
        .configurationDisplayName("Follower Count")
        .description("Your current follower count on the Lock Screen.")
        .supportedFamilies([.accessoryInline])
    }
}

#Preview(as: .accessoryInline) {
    XtraInlineWidget()
} timeline: {
    XtraEntry(date: .now, handle: "DalgleishGX", followers: 1981)
    XtraEntry(date: .now, handle: "DalgleishGX", followers: 12_450_307)
}
