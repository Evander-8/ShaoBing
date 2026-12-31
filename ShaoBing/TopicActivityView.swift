import SwiftUI

struct TopicActivityView: View {
    let card: TopicActivity
    let topicID: Int
    let verify: () -> Void
    let vote: (TopicBallot, Set<String>, String) -> Void
    @Environment(Reader.self) private var reader
    @State private var expanded = false

    private var tint: Color {
        switch card.kind {
        case .packet: card.title.contains("讨论") ? .pink : .orange
        case .lottery: .biscuit
        case .basin: .purple
        case .resource: .green
        case .poll: .indigo
        }
    }

    private var symbol: String {
        switch card.kind {
        case .packet: "envelope.fill"
        case .lottery: "gift.fill"
        case .basin: "sparkles"
        case .resource: "checkmark.seal.fill"
        case .poll: "chart.bar.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(card.title, systemImage: symbol).font(.subheadline.bold()).foregroundStyle(tint)
                Spacer(minLength: 4)
                if !card.status.isEmpty { StatusChip(text: card.status, color: tint) }
            }
            if card.kind != .poll, !card.summary.isEmpty {
                Text(card.summary).font(.footnote.weight(.medium)).monospacedDigit()
            }
            if card.kind == .resource, card.rows.count == 2 {
                availability
            } else if card.kind != .poll || card.ballot == nil || reader.account.userID == nil {
                rows(card.rows)
            }
            ForEach(card.notes.indices, id: \.self) { index in
                Text(card.notes[index]).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !card.records.isEmpty {
                DisclosureGroup(card.kind == .lottery ? "中奖名单" : "最近 \(card.records.count) 票", isExpanded: $expanded) {
                    if expanded { rows(card.records) }
                }
                .font(.footnote.weight(.medium))
            }
            if card.kind == .resource || card.kind == .poll {
                TopicVoteControls(card: card, topicID: topicID, vote: vote)
            }
            if card.verificationRequired {
                Button("回复并完成人机验证", systemImage: "checkmark.shield", action: verify)
                    .font(.footnote.weight(.semibold)).buttonStyle(.borderless)
            }
        }
        .tint(tint)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.2), lineWidth: 1))
    }

    private var availability: some View {
        let counts = card.rows.map { Double($0.value.filter(\.isNumber)) ?? 0 }
        let total = counts[0] + counts[1]
        return VStack(spacing: 6) {
            HStack {
                Text("\(card.rows[0].label) \(card.rows[0].value)").foregroundStyle(.green)
                Spacer()
                Text("\(card.rows[1].label) \(card.rows[1].value)").foregroundStyle(.secondary)
            }
            .font(.footnote.weight(.semibold)).monospacedDigit()
            ProgressView(value: total > 0 ? counts[0] / total : 0).tint(.green)
                .accessibilityLabel("可用比例")
        }
    }

    private func rows(_ items: [TopicActivity.Row]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(item.label).font(.footnote.weight(.medium))
                        Spacer(minLength: 0)
                        Text(item.value).font(.footnote.weight(.semibold)).monospacedDigit().multilineTextAlignment(.trailing)
                    }
                    if let percent = item.percentage { ProgressView(value: percent, total: 100) }
                    if !item.note.isEmpty { Text(item.note).font(.caption).foregroundStyle(.secondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct TopicVoteControls: View {
    let card: TopicActivity
    let topicID: Int
    let vote: (TopicBallot, Set<String>, String) -> Void
    @Environment(Reader.self) private var reader
    @State private var selection: Set<String> = []
    @State private var reason = ""
    @State private var confirming = false
    @State private var showResults = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let ballot = card.ballot, reader.account.userID != nil {
                if ballot.isResource {
                    HStack(spacing: 8) { choices(ballot) }
                } else {
                    choices(ballot)
                }
                if ballot.requiresReason {
                    Text("选项和理由将公开回帖，理由至少 5 个字，空格不计。")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("投票理由", text: $reason, axis: .vertical).textFieldStyle(.roundedBorder)
                }
            }
            if card.kind == .poll, !card.summary.isEmpty {
                Text(card.summary).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { actions }
                VStack(alignment: .leading, spacing: 10) { actions }
            }
        }
        .sheet(isPresented: $showResults) {
            VoteResultsView(topicID: topicID, resource: card.kind == .resource)
        }
        .alert("确认提交投票？", isPresented: $confirming) {
            if let ballot = card.ballot {
                Button("确认投票") { vote(ballot, selection, reason) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let ballot = card.ballot { Text(confirmation(ballot)) }
        }
        .onChange(of: card.ballot, initial: true) { _, ballot in
            selection = ballot?.selected ?? []
            reason = ""
            confirming = false
        }
    }

    @ViewBuilder private var actions: some View {
        if let ballot = card.ballot {
            if reader.account.userID == nil {
                Button("登录后投票") { reader.openWeb("/login?redirect=/topic/\(topicID)") }.buttonStyle(.borderless)
            } else {
                Button(ballot.isResource ? "提交投票" : (ballot.selected.isEmpty ? "立即投票" : "修改投票")) { confirming = true }
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.borderedProminent)
                    .disabled(ballot.fields(selection: selection, reason: reason) == nil)
            }
        }
        if card.resultsAvailable || card.kind == .resource && !card.records.isEmpty {
            Button(card.kind == .resource ? "查看全部投票记录" : "查看结果") { showResults = true }
                .font(.footnote).buttonStyle(.borderless)
        }
    }

    private func confirmation(_ ballot: TopicBallot) -> String {
        let names = ballot.options.filter { selection.contains($0.id) }.map(\.label).joined(separator: "、")
        if ballot.isResource { return "你选择了「\(names)」。每个账号每帖限投一次，提交后不可修改。" }
        if ballot.requiresReason { return "将公开回帖\n\(names)\n\(reason)" }
        return ([names] + card.notes).joined(separator: "\n")
    }

    private func choices(_ ballot: TopicBallot) -> some View {
        ForEach(ballot.options) { option in
            let selected = selection.contains(option.id)
            Button {
                if !ballot.multiple { selection = [option.id] }
                else if selected { selection.remove(option.id) }
                else { selection.insert(option.id) }
            } label: {
                HStack {
                    Image(systemName: ballot.multiple ? (selected ? "checkmark.square.fill" : "square") : (selected ? "largecircle.fill.circle" : "circle"))
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    Text(option.label).foregroundStyle(.primary).multilineTextAlignment(.leading)
                }
                .font(.subheadline)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44, alignment: ballot.isResource ? .center : .leading)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

private struct VoteResultsView: View {
    let topicID: Int
    let resource: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [TopicActivity.Row] = []
    @State private var next: URL?
    @State private var loading = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.label)
                            Spacer()
                            Text(row.value).font(.subheadline.weight(.semibold)).monospacedDigit()
                        }
                        if let percent = row.percentage {
                            ProgressView(value: percent, total: 100).tint(.indigo).accessibilityLabel(row.label)
                        }
                        if !row.note.isEmpty { Text(row.note).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if loading {
                    ProgressView()
                } else if let failure {
                    Text(failure).foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }
                } else if next != nil {
                    Button("加载更多") { Task { await load() } }
                } else if rows.isEmpty {
                    Text("暂无投票记录").foregroundStyle(.secondary)
                }
            }
            .navigationTitle(resource ? "投票记录" : "投票结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { if rows.isEmpty { await load() } }
        }
    }

    @MainActor private func load() async {
        guard !loading else { return }
        loading = true
        failure = nil
        defer { loading = false }
        do {
            let page = try await TopicBallot.results(topicID: topicID, resource: resource, next: next)
            rows.append(contentsOf: page.rows)
            next = page.next
        } catch {
            if !Task.isCancelled { failure = Community.friendlyError(error) }
        }
    }
}
