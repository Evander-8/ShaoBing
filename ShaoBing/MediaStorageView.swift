import SwiftUI

private extension MediaKind {
    var title: String {
        switch self {
        case .avatar: "头像"
        case .sticker: "表情"
        case .post: "正文图片"
        }
    }
}

struct MediaStorageView: View {
    @State private var usage: [MediaKind: Int] = [:]
    @State private var pending: MediaKind?
    @State private var clearing = false
    @State private var failed = false

    private func formatted(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
    }

    var body: some View {
        List {
            Section {
                LabeledContent("磁盘缓存合计") {
                    if usage.isEmpty { ProgressView() }
                    else { Text(formatted(usage.values.reduce(0, +))) }
                }
            } footer: {
                Text("每类缓存独立管理，超过上限时会自动移除较久未使用的图片。清理后，浏览时会按需重新加载。")
            }
            ForEach(MediaKind.allCases, id: \.self) { kind in
                Section(kind.title) {
                    LabeledContent("已使用", value: usage[kind].map(formatted) ?? "—")
                    LabeledContent("容量上限", value: formatted(kind.diskLimit))
                    Button("清理\(kind.title)缓存", role: .destructive) { pending = kind }
                        .disabled(clearing || usage[kind] == nil)
                }
            }
        }
        .navigationTitle("图片缓存")
        .task { usage = await MediaDiskCache.shared.usage() }
        .refreshable { usage = await MediaDiskCache.shared.usage() }
        .confirmationDialog("清理\(pending?.title ?? "")缓存？", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { kind in
            Button("清理", role: .destructive) {
                clearing = true
                Task {
                    let success = await PostImageStore.shared.clear(kind)
                    usage = await MediaDiskCache.shared.usage()
                    clearing = false
                    failed = !success
                }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("缓存清理失败，请稍后重试", isPresented: $failed) {
            Button("好", role: .cancel) {}
        }
    }
}
