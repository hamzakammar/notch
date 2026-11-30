//
//  PersonalDefaults.swift
//  boringNotch
//
//  Settings for the personal notch features. Each one has its own switch.
//

import Defaults
import Foundation

enum PrayerCalculationMethod: Int, CaseIterable, Identifiable, Defaults.Serializable {
    case isna = 2
    case muslimWorldLeague = 3
    case egyptian = 5
    case ummAlQura = 4
    case karachi = 1
    case moonsighting = 15
    case dubai = 16
    case turkey = 13
    case france = 12
    case jafari = 0
    case tehran = 7
    case singapore = 11
    case jakim = 17

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .isna: return "ISNA"
        case .muslimWorldLeague: return "Muslim World League"
        case .egyptian: return "Egyptian General Authority"
        case .ummAlQura: return "Umm Al-Qura, Makkah"
        case .karachi: return "University of Islamic Sciences, Karachi"
        case .moonsighting: return "Moonsighting Committee"
        case .dubai: return "Dubai"
        case .turkey: return "Turkey (Diyanet)"
        case .france: return "France (UOIF)"
        case .jafari: return "Jafari (Shia Ithna-Ashari)"
        case .tehran: return "Tehran"
        case .singapore: return "Singapore"
        case .jakim: return "JAKIM (Malaysia)"
        }
    }
}

struct ManualPrayerTimes: Codable, Hashable, Defaults.Serializable {
    var fajr: String
    var sunrise: String
    var dhuhr: String
    var asr: String
    var maghrib: String
    var isha: String

    static let empty = ManualPrayerTimes(fajr: "", sunrise: "", dhuhr: "", asr: "", maghrib: "", isha: "")
}

extension Defaults.Keys {
    static let showTodayTab = Key<Bool>("showTodayTab", default: true)

    static let agentStatusEnabled = Key<Bool>("agentStatusEnabled", default: true)
    static let agentNotificationsEnabled = Key<Bool>("agentNotificationsEnabled", default: true)
    static let agentStatusPort = Key<Int>("agentStatusPort", default: 17341)
    static let contextPeekEnabled = Key<Bool>("contextPeekEnabled", default: true)

    static let prayerTimesEnabled = Key<Bool>("prayerTimesEnabled", default: true)
    /// Kitchener City Hall. Aladhan's city lookup returned a placeholder
    /// latitude on 2026-11-30, so the app sends coordinates.
    static let prayerLatitude = Key<Double>("prayerLatitude", default: 43.4516)
    static let prayerLongitude = Key<Double>("prayerLongitude", default: -80.4925)
    static let prayerMethod = Key<PrayerCalculationMethod>("prayerMethod", default: .isna)
    static let prayerUseManualTimes = Key<Bool>("prayerUseManualTimes", default: false)
    static let prayerManualTimes = Key<ManualPrayerTimes>("prayerManualTimes", default: .empty)
    static let jumuahReminderEnabled = Key<Bool>("jumuahReminderEnabled", default: true)
    /// A placeholder. Set this to the masjid's Jumu'ah time.
    static let jumuahTime = Key<String>("jumuahTime", default: "13:30")
    static let jumuahLeadMinutes = Key<Int>("jumuahLeadMinutes", default: 30)

    static let hqDeadlineEnabled = Key<Bool>("hqDeadlineEnabled", default: true)
    /// Full URL that returns HQ `list_tasks` JSON for the Today view. Empty
    /// until the owner sets one. No path is built in.
    static let hqEndpoint = Key<String>("hqEndpoint", default: "")
    static let hqRefreshMinutes = Key<Int>("hqRefreshMinutes", default: 5)

    static let focusModeEnabled = Key<Bool>("focusModeEnabled", default: true)
    static let focusMinutes = Key<Int>("focusMinutes", default: 25)
    static let focusBlockedDomains = Key<[String]>("focusBlockedDomains", default: FocusRules.normalizedDomains([
        "instagram.com",
        "www.instagram.com",
        "cdninstagram.com",
        "linkedin.com",
        "www.linkedin.com",
        "licdn.com",
        "twitter.com",
        "www.twitter.com",
        "mobile.twitter.com",
        "x.com",
        "www.x.com",
        "mobile.x.com",
        "t.co",
        "twimg.com",
        "abs.twimg.com",
        "pbs.twimg.com",
        "video.twimg.com"
    ]))
    static let focusMuteApps = Key<Bool>("focusMuteApps", default: false)
    static let focusMuteBundleIDs = Key<[String]>("focusMuteBundleIDs", default: [])
    static let focusSessionActive = Key<Bool>("focusSessionActive", default: false)
    static let focusMuteSnapshotSaved = Key<Bool>("focusMuteSnapshotSaved", default: false)
    static let focusMuteSnapshot = Key<[String: MixerSetting]>("focusMuteSnapshot", default: [:])
}
