import SwiftUI

struct ComposerAttachments: View {
    let text: String
    let uploads: ComposerUploads
    let busy: Bool
    let retry: (UUID) -> Void
    let replace: (NSRange, String) -> Void
    @State private var dragID = UUID()
    @State private var target: Int?

    var body: some View {
        if busy {
            VStack(alignment: .leading, spacing: 4) {
                Text("图片处理进度 \(uploads.completed)/\(uploads.total)").font(.caption.monospacedDigit())
                ProgressView(value: Double(uploads.completed), total: Double(max(1, uploads.total)))
                ScrollViewReader { reader in
                    let items = uploads.activeItems
                    uploadItems(items)
                        .onChange(of: uploads.completed) { _, index in
                            if items.indices.contains(index) { reader.scrollTo(items[index].id, anchor: .center) }
                        }
                }
            }
            .padding(.top, 6)
        } else {
            if !uploads.failures.isEmpty { uploadItems(uploads.failures) }
            if text.contains("![") { photos(ComposerMarkdown(text)) }
        }
    }

    private func uploadItems(_ items: [ComposerUploads.Item]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(items) { item in
                    HStack(spacing: 6) {
                        if let thumbnail = item.thumbnail { thumbnailView(thumbnail) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("第 \(item.number) 张 · \(item.status)").font(.caption.weight(.medium))
                            if let error = item.error {
                                Text(error).foregroundStyle(.red).font(.caption2).lineLimit(2).frame(width: 164, alignment: .leading)
                            } else if item.markdown != nil {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            } else if item.thumbnail != nil { ProgressView().controlSize(.mini) }
                        }
                        if item.error != nil && !busy {
                            Button("重试") { retry(item.id) }.font(.footnote.weight(.medium)).frame(minHeight: 44)
                            Button { uploads.dismiss(item.id) } label: { Image(systemName: "xmark.circle.fill").frame(width: 32, height: 44) }
                                .accessibilityLabel("移除失败项")
                        }
                    }
                    .padding(6).background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                }
            }.padding(.vertical, 4)
        }
    }

    @ViewBuilder private func photos(_ document: ComposerMarkdown) -> some View {
        if !document.images.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(document.images.indices, id: \.self) { index in
                        let photo = document.images[index]
                        let preview = uploads.previews[photo.url.absoluteString]
                        HStack(spacing: 5) {
                            if let preview { thumbnailView(preview) }
                            else { Image(systemName: "photo").frame(width: 32) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("图 \(index + 1)").font(.caption.weight(.medium))
                                Text(preview == nil ? (photo.alt.isEmpty ? photo.url.lastPathComponent : photo.alt) : "已上传")
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 68, alignment: .leading)
                            }
                        }
                        .padding(5)
                        .background(target == index ? Color.biscuit.opacity(0.3) : Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        .draggable("\(dragID.uuidString):\(index)")
                        .dropDestination(for: String.self) { strings, _ in
                            guard let token = strings.first, token.hasPrefix(dragID.uuidString + ":"),
                                  let from = Int(token.dropFirst(dragID.uuidString.count + 1)),
                                  let edit = document.moveImage(from: from, to: index) else { return false }
                            replace(edit.range, edit.replacement)
                            return true
                        } isTargeted: { active in
                            if active { target = index } else if target == index { target = nil }
                        }
                        .accessibilityAction(named: "向前移动") {
                            if let edit = document.moveImage(from: index, to: index - 1) { replace(edit.range, edit.replacement) }
                        }
                        .accessibilityAction(named: "向后移动") {
                            if let edit = document.moveImage(from: index, to: index + 1) { replace(edit.range, edit.replacement) }
                        }
                    }
                    if document.images.count > 1 { Text("长按拖动排序").font(.caption).foregroundStyle(.secondary) }
                }.padding(.top, 5)
            }
            .onChange(of: text) { dragID = UUID() }
        }
    }

    private func thumbnailView(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().scaledToFill().frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
