import WidgetKit
import SwiftUI

// ⚠️ Target membership: XtraWidget (extension) ONLY, plus XtraShared.swift in both.

// MARK: - Entry

struct XtraEntry: TimelineEntry {
    let date: Date
    let handle: String?
    let followers: Int
    /// Read when the entry is created, so a reload after changing it in the app picks it up.
    var style = XtraWidgetStyle.load()
}

// MARK: - Provider

struct XtraProvider: TimelineProvider {
    func placeholder(in context: Context) -> XtraEntry {
        XtraEntry(date: .now, handle: "username", followers: 1981)
    }

    func getSnapshot(in context: Context, completion: @escaping (XtraEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(cachedEntry())
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<XtraEntry>) -> Void) {
        Task {
            var entry = cachedEntry()

            // Try a live refresh so the widget stays current even when the app is closed.
            if let handle = entry.handle,
               let live = await XtraLiveFetcher.followers(for: handle) {
                entry = XtraEntry(date: .now, handle: handle, followers: live)

                // Log it so the app's history has data even if it wasn't opened today.
                XtraWidgetLog.record(handle: handle, followers: live)

                if var snap = XtraSharedSnapshot.load() {
                    snap.followers = live
                    snap.updated = .now
                    XtraSharedSnapshot.save(snap)
                }
            }

            let next = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now.addingTimeInterval(1800)
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }

    private func cachedEntry() -> XtraEntry {
        if let snap = XtraSharedSnapshot.load() {
            return XtraEntry(date: .now, handle: snap.handle, followers: snap.followers)
        }
        return XtraEntry(date: .now, handle: nil, followers: 0)
    }
}

// MARK: - Live fetch (FxTwitter)

enum XtraLiveFetcher {
    static func followers(for handle: String) async -> Int? {
        let clean = handle.trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? clean
        let urls = [
            "https://api.fxtwitter.com/\(encoded)",
            "https://api.fxtwitter.com/2/profile/\(encoded)"
        ]

        for urlString in urls {
            guard let url = URL(string: urlString) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 10

            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            // The profile can sit at the root or inside "user" / "profile" / "data".
            var candidates: [[String: Any]] = [root]
            for key in ["user", "profile", "data"] {
                if let nested = root[key] as? [String: Any] { candidates.append(nested) }
            }
            for candidate in candidates {
                if let n = candidate["followers"] as? Int { return n }
                if let n = candidate["followers"] as? Double { return Int(n) }
                if let n = (candidate["followers"] as? NSNumber)?.intValue { return n }
            }
        }
        return nil
    }
}

// MARK: - View

struct XtraWidgetView: View {
    let entry: XtraEntry

    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var isSmall: Bool { family == .systemSmall }
    private var countSize: CGFloat { isSmall ? 26 : 38 }
    private var footerSize: CGFloat { isSmall ? 12 : 15 }

    /// Only applies in normal full-color mode. When the Home Screen is set to Clear or Tinted,
    /// iOS restyles the widget itself.
    private var isFullColor: Bool { renderingMode == .fullColor }

    /// Decides what `.primary` and friends resolve to for the text.
    private var contentScheme: ColorScheme {
        guard isFullColor else { return systemScheme }
        switch entry.style.background {
        case .system: return systemScheme
        case .light: return .light
        case .dark: return .dark
        case .clear:
            guard entry.style.invertText else { return systemScheme }
            return systemScheme == .dark ? .light : .dark
        }
    }

    @ViewBuilder
    private var backgroundFill: some View {
        if !isFullColor {
            Color.clear
        } else {
            switch entry.style.background {
            case .system: Color(.systemBackground)
            case .light: Color.white
            case .dark: Color.black
            case .clear: Color.clear
            }
        }
    }

    /// Set to false to hide the X logo and show just the @handle.
    private let showXLogo = true

    var body: some View {
        Group {
            if let handle = entry.handle {
                VStack(alignment: .leading, spacing: 0) {
                    Text(writtenCount)
                        .lineSpacing(isSmall ? -2 : -4)
                        .minimumScaleFactor(0.4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    HStack(spacing: 6) {
                        if showXLogo {
                            XLogoShape()
                                .fill(style: FillStyle(eoFill: true))
                                .frame(width: footerSize, height: footerSize)
                        }
                        Text("@\(handle)")
                            .font(.system(size: footerSize, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.primary.opacity(0.85))
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Open Xtra")
                        .font(.system(size: 22, weight: .heavy))
                    Text("Add an account in the app to see your follower count here.")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .environment(\.colorScheme, contentScheme)
        .containerBackground(for: .widget) { backgroundFill }
    }

    // "One Thousand, Nine Hundred and Eighty One Followers" with mixed weights.
    private var writtenCount: AttributedString {
        let bold = Font.system(size: countSize, weight: .heavy)
        let light = Font.system(size: countSize, weight: .light)

        var result = AttributedString()
        for token in NumberWords.tokens(for: entry.followers) {
            var piece = AttributedString(token.text + " ")
            piece.font = token.isNumber ? bold : light
            result += piece
        }

        var label = AttributedString(entry.followers == 1 ? "Follower" : "Followers")
        label.font = light
        label.foregroundColor = Color.primary.opacity(0.55)
        result += label
        return result
    }

    private var background: some View {
        Color(.systemBackground) // white in light mode, black in dark mode, like native widgets
    }
}

// MARK: - X logo

/// The X logo, drawn as a shape so no image asset is needed.
struct XLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Designed on a 24 x 24 grid.
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }

        var path = Path()
        // Outer shape
        path.move(to: p(18.901, 1.153))
        path.addLine(to: p(22.581, 1.153))
        path.addLine(to: p(14.541, 10.343))
        path.addLine(to: p(24, 22.846))
        path.addLine(to: p(16.594, 22.846))
        path.addLine(to: p(10.794, 15.262))
        path.addLine(to: p(4.156, 22.846))
        path.addLine(to: p(0.474, 22.846))
        path.addLine(to: p(9.074, 13.016))
        path.addLine(to: p(0, 1.154))
        path.addLine(to: p(7.594, 1.154))
        path.addLine(to: p(12.837, 8.086))
        path.closeSubpath()
        // Cut-out (needs even-odd fill)
        path.move(to: p(17.61, 20.644))
        path.addLine(to: p(19.649, 20.644))
        path.addLine(to: p(6.486, 3.24))
        path.addLine(to: p(4.298, 3.24))
        path.closeSubpath()
        return path
    }
}

// MARK: - Widget

struct XtraFollowersWidget: Widget {
    let kind = "XtraFollowersWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: XtraProvider()) { entry in
            XtraWidgetView(entry: entry)
        }
        .configurationDisplayName("Follower Count")
        .description("Your follower count, written out in words.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#Preview(as: .systemMedium) {
    XtraFollowersWidget()
} timeline: {
    XtraEntry(date: .now, handle: "DalgleishGX", followers: 1981)
    XtraEntry(date: .now, handle: "DalgleishGX", followers: 12_450_307)
}
