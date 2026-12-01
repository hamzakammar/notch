//
//  PersonalSettingsView.swift
//  boringNotch
//
//  One settings page for the personal features. Each feature has its own switch.
//

import Defaults
import SwiftUI

struct PersonalSettings: View {
    @Default(.showTodayTab) private var showTodayTab
    @Default(.agentStatusEnabled) private var agentStatusEnabled
    @Default(.agentNotificationsEnabled) private var agentNotificationsEnabled
    @Default(.agentStatusPort) private var agentStatusPort
    @Default(.contextPeekEnabled) private var contextPeekEnabled
    @Default(.prayerTimesEnabled) private var prayerTimesEnabled
    @Default(.prayerLatitude) private var prayerLatitude
    @Default(.prayerLongitude) private var prayerLongitude
    @Default(.prayerMethod) private var prayerMethod
    @Default(.prayerUseManualTimes) private var prayerUseManualTimes
    @Default(.prayerManualTimes) private var prayerManualTimes
    @Default(.jumuahReminderEnabled) private var jumuahReminderEnabled
    @Default(.jumuahTime) private var jumuahTime
    @Default(.jumuahLeadMinutes) private var jumuahLeadMinutes
    @Default(.prayerClosedLeadMinutes) private var prayerClosedLeadMinutes
    @Default(.prayerNudgeLeadMinutes) private var prayerNudgeLeadMinutes
    @Default(.hqDeadlineEnabled) private var hqDeadlineEnabled
    @Default(.hqEndpoint) private var hqEndpoint
    @Default(.hqRefreshMinutes) private var hqRefreshMinutes
    @Default(.focusModeEnabled) private var focusModeEnabled
    @Default(.focusMinutes) private var focusMinutes
    @Default(.focusBlockedDomains) private var focusBlockedDomains
    @Default(.focusMuteApps) private var focusMuteApps
    @Default(.focusMuteBundleIDs) private var focusMuteBundleIDs

    @ObservedObject private var agents = AgentStatusService.shared
    @ObservedObject private var focus = FocusModeService.shared
    @ObservedObject private var deadline = HQDeadlineService.shared
    @ObservedObject private var prayer = PrayerTimesService.shared
    @State private var domainText = ""
    @State private var bundleText = ""
    @State private var apiKey = ""
    @State private var keyStatus = KeychainStore.locationLine(account: KeychainStore.hqAccount)
    @State private var helperStatus = ""

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showTodayTab) {
                    Text("Show the Today tab")
                }
            } footer: {
                Text("Home, prayer times, agents, the HQ deadline and focus live on the Today tab. Hovering the notch still shows a one-line status when something needs you.")
            }

            Section {
                Defaults.Toggle(key: .agentStatusEnabled) {
                    Text("Show agent status")
                }
                Defaults.Toggle(key: .agentNotificationsEnabled) {
                    Text("Notify when an agent finishes or needs you")
                }
                Defaults.Toggle(key: .contextPeekEnabled) {
                    Text("Show context when the notch opens")
                }
                Stepper(value: $agentStatusPort, in: 1024...65535) {
                    Text("Local port \(agentStatusPort)")
                }
                Text(agents.statusLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Hooks write ~/Library/Application Support/Notch/agents.json and can POST to 127.0.0.1 on this port. Nothing is uploaded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Agents")
            }

            Section {
                Defaults.Toggle(key: .prayerTimesEnabled) {
                    Text("Show prayer times")
                }
                TextField("Latitude", value: $prayerLatitude, format: .number)
                TextField("Longitude", value: $prayerLongitude, format: .number)
                Picker("Calculation method", selection: $prayerMethod) {
                    ForEach(PrayerCalculationMethod.allCases) { method in
                        Text(method.title).tag(method)
                    }
                }
                Button("Refresh times") {
                    PrayerTimesService.shared.refreshNow()
                }
                Text("Default is Kitchener-Waterloo (43.4516, -80.4925) with ISNA. Times are cached for offline use.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Defaults.Toggle(key: .prayerUseManualTimes) {
                    Text("Use manual times")
                }
                if prayerUseManualTimes {
                    timeField("Fajr", key: \.fajr)
                    timeField("Sunrise", key: \.sunrise)
                    timeField("Dhuhr", key: \.dhuhr)
                    timeField("Asr", key: \.asr)
                    timeField("Maghrib", key: \.maghrib)
                    timeField("Isha", key: \.isha)
                }
                Defaults.Toggle(key: .prayerBreakSlotEnabled) {
                    Text("Mention a later free time")
                }
                Text("The notch shows one prayer, such as Asr in 28m, or Asr 2:29 · free at 3:10 when the first gap of at least 10 minutes starts later. A shorter gap is skipped.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !prayer.sourceLine.isEmpty {
                    Text(prayer.sourceLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !prayer.breaks.isEmpty {
                    Text("Stored for the countdown. Not listed on the notch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(prayer.breaks, id: \.adhan) { slot in
                        Text(PrayerPlan.storedLine(slot, calendar: prayer.clockCalendar))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Defaults.Toggle(key: .prayerClosedCountdownEnabled) {
                    Text("Countdown on the closed notch")
                }
                Stepper(value: $prayerClosedLeadMinutes, in: 1...120) {
                    Text("Last \(prayerClosedLeadMinutes) min before the time to pray")
                }
                Text("Also shows while a prayer window is closing. The closed notch stays its normal width.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Defaults.Toggle(key: .prayerAttentionEnabled) {
                    Text("Pulse the notch at prayer time")
                }
                Text("Color, pulse, and a short auto-open. No sound. Focus keeps running.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Defaults.Toggle(key: .prayerNudgeEnabled) {
                    Text("Nudge if a prayer was not marked")
                }
                Stepper(value: $prayerNudgeLeadMinutes, in: 1...120) {
                    Text("When \(prayerNudgeLeadMinutes) min are left in the window")
                }
                Text("Tap Prayed on the Today tab. If it is still untapped, the notch pulses and opens. No sound.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Defaults.Toggle(key: .jumuahReminderEnabled) {
                    Text("Jumu'ah reminder on Fridays")
                }
                TextField("Jumu'ah time", text: $jumuahTime)
                Stepper(value: $jumuahLeadMinutes, in: 0...180) {
                    Text("Remind \(jumuahLeadMinutes) min before")
                }
                Text("13:30 is only a placeholder. Set your masjid's Jumu'ah time.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Prayer times")
            }

            Section {
                Defaults.Toggle(key: .hqDeadlineEnabled) {
                    Text("Show the next HQ deadline")
                }
                TextField("HQ server", text: $hqEndpoint)
                Stepper(value: $hqRefreshMinutes, in: 1...120) {
                    Text("Refresh every \(hqRefreshMinutes) min")
                }
                SecureField("API key", text: $apiKey)
                HStack {
                    Button("Save API key") {
                        switch KeychainStore.set(apiKey, account: KeychainStore.hqAccount) {
                        case .keychain:
                            apiKey = ""
                            keyStatus = "API key is in the Keychain"
                            deadline.refresh()
                        case .file(let message):
                            apiKey = ""
                            keyStatus = message
                            deadline.refresh()
                        case .failed(let message):
                            keyStatus = message
                        }
                    }
                    Button("Remove API key") {
                        KeychainStore.delete(account: KeychainStore.hqAccount)
                        apiKey = ""
                        keyStatus = "No API key saved"
                        deadline.refresh()
                    }
                }
                Text(keyStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Check now") {
                    deadline.refresh()
                }
                Text(deadline.line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("The server defaults to \(HQAPI.defaultBase). Notch calls /api/views/today on it and sends the key as Authorization: Bearer. The key is stored in the login Keychain. If macOS refuses that, it is saved in a private file under Application Support, and the status line includes the Keychain error code.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("HQ")
            }

            Section {
                Defaults.Toggle(key: .focusModeEnabled) {
                    Text("Allow focus mode")
                }
                Stepper(value: $focusMinutes, in: 1...180) {
                    Text("\(focusMinutes) minutes")
                }
                TextEditor(text: $domainText)
                    .font(.body.monospaced())
                    .frame(minHeight: 120)
                Button("Save blocked sites") {
                    focusBlockedDomains = FocusRules.normalizedDomains(domainText.components(separatedBy: .newlines))
                    domainText = focusBlockedDomains.joined(separator: "\n")
                }
                Defaults.Toggle(key: .focusMuteApps) {
                    Text("Mute apps while focusing")
                }
                TextEditor(text: $bundleText)
                    .font(.body.monospaced())
                    .frame(minHeight: 60)
                Button("Save bundle IDs") {
                    focusMuteBundleIDs = bundleText
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    bundleText = focusMuteBundleIDs.joined(separator: "\n")
                }
                Button("Install focus blocker…") {
                    helperStatus = focus.installHelper()
                }
                Button("Remove focus blocker…") {
                    helperStatus = focus.removeHelper()
                }
                Button("Check focus helper") {
                    helperStatus = focus.helperReport()
                }
                Text(focus.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if !helperStatus.isEmpty {
                    Text(helperStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Text("One domain per line. Starting focus asks for an administrator password the first time, then a local helper blocks those names and their addresses until focus ends, Notch quits, or Notch crashes. This personal build is not sandboxed, because a sandboxed app cannot show that password dialog. Muted apps are restored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Focus")
            }
        }
        .navigationTitle("Personal")
        .onAppear {
            if domainText.isEmpty {
                domainText = focusBlockedDomains.joined(separator: "\n")
            }
            if bundleText.isEmpty {
                bundleText = focusMuteBundleIDs.joined(separator: "\n")
            }
            if hqEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                hqEndpoint = HQAPI.defaultBase
            }
        }
    }

    private func timeField(_ title: String, key: WritableKeyPath<ManualPrayerTimes, String>) -> some View {
        TextField(title, text: Binding(
            get: { prayerManualTimes[keyPath: key] },
            set: { prayerManualTimes[keyPath: key] = $0 }
        ))
    }
}
