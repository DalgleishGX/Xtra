import Foundation
import WidgetKit

// ⚠️ This file must be added to BOTH targets: Xtra (app) and XtraWidget (extension).
// Select the file in Xcode → File Inspector (right panel) → tick both under "Target Membership".

// MARK: - Shared snapshot (App Group)

/// Tiny snapshot the app writes and the widget reads. Lives in the App Group's UserDefaults.
struct XtraSharedSnapshot: Codable, Equatable {
    var handle: String
    var displayName: String
    var followers: Int
    var updated: Date

    static let appGroupID = "group.dalgleishgx.Xtra"
    private static let key = "xtra.widget.snapshot.v1"

    static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    static func load() -> XtraSharedSnapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(XtraSharedSnapshot.self, from: data)
    }

    static func save(_ snapshot: XtraSharedSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults?.set(data, forKey: key)
    }

    /// Called by the app whenever it saves. Writes the snapshot and refreshes any widgets.
    static func publish(handle: String, displayName: String, followers: Int) {
        let new = XtraSharedSnapshot(handle: handle, displayName: displayName, followers: followers, updated: Date())
        // Only poke WidgetKit when something visible actually changed.
        let old = load()
        save(new)
        if old?.handle != new.handle || old?.followers != new.followers {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

// MARK: - Widget follower log

/// One follower count the widget recorded while the app was closed.
/// The widget keeps the latest count per account per calendar day;
/// the app merges these into its real history the next time it opens.
struct XtraWidgetLogEntry: Codable, Equatable {
    let handle: String
    let timestamp: Date
    let followers: Int
}

enum XtraWidgetLog {
    private static let key = "xtra.widget.log.v1"
    private static let maxDays = 120

    static func all() -> [XtraWidgetLogEntry] {
        guard let data = XtraSharedSnapshot.defaults?.data(forKey: key),
              let decoded = try? JSONDecoder().decode([XtraWidgetLogEntry].self, from: data)
        else { return [] }
        return decoded
    }

    /// Called by the widget after each successful live fetch.
    static func record(handle: String, followers: Int, at date: Date = Date()) {
        let calendar = Calendar.current
        let lower = handle.lowercased()
        var entries = all()

        // One entry per account per day: the newest count wins.
        entries.removeAll {
            $0.handle.lowercased() == lower && calendar.isDate($0.timestamp, inSameDayAs: date)
        }
        entries.append(XtraWidgetLogEntry(handle: handle, timestamp: date, followers: followers))

        // Keep the log small.
        let cutoff = calendar.date(byAdding: .day, value: -maxDays, to: date) ?? .distantPast
        entries = entries.filter { $0.timestamp >= cutoff }

        if let data = try? JSONEncoder().encode(entries) {
            XtraSharedSnapshot.defaults?.set(data, forKey: key)
        }
    }
}

// MARK: - Widget style

/// Background choices for the home screen widget.
enum XtraWidgetBackground: String, CaseIterable, Identifiable {
    case system, light, dark, clear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        case .clear: "Clear"
        }
    }
}

/// The widget's look, saved in the App Group so the app can write it and the widget can read it.
struct XtraWidgetStyle: Equatable {
    var background: XtraWidgetBackground = .system
    /// Clear only: flips the text to the opposite of the iPhone's light/dark setting.
    var invertText = false

    private static let backgroundKey = "xtra.widget.background"
    private static let invertKey = "xtra.widget.invertText"

    /// Same App Group storage the follower snapshot uses (defined above).
    private static var defaults: UserDefaults {
        XtraSharedSnapshot.defaults ?? .standard
    }

    static func load() -> XtraWidgetStyle {
        let d = defaults
        return XtraWidgetStyle(
            background: XtraWidgetBackground(rawValue: d.string(forKey: backgroundKey) ?? "") ?? .system,
            invertText: d.bool(forKey: invertKey)
        )
    }

    static func save(_ style: XtraWidgetStyle) {
        let d = defaults
        d.set(style.background.rawValue, forKey: backgroundKey)
        d.set(style.invertText, forKey: invertKey)
    }
}

// MARK: - Number → words

enum NumberWords {
    struct Token: Equatable {
        let text: String
        /// true for "One", "Eighty", "Hundred"… (drawn bold). false for "Thousand,", "and"… (drawn light).
        let isNumber: Bool
        init(_ text: String, _ isNumber: Bool) {
            self.text = text
            self.isNumber = isNumber
        }
    }

    private static let ones = [
        "Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine",
        "Ten", "Eleven", "Twelve", "Thirteen", "Fourteen", "Fifteen", "Sixteen",
        "Seventeen", "Eighteen", "Nineteen"
    ]
    private static let tens = [
        "", "", "Twenty", "Thirty", "Forty", "Fifty", "Sixty", "Seventy", "Eighty", "Ninety"
    ]
    private static let scales: [(size: Int, name: String)] = [
        (1_000_000_000, "Billion"),
        (1_000_000, "Million"),
        (1_000, "Thousand")
    ]

    /// 1981 → One | Thousand, | Nine | Hundred | and | Eighty | One
    static func tokens(for value: Int) -> [Token] {
        guard value > 0 else { return [Token("Zero", true)] }

        var remaining = value
        var out: [Token] = []

        for scale in scales {
            let chunk = remaining / scale.size
            guard chunk > 0 else { continue }
            out += belowThousand(chunk)
            remaining %= scale.size

            if remaining >= 100 {
                out.append(Token(scale.name + ",", false))
            } else {
                out.append(Token(scale.name, false))
                if remaining > 0 { out.append(Token("and", false)) }
            }
        }

        if remaining > 0 { out += belowThousand(remaining) }
        return out
    }

    private static func belowThousand(_ n: Int) -> [Token] {
        var out: [Token] = []
        let hundreds = n / 100
        let rest = n % 100

        if hundreds > 0 {
            out.append(Token(ones[min(hundreds, 9)], true))
            out.append(Token("Hundred", true))
            if rest > 0 { out.append(Token("and", false)) }
        }

        if rest > 0 {
            if rest < 20 {
                out.append(Token(ones[rest], true))
            } else {
                out.append(Token(tens[rest / 10], true))
                if rest % 10 > 0 { out.append(Token(ones[rest % 10], true)) }
            }
        }
        return out
    }
}
