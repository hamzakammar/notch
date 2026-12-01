//
//  HQBoardView.swift
//  boringNotch
//
//  The HQ tab, laid out like the expanded HQ Mac note: header, add field,
//  briefing sections, checkbox rows, and a scratch side that stays on this Mac.
//

import Defaults
import SwiftUI

private enum HQNoteSide { case todos, scratch }

struct HQBoardView: View {
    @ObservedObject var board = HQBoardService.shared
    @Default(.hqScratch) private var scratch
    @State private var side: HQNoteSide = .todos
    @State private var draft = ""
    @State private var answers: [String: String] = [:]
    @State private var addNote = ""
    @FocusState private var addFocused: Bool

    var body: some View {
        HQPaletteProvider {
            note
        }
        .onAppear { Task { await board.refresh() } }
    }

    private var note: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.leading, HQNoteMetrics.pad)
                .padding(.trailing, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)
            if side == .scratch {
                scratchArea
            } else {
                todos
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(paperShape.fill(palette.paper))
    }

    @Environment(\.hqPalette) private var palette

    private var paperShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: HQNoteMetrics.radius, style: .continuous)
    }

    private var header: some View {
        HStack(spacing: 7) {
            statusGlyph
            Text(headerStatus)
                .font(HQNoteFont.status)
                .foregroundStyle(board.sections.isEmpty && !board.statusLine.isEmpty ? palette.danger : palette.ink2)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            sideSwitch
        }
        .frame(height: 24)
    }

    private var headerStatus: String {
        if board.sections.isEmpty, !board.statusLine.isEmpty { return board.statusLine }
        var line = dayHeading(Date())
        if board.agentsPaused { line += "  ·  Agents paused" }
        return line
    }

    private var statusGlyph: some View {
        let warning = board.sections.isEmpty && !board.statusLine.isEmpty
        return ZStack {
            if warning {
                Circle().fill(palette.danger).frame(width: 5, height: 5)
            } else {
                Circle().strokeBorder(palette.ink3, lineWidth: 1.5).frame(width: 6.4, height: 6.4)
            }
        }
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)
    }

    private var sideSwitch: some View {
        HStack(spacing: 1) {
            sideButton(.todos, symbol: "checklist", name: "To-dos")
            sideButton(.scratch, symbol: "pencil.line", name: "Scratch")
        }
        .padding(2)
        .background(Capsule().fill(palette.secondaryFill))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Side")
    }

    private func sideButton(_ tab: HQNoteSide, symbol: String, name: String) -> some View {
        let on = side == tab
        return Button { side = tab } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(on ? palette.ink : palette.ink3)
                .frame(width: 26, height: 20)
                .background(
                    Capsule()
                        .fill(on ? palette.paper : .clear)
                        .shadow(color: .black.opacity(on ? (palette.isDark ? 0.35 : 0.1) : 0), radius: 1.5, y: 0.5)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(.easeOut(duration: 0.15), value: on)
    }

    private var todos: some View {
        VStack(alignment: .leading, spacing: 0) {
            addArea
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            HQHairline()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if !board.statusLine.isEmpty, !board.sections.isEmpty {
                        HQErrorLine(text: board.statusLine)
                            .padding(.horizontal, HQNoteMetrics.pad)
                            .padding(.top, 8)
                    }
                    if board.sections.isEmpty {
                        emptyOrWaiting
                    } else {
                        ForEach(board.sections) { section in
                            sectionHeader(section)
                            ForEach(section.tasks) { task in
                                HQTaskRow(task: task, board: board, answers: $answers)
                            }
                        }
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.automatic)
            if let commitment = board.commitment {
                HQHairline()
                HStack(spacing: 6) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.ink3)
                    Text(commitment)
                        .font(HQNoteFont.quiet)
                        .foregroundStyle(palette.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, HQNoteMetrics.pad)
                .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder private var emptyOrWaiting: some View {
        if !board.statusLine.isEmpty {
            HQErrorLine(text: board.statusLine)
                .padding(.horizontal, HQNoteMetrics.pad)
                .padding(.top, 14)
                .padding(.bottom, 16)
        } else if board.header.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading your to-dos…").font(HQNoteFont.body).foregroundStyle(palette.ink2)
            }
            .padding(.horizontal, HQNoteMetrics.pad)
            .padding(.vertical, 16)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(palette.ink3)
                Text("All clear")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.ink)
                Text("Nothing open. Add a to-do above, or press ⌘↩ to hand it to an agent.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
        }
    }

    private var hasDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var addArea: some View {
        VStack(alignment: .leading, spacing: 7) {
            HQFieldBox(focused: addFocused) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.ink3)
                        .accessibilityHidden(true)
                    TextField("Add a to-do", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.ink)
                        .focused($addFocused)
                        .onSubmit { Task { await submit(forAgents: false) } }
                    if hasDraft {
                        Button { Task { await submit(forAgents: true) } } label: {
                            Label("Agent", systemImage: "sparkle").labelStyle(HQSparkleLabel())
                        }
                        .buttonStyle(HQNoteButtonStyle(kind: .secondary, compact: true))
                        .fixedSize()
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Send to an agent (⌘↩)")
                    }
                }
            }
            if !addNote.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: addNote.contains("agent") ? "sparkle" : "checkmark.circle.fill")
                        .foregroundStyle(palette.accent)
                    Text(addNote).foregroundStyle(palette.ink)
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 2)
            } else if hasDraft {
                Text("↩ Inbox  ·  ⌘↩ Agent")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.ink3)
                    .padding(.horizontal, 2)
            }
        }
    }

    private var scratchWords: Int {
        scratch.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    private var scratchArea: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if scratch.isEmpty {
                    Text("Anything at all. It stays on this Mac.")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.ink3)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $scratch)
                    .font(.system(size: 14))
                    .foregroundStyle(palette.ink)
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, HQNoteMetrics.pad)
            .padding(.top, 4)
            HStack {
                Spacer(minLength: 0)
                Text(scratchWords == 0 ? " " : "\(scratchWords) word\(scratchWords == 1 ? "" : "s")")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(palette.ink3)
            }
            .padding(.horizontal, HQNoteMetrics.pad)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
    }

    private func sectionHeader(_ section: HQBoardSection) -> some View {
        HStack(spacing: 6) {
            Text(section.title)
                .font(HQNoteFont.label)
                .foregroundStyle(section.kind == .waiting ? palette.accent : palette.ink2)
            Text("\(section.tasks.count)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(palette.ink3)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, HQNoteMetrics.pad)
        .padding(.top, 12)
        .padding(.bottom, 3)
        .accessibilityAddTraits(.isHeader)
    }

    private func dayHeading(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = TimeZone(identifier: "America/Toronto")
        formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return formatter.string(from: date)
    }

    private func submit(forAgents: Bool) async {
        let text = draft
        guard HQBoard.addFields(text, forAgents: forAgents) != nil else { return }
        draft = ""
        await board.create(text, forAgents: forAgents)
        if board.statusLine.isEmpty {
            addNote = forAgents ? "Sent to agents" : "Added to Inbox"
        }
    }
}

private struct HQTaskRow: View {
    let task: HQOpenTask
    @ObservedObject var board: HQBoardService
    @Binding var answers: [String: String]
    @Environment(\.hqPalette) private var p
    @State private var hover = false
    @FocusState private var answerFocused: Bool

    private var working: Bool { board.busyTaskID == task.id }
    private var agentName: String? { task.claimed_by.flatMap { board.agentNames[$0] } }
    private var forAgents: Bool { task.agent_executable == true }
    private var canSend: Bool { !forAgents && (task.status == "inbox" || task.status == "ready") }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                check
                    .help("Mark as done")
                    .accessibilityLabel("Done: \(task.title)")
                Button { board.openOnWeb(task) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.title)
                            .font(.system(size: 13))
                            .foregroundStyle(p.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if let subtitle {
                            subtitle
                                .font(.system(size: 11.5))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open in HQ")
                trailing
                    .frame(minHeight: 24)
            }
            if task.status == "blocked" {
                HStack(spacing: 8) {
                    TextField("Answer", text: answerBinding)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(p.ink)
                        .focused($answerFocused)
                    Button("Send") { Task { await board.answer(task, text: answers[task.id] ?? "") } }
                        .buttonStyle(HQNoteButtonStyle(kind: .primary, compact: true))
                        .disabled(board.busyTaskID != nil)
                }
                .padding(.leading, 36)
            }
            if task.status == "review" {
                HStack(spacing: 8) {
                    Button("Approve") { Task { await board.decide(task, approve: true) } }
                        .buttonStyle(HQNoteButtonStyle(kind: .primary, compact: true))
                    Button("Reject") { Task { await board.decide(task, approve: false) } }
                        .buttonStyle(HQNoteButtonStyle(kind: .secondary, compact: true))
                }
                .disabled(board.busyTaskID != nil)
                .padding(.leading, 36)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hover ? p.secondaryFill.opacity(0.7) : .clear))
        .padding(.horizontal, 6)
        .onHover { hover = $0 }
    }

    private var check: some View {
        Button { Task { await board.complete(task) } } label: {
            ZStack {
                Circle()
                    .strokeBorder(hover ? p.ink2 : p.ink3, lineWidth: 1.5)
                if hover {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(p.ink3)
                }
            }
            .frame(width: 17, height: 17)
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(board.busyTaskID != nil)
    }

    @ViewBuilder private var trailing: some View {
        if working {
            ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 24, height: 24)
        } else if hover && canSend {
            Button { Task { await board.sendToAgent(task) } } label: {
                Label("Agent", systemImage: "sparkle").labelStyle(HQSparkleLabel())
            }
            .buttonStyle(HQNoteButtonStyle(kind: .secondary, compact: true))
            .fixedSize()
            .padding(.top, 1)
            .help("Send to an agent")
        } else if task.status == "in_progress", agentName != nil || task.claimed_by != nil {
            liveDot.frame(width: 24, height: 24).help("An agent is working on this")
        } else if forAgents {
            Image(systemName: "sparkle")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(p.ink3)
                .frame(width: 24, height: 24)
                .help("For agents")
        }
    }

    private var liveDot: some View {
        ZStack {
            Circle().fill(p.accent.opacity(0.28)).frame(width: 11, height: 11)
            Circle().fill(p.accent).frame(width: 6, height: 6)
        }
        .frame(width: 11, height: 11)
        .accessibilityHidden(true)
    }

    private var subtitle: Text? {
        var parts: [Text] = []
        if let due = dueLine(task.deadline) {
            parts.append(Text(due.text).foregroundStyle(due.overdue ? p.danger : p.ink2))
        }
        switch task.status {
        case "blocked":
            if let question = task.blocker?.question, !question.isEmpty {
                parts.append(Text("Needs an answer: \(question)").foregroundStyle(p.accent))
            } else {
                let reason = task.blocker?.reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let line = reason.isEmpty ? "Blocked" : (reason.lowercased().hasPrefix("blocked") ? reason : "Blocked: \(reason)")
                parts.append(Text(line).foregroundStyle(p.accent))
            }
        case "review":
            parts.append(Text("Ready for review").foregroundStyle(p.accent))
        case "in_progress":
            let progress = task.progress?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let name = agentName {
                if let progress, !progress.isEmpty {
                    parts.append(Text("\(Text(name).fontWeight(.semibold))  \(progress)").foregroundStyle(p.ink2))
                } else {
                    parts.append(Text("\(Text(name).fontWeight(.semibold)) is on it").foregroundStyle(p.ink2))
                }
            } else if let progress, !progress.isEmpty {
                parts.append(Text(progress).foregroundStyle(p.ink2))
            }
        default:
            break
        }
        guard var out = parts.first else { return nil }
        for part in parts.dropFirst() {
            out = Text("\(out)\(Text("  ·  ").foregroundStyle(p.ink3))\(part)")
        }
        return out
    }

    private func dueLine(_ raw: String?) -> (text: String, overdue: Bool)? {
        guard let raw, let at = HQDue.date(raw) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto") ?? .current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: at)
        let days = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        if at < now, days != 0 { return ("Overdue", true) }
        if days == 0 { return ("Due today", false) }
        if days == 1 { return ("Due tomorrow", false) }
        let formatter = DateFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.locale = .autoupdatingCurrent
        if days <= 6 {
            formatter.setLocalizedDateFormatFromTemplate("EEEE")
            return ("Due \(formatter.string(from: at))", false)
        }
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return ("Due \(formatter.string(from: at))", false)
    }

    private var answerBinding: Binding<String> {
        Binding(get: { answers[task.id] ?? "" }, set: { answers[task.id] = $0 })
    }
}

private enum HQDue {
    static func date(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}
