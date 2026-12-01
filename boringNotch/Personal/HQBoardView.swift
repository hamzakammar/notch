//
//  HQBoardView.swift
//  boringNotch
//
//  The HQ tab: the same list as the HQ note, with complete, create, answer,
//  and approve. Scratch stays on this Mac and is never sent.
//

import Defaults
import SwiftUI

struct HQBoardView: View {
    @ObservedObject var board = HQBoardService.shared
    @Default(.hqScratch) private var scratch
    @State private var draft = ""
    @State private var answers: [String: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                addRow
                if let commitment = board.commitment {
                    Text(commitment)
                        .font(HQType.status)
                        .foregroundStyle(HQColor.text2)
                        .lineLimit(1)
                }
                if let briefing = board.briefingText, !briefing.isEmpty {
                    DisclosureGroup {
                        Text(briefing)
                            .font(HQType.body)
                            .foregroundStyle(HQColor.text2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    } label: {
                        Text("Briefing")
                            .font(HQType.label)
                            .foregroundStyle(HQColor.text3)
                    }
                    .tint(HQColor.text3)
                }
                ForEach(board.sections) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.title)
                            .font(HQType.label)
                            .foregroundStyle(HQColor.text3)
                            .tracking(0.4)
                        VStack(spacing: 0) {
                            ForEach(Array(section.tasks.enumerated()), id: \.element.id) { index, task in
                                if index > 0 {
                                    Rectangle()
                                        .fill(HQColor.hairline)
                                        .frame(height: 1)
                                        .padding(.leading, 28)
                                }
                                taskRow(task)
                            }
                        }
                        .padding(.vertical, 4)
                        .background(HQColor.grouped, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(HQColor.hairline, lineWidth: 1)
                        }
                    }
                }
                scratchBlock
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        .background(HQColor.bg)
        .onAppear { Task { await board.refresh() } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !board.header.isEmpty {
                Text(board.header)
                    .font(HQType.body)
                    .foregroundStyle(HQColor.text2)
            }
            if let name = board.principalName {
                Text(name)
                    .font(HQType.status)
                    .foregroundStyle(HQColor.text3)
            }
            if board.agentsPaused {
                Text("Agents paused")
                    .font(HQType.status)
                    .foregroundStyle(HQColor.warn)
            }
            if !board.statusLine.isEmpty {
                Text(board.statusLine)
                    .font(HQType.body)
                    .foregroundStyle(HQColor.danger)
                    .textSelection(.enabled)
            }
        }
    }

    private var addRow: some View {
        HStack(spacing: 8) {
            TextField("Add a to-do", text: $draft)
                .textFieldStyle(.plain)
                .modifier(HQField())
                .frame(maxWidth: .infinity)
                .onSubmit { Task { await submit(forAgents: false) } }
            Button("Inbox") { Task { await submit(forAgents: false) } }
                .buttonStyle(HQButtonStyle(kind: .primary))
            Button("Agent") { Task { await submit(forAgents: true) } }
                .buttonStyle(HQButtonStyle(kind: .secondary))
        }
    }

    private var scratchBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Scratch")
                .font(HQType.label)
                .foregroundStyle(HQColor.text3)
                .tracking(0.4)
            TextEditor(text: $scratch)
                .font(HQType.body)
                .foregroundStyle(HQColor.text)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 72, maxHeight: 96)
                .padding(8)
                .background(HQColor.elevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(HQColor.hairlineStrong, lineWidth: 1)
                }
            Text("Scratch stays on this Mac.")
                .font(HQType.status)
                .foregroundStyle(HQColor.text3)
        }
    }

    private func taskRow(_ task: HQOpenTask) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    Task { await board.complete(task) }
                } label: {
                    Image(systemName: "circle")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(HQColor.status(task.status))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(board.busyTaskID != nil)
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        board.openOnWeb(task)
                    } label: {
                        Text(task.title)
                            .font(HQType.title)
                            .foregroundStyle(HQColor.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    noteLine(task)
                }
                Spacer(minLength: 4)
                if task.status == "inbox" || (task.status == "ready" && task.agent_executable != true) {
                    Button("Agent") { Task { await board.sendToAgent(task) } }
                        .buttonStyle(HQButtonStyle(kind: .secondary, compact: true))
                        .disabled(board.busyTaskID != nil)
                }
            }
            if task.status == "blocked" {
                HStack(spacing: 8) {
                    TextField("Answer", text: answerBinding(task.id))
                        .textFieldStyle(.plain)
                        .modifier(HQField())
                        .frame(maxWidth: .infinity)
                    Button("Send") { Task { await board.answer(task, text: answers[task.id] ?? "") } }
                        .buttonStyle(HQButtonStyle(kind: .primary, compact: true))
                        .disabled(board.busyTaskID != nil)
                }
                .padding(.leading, 30)
            }
            if task.status == "review" {
                HStack(spacing: 8) {
                    Button("Approve") { Task { await board.decide(task, approve: true) } }
                        .buttonStyle(HQButtonStyle(kind: .primary, compact: true))
                    Button("Reject") { Task { await board.decide(task, approve: false) } }
                        .buttonStyle(HQButtonStyle(kind: .danger, compact: true))
                }
                .disabled(board.busyTaskID != nil)
                .padding(.leading, 30)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func noteLine(_ task: HQOpenTask) -> some View {
        let note = HQBoard.rowNote(
            for: task,
            today: board.day,
            now: Date(),
            agentName: task.claimed_by.flatMap { board.agentNames[$0] }
        )
        return Group {
            if !note.isEmpty {
                Text(note)
                    .font(HQType.body)
                    .foregroundStyle(HQColor.text2)
                    .lineLimit(2)
            }
        }
    }

    private func answerBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { answers[id] ?? "" },
            set: { answers[id] = $0 }
        )
    }

    private func submit(forAgents: Bool) async {
        let text = draft
        guard HQBoard.addFields(text, forAgents: forAgents) != nil else { return }
        draft = ""
        await board.create(text, forAgents: forAgents)
    }
}
