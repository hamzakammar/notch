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
            VStack(alignment: .leading, spacing: 8) {
                if !board.header.isEmpty {
                    Text(board.header)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let name = board.principalName {
                    Text(name)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if board.agentsPaused {
                    Text("Agents paused")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if !board.statusLine.isEmpty {
                    Text(board.statusLine)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
                addRow
                if let commitment = board.commitment {
                    Text(commitment)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let briefing = board.briefingText, !briefing.isEmpty {
                    DisclosureGroup("Briefing") {
                        Text(briefing)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.85))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                ForEach(board.sections) { section in
                    Text(section.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(section.tasks) { task in
                        taskRow(task)
                    }
                }
                Text("Scratch")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextEditor(text: $scratch)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 56, maxHeight: 56)
                    .padding(4)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                Text("Scratch stays on this Mac.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .onAppear { Task { await board.refresh() } }
    }

    private var addRow: some View {
        HStack(spacing: 6) {
            TextField("Add a to-do", text: $draft)
                .textFieldStyle(.plain)
                .font(.callout)
                .onSubmit { Task { await submit(forAgents: false) } }
            Button("Inbox") { Task { await submit(forAgents: false) } }
                .buttonStyle(.plain)
                .font(.caption)
            Button("Agent") { Task { await submit(forAgents: true) } }
                .buttonStyle(.plain)
                .font(.caption)
        }
    }

    private func taskRow(_ task: HQOpenTask) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 6) {
                Button {
                    Task { await board.complete(task) }
                } label: {
                    Image(systemName: "circle")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .disabled(board.busyTaskID != nil)
                VStack(alignment: .leading, spacing: 1) {
                    Button {
                        board.openOnWeb(task)
                    } label: {
                        Text(task.title)
                            .font(.callout)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    noteLine(task)
                }
                if task.status == "inbox" || (task.status == "ready" && task.agent_executable != true) {
                    Button("Agent") { Task { await board.sendToAgent(task) } }
                        .buttonStyle(.plain)
                        .font(.caption2)
                        .disabled(board.busyTaskID != nil)
                }
            }
            if task.status == "blocked" {
                HStack(spacing: 6) {
                    TextField("Answer", text: answerBinding(task.id))
                        .textFieldStyle(.plain)
                        .font(.caption)
                    Button("Send") { Task { await board.answer(task, text: answers[task.id] ?? "") } }
                        .buttonStyle(.plain)
                        .font(.caption2)
                        .disabled(board.busyTaskID != nil)
                }
            }
            if task.status == "review" {
                HStack(spacing: 8) {
                    Button("Approve") { Task { await board.decide(task, approve: true) } }
                    Button("Reject") { Task { await board.decide(task, approve: false) } }
                }
                .buttonStyle(.plain)
                .font(.caption2)
                .disabled(board.busyTaskID != nil)
            }
        }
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
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
