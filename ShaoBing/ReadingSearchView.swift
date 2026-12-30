import SwiftUI

struct ReadingSearchView: View {
    let detail: TopicDetail
    let pages: ReadingPages
    let select: (ReadingMatch) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.conservePower) private var conservePower
    @Environment(\.scenePhase) private var scenePhase
    @State private var query = ""
    @State private var matches: [ReadingMatch] = []
    @State private var next = 1
    @State private var searched = false
    @State private var failure: String?
    @State private var run: UUID?
    @State private var scanAll = false

    private var more: Bool { !detail.repliesLoginRequired && next <= detail.totalPages }
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("标题、正文、回复或作者", text: $query)
                            .submitLabel(.search)
                            .onSubmit { search() }
                            .onChange(of: query) { _, _ in
                                run = nil
                                matches = []
                                searched = false
                                failure = nil
                            }
                        Button("搜索") { search() }.buttonStyle(.borderless).disabled(term.isEmpty || run != nil)
                    }
                } footer: {
                    Text(detail.repliesLoginRequired ? "登录后可搜索回复" : "先搜索主帖与当前页，包含折叠回复。可按需继续搜索其他页。")
                }
                if searched {
                    Section {
                        if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                        if let _ = run {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("搜索第 \(min(next, detail.totalPages)) 页…")
                                Spacer()
                                Button("停止") { run = nil }.buttonStyle(.borderless)
                            }
                        } else if more {
                            Button("继续搜索第 \(next) 页") { start(all: false) }
                            if !conservePower, next < detail.totalPages {
                                Button("搜索所有剩余页") { start(all: true) }
                            }
                        }
                        if matches.isEmpty { Text(more ? "已查页面暂无匹配" : "未找到匹配内容").foregroundStyle(.secondary) }
                        ForEach(matches) { match in
                            Button {
                                run = nil
                                dismiss()
                                select(match)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(match.floor == 0 ? "主帖 · \(match.author)" : "第 \(match.page) 页 · #\(match.floor) · \(match.author)")
                                        .font(.caption.weight(.semibold)).foregroundStyle(Color.biscuit)
                                    Text(match.excerpt).font(.subheadline).lineLimit(3).foregroundStyle(.primary)
                                }
                            }
                        }
                    } header: { Text("找到 \(matches.count) 条") }
                }
            }
            .navigationTitle("帖内搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { run = nil; dismiss() }
                }
            }
            .task(id: run) { if let run { await scan(run) } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { run = nil } }
        }
    }

    private func search() {
        guard !term.isEmpty, run == nil else { return }
        failure = nil
        searched = true
        matches = ReadingMatch.find(term, in: detail)
        next = detail.currentPage == 1 ? 2 : 1
    }

    private func start(all: Bool) {
        failure = nil
        scanAll = all
        run = UUID()
    }

    private func scan(_ id: UUID) async {
        defer { if run == id { run = nil } }
        do {
            while more, id == run, !Task.isCancelled {
                let page = try await pages.page(next)
                guard id == run, !Task.isCancelled else { return }
                guard !page.repliesLoginRequired else { throw URLError(.userAuthenticationRequired) }
                matches += ReadingMatch.find(term, in: page, includeBody: false)
                next += 1
                if next == detail.currentPage { next += 1 }
                if !scanAll || conservePower { break }
            }
        } catch {
            if id == run, !Task.isCancelled { failure = Community.friendlyError(error) }
        }
    }
}
