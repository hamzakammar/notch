//
//  TodayView.swift
//  boringNotch
//
//  The Today tab: focus, salah, the HQ deadline, and agent status.
//  Context from the latest agent is the row under a working agent.
//

import Defaults
import SwiftUI

struct TodayView: View {
    @ObservedObject var focus = FocusModeService.shared
    @ObservedObject var prayer = PrayerTimesService.shared
    @ObservedObject var deadline = HQDeadlineService.shared
    @ObservedObject var agents = AgentStatusService.shared
    @Default(.focusModeEnabled) private var focusEnabled
    @Default(.prayerTimesEnabled) private var prayerEnabled
    @Default(.hqDeadlineEnabled) private var deadlineEnabled
    @Default(.agentStatusEnabled) private var agentsEnabled
    @Default(.contextPeekEnabled) private var contextEnabled

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if focusEnabled {
                    focusBlock
                }
                if prayerEnabled {
                    prayerBlock
                }
                if deadlineEnabled {
                    deadlineBlock
                }
                if agentsEnabled {
                    agentsBlock
                }
                if !focusEnabled && !prayerEnabled && !deadlineEnabled && !agentsEnabled {
                    Text("Turn a feature on in Settings → Personal.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    private var focusBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button(focus.active ? "End focus" : "Start focus") {
                    focus.toggle()
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.white.opacity(focus.active ? 0.22 : 0.12), in: Capsule())
                .foregroundStyle(.white)
                .disabled(focus.busy)

                if focus.active, let ends = focus.endsAt {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(PrayerMath.countdown(ends.timeIntervalSince(context.date)))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.white)
                    }
                }
            }
            Text(focus.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(6)
        }
    }

    private var prayerBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let next = prayer.next {
                    Text("\(next.name) in \(PrayerMath.countdown(next.at.timeIntervalSince(context.date)))")
                        .font(.callout)
                        .foregroundStyle(.white)
                } else {
                    Text(prayer.sourceLine.isEmpty ? "Prayer times" : prayer.sourceLine)
                        .font(.callout)
                        .foregroundStyle(.white)
                }
            }
            if Defaults[.prayerBreakSlotEnabled] {
                ForEach(Array(prayer.breaks.enumerated()), id: \.offset) { _, slot in
                    Text(PrayerPlan.breakLine(slot, calendar: Calendar.current))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            if !prayer.todayLine.isEmpty {
                Text(prayer.todayLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            ForEach(prayer.windows, id: \.adhan) { window in
                if window.adhan <= Date() {
                    Button(prayer.isPrayed(window.name) ? "\(window.name) prayed" : "Prayed \(window.name)") {
                        prayer.markPrayed(window.name)
                    }
                    .buttonStyle(.plain)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
            if let jumuah = prayer.jumuahAt {
                Text("Jumu'ah \(jumuah.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if !prayer.sourceLine.isEmpty, prayer.next != nil {
                Text(prayer.sourceLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var deadlineBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let task = deadline.task {
                Text(task.title)
                    .font(.callout)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(deadlineText(task))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let action = task.nextAction, !action.isEmpty {
                    Text(action)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            if let upcoming = deadline.upcomingLine, !upcoming.isEmpty {
                Text(upcoming)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(deadline.line)
                .font(deadline.task == nil ? .callout : .caption2)
                .foregroundStyle(.secondary)
                .lineLimit(4)
        }
    }

    private var agentsBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            if agents.agents.isEmpty {
                Text(agents.statusLine.isEmpty ? "No agents yet" : agents.statusLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(agents.agents) { agent in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(color(for: agent.state))
                            .frame(width: 7, height: 7)
                        Text(agent.name)
                            .font(.callout)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(label(for: agent.state))
                            .font(.caption2)
                            .foregroundStyle(color(for: agent.state))
                    }
                    if !agent.summary.isEmpty {
                        Text(agent.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if contextEnabled, !agent.context.isEmpty {
                        contextRow(agent.context)
                    }
                }
            }
        }
    }

    private func contextRow(_ items: [AgentContextItem]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(items.suffix(8).reversed().enumerated()), id: \.offset) { _, item in
                    Text(item.label)
                        .font(.caption2)
                        .lineLimit(1)
                        .frame(maxWidth: 180, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func deadlineText(_ task: HQTaskSummary) -> String {
        guard let date = task.deadline else { return "No deadline" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func label(for state: String) -> String {
        switch state {
        case "waiting": return "needs you"
        case "done": return "done"
        default: return "working"
        }
    }

    private func color(for state: String) -> Color {
        switch state {
        case "waiting": return .orange
        case "done": return .green
        default: return .yellow
        }
    }
}

struct ContextPeekStrip: View {
    @ObservedObject var agents = AgentStatusService.shared
    @Default(.contextPeekEnabled) private var enabled
    @Default(.agentStatusEnabled) private var agentsEnabled

    var body: some View {
        if enabled, agentsEnabled, let peek = agents.latestContext() {
            VStack(alignment: .leading, spacing: 3) {
                Text(peek.name)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(peek.items.enumerated()), id: \.offset) { _, item in
                            Text(item.label)
                                .font(.caption2)
                                .lineLimit(1)
                                .frame(maxWidth: 180, alignment: .leading)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.12), in: Capsule())
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)
        }
    }
}

struct PersonalClosedStatus: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var personal = PersonalCoordinator.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Text(personal.closedLine?.text ?? "")
                .font(.caption2.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(.white)
        }
        .frame(width: max(0, vm.closedNotchSize.width - 20), height: vm.effectiveClosedNotchHeight)
        .clipped()
    }
}
