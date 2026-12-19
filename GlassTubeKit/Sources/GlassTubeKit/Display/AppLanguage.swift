import Foundation

// MARK: - App language
//
// The language the app's text is shown in, which may not be the device's (an app localized in
// English and French on a German iPhone shows English). Numbers, dates and the on-device model's
// text next to that text follow it, on both apps.

extension Locale {
    /// The app's UI language: the first of the bundle's localizations the user prefers.
    public static var appLanguage: Locale {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    }
}

extension Calendar {
    /// The user's calendar (time zone, first weekday) naming months and years in the app's
    /// language.
    public static var appLanguage: Calendar {
        var calendar = Calendar.autoupdatingCurrent
        calendar.locale = .appLanguage
        return calendar
    }
}
