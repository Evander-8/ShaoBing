import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct TopicOptions: View {
    let config: TopicComposerConfig
    @Binding var forumID: String
    @Binding var privateReplies: Bool
    @Binding var replyOrder: String

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("版块", selection: $forumID) {
                    ForEach(config.forums) { Text($0.label).tag($0.value) }
                }
            } label: {
                Label(config.forums.first { $0.value == forumID }?.label ?? "选择版块", systemImage: "square.grid.2x2")
                    .lineLimit(1)
                    .padding(.horizontal, 12).frame(height: 34)
                    .background(Color.biscuit.opacity(0.12), in: Capsule())
            }
            Spacer(minLength: 0)
            if !config.replyOrders.isEmpty {
                Menu {
                    Picker("回复排序", selection: $replyOrder) {
                        ForEach(config.replyOrders) { Text($0.label).tag($0.value) }
                    }
                } label: {
                    Label(replyOrder == "1" ? "倒序" : "顺序", systemImage: "arrow.up.arrow.down")
                        .frame(minHeight: 34)
                }
                .accessibilityLabel("回复排序")
                .accessibilityValue(config.replyOrders.first { $0.value == replyOrder }?.label ?? "")
            }
            Button { privateReplies.toggle() } label: {
                Label("仅楼主可见", systemImage: privateReplies ? "lock.fill" : "lock.open")
                    .foregroundStyle(privateReplies ? Color.white : .secondary)
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(privateReplies ? Color.biscuit : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
            }
            .accessibilityLabel("回复仅楼主可见")
            .accessibilityAddTraits(privateReplies ? .isSelected : [])
        }
        .font(.footnote.weight(.medium))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

private struct ComposerExit: ViewModifier {
    let changed: Bool
    let busy: Bool
    let draftMessage: String?
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(changed || busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if changed { asking = true } else { dismiss() }
                    }
                    .disabled(busy)
                }
            }
            .alert(draftMessage == nil ? "放弃未保存的修改？" : "退出编辑？", isPresented: $asking) {
                Button("继续编辑", role: .cancel) {}
                if draftMessage != nil {
                    Button("退出") { dismiss() }
                } else {
                    Button("放弃修改", role: .destructive) { dismiss() }
                }
            } message: { Text(draftMessage ?? "退出后，本次修改将丢失。") }
    }
}

extension View {
    func composerExit(changed: Bool, busy: Bool, draftMessage: String? = nil) -> some View {
        modifier(ComposerExit(changed: changed, busy: busy, draftMessage: draftMessage))
    }
}

final class ComposerTextView: UITextView {
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
    var pastePhotos: (([ComposerPhotoSource]) -> Void)?

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), isEditable, pastePhotos != nil, UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if let pastePhotos, isEditable, UIPasteboard.general.hasImages {
            let providers = UIPasteboard.general.itemProviders.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
            if !providers.isEmpty {
                pastePhotos(providers.map(ComposerPhotoSource.paste))
                return
            }
        }
        super.paste(sender)
    }
}

@MainActor final class ComposerInput: NSObject, UITextViewDelegate {
    weak var view: UITextView?
    var binding: Binding<String>?

    func textViewDidChange(_ textView: UITextView) {
        if textView.markedTextRange == nil { binding?.wrappedValue = textView.text }
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        textViewDidChange(textView)
    }

    func replace(_ range: NSRange, with value: String, selection: NSRange? = nil) {
        let inserted = NSRange(location: range.location, length: value.utf16.count)
        let next = selection.map { NSRange(location: range.location + $0.location, length: $0.length) }
            ?? NSRange(location: NSMaxRange(inserted), length: 0)
        edit(range, value: value, next: next)
    }

    private func edit(_ range: NSRange, value: String, next: NSRange) {
        guard let view, NSMaxRange(range) <= view.textStorage.length else { return }
        let previous = (view.textStorage.string as NSString).substring(with: range)
        let cursor = view.selectedRange
        let inverse = NSRange(location: range.location, length: value.utf16.count)
        view.undoManager?.registerUndo(withTarget: self) { target in
            target.edit(inverse, value: previous, next: cursor)
        }
        let replacement = NSAttributedString(string: value, attributes: view.typingAttributes)
        view.textStorage.replaceCharacters(in: range, with: replacement)
        view.selectedRange = next
        textViewDidChange(view)
        view.scrollRangeToVisible(next)
    }

    func insert(_ value: String, newLine: Bool = false) {
        guard let view else { return }
        view.unmarkText()
        let range = view.selectedRange
        let needsBreak = newLine && !lineStart(view, range)
        replace(range, with: (needsBreak ? "\n" : "") + value)
    }

    func insertPhoto(_ markdown: String, previous: String?, next: String?) {
        guard let view else { return }
        let text = view.text as NSString
        if next != nil || previous != nil {
            let images = ComposerMarkdown(text as String).images
            if let next, let photo = images.first(where: { text.substring(with: $0.range) == next }) {
                replace(NSRange(location: photo.range.location, length: 0), with: markdown + "\n")
                return
            }
            if let previous, let photo = images.last(where: { text.substring(with: $0.range) == previous }) {
                let end = NSMaxRange(photo.range)
                let hasBreak = end < text.length && text.character(at: end) == 10
                replace(NSRange(location: end + (hasBreak ? 1 : 0), length: 0), with: (hasBreak ? "" : "\n") + markdown + "\n")
                return
            }
        }
        insert(markdown + "\n", newLine: true)
    }

    func apply(_ format: ComposerFormat) {
        guard let textView = view else { return }
        textView.becomeFirstResponder()
        textView.unmarkText()
        let range = textView.selectedRange
        let result = format.insertion(for: (textView.text as NSString).substring(with: range), atLineStart: lineStart(textView, range))
        replace(range, with: result.replacement, selection: result.selection)
    }

    private func lineStart(_ view: UITextView, _ range: NSRange) -> Bool {
        range.location == 0 || (view.text as NSString).character(at: range.location - 1) == 10
    }

    func undo(redo: Bool) {
        guard let view else { return }
        view.unmarkText()
        if redo { view.undoManager?.redo() } else { view.undoManager?.undo() }
        textViewDidChange(view)
        view.scrollRangeToVisible(view.selectedRange)
    }
}

private struct ComposerBody: UIViewRepresentable {
    @Binding var text: String
    let input: ComposerInput
    let pastePhotos: (([ComposerPhotoSource]) -> Void)?

    func makeUIView(context: Context) -> ComposerTextView {
        let view = ComposerTextView()
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 14, left: 10, bottom: 14, right: 10)
        view.keyboardDismissMode = .interactive
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.accessibilityLabel = "正文"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = input
        input.view = view
        return view
    }

    func updateUIView(_ view: ComposerTextView, context: Context) {
        view.pastePhotos = pastePhotos
        input.binding = $text
        if view.markedTextRange == nil && view.text != text {
            view.text = text
            view.selectedRange = NSRange(location: text.utf16.count, length: 0)
            view.undoManager?.removeAllActions()
        }
    }
}

struct SharedComposer<Header: View, Footer: View>: View {
    @Binding var text: String
    var title: Binding<String>? = nil
    @Binding var uploading: Bool
    let forumID: Int
    let config: TopicComposerConfig
    var topicAuthor: String = ""
    @ViewBuilder let header: () -> Header
    @ViewBuilder let footer: () -> Footer

    @State private var input = ComposerInput()
    @State private var previewing = false
    @State private var showStickers = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var quality: ComposerQuality = .standard
    @State private var knownStickers: [String: StickerItem] = [:]
    @State private var uploads = ComposerUploads()
    @State private var fullscreen = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 12) {
                    header()
                    editor(height: max(160, geometry.size.height - (title == nil ? 104 : 148)))
                    footer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.paper)
        .safeAreaInset(edge: .bottom, spacing: 0) { toolbar }
        .sheet(isPresented: $showStickers) {
            StickerPickerSheet(forumID: forumID) { item in
                knownStickers[item.id] = item
                previewing = false
                input.insert(item.markdown)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            selectedPhotos = []
            enqueue(items.map(ComposerPhotoSource.picker))
        }
        .fullScreenCover(isPresented: $fullscreen) {
            NavigationStack {
                preview
                    .navigationTitle(title?.wrappedValue.isEmpty == false ? title?.wrappedValue ?? "" : "全文预览")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { fullscreen = false }
                        }
                    }
            }
        }
    }

    private var preview: some View {
        ReplyPreviewView(text: text, forumID: forumID, knownStickers: $knownStickers, localImages: uploads.previews) { range in
            input.replace(range, with: "")
        }
    }

    private func editor(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                TextField("请输入主题标题", text: title, axis: .vertical)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1...3)
                    .padding(15)
                    .focused($titleFocused)
                    .submitLabel(.next)
                    .onSubmit { previewing = false; input.view?.becomeFirstResponder() }
                Divider().padding(.horizontal, 15)
            }
            ZStack(alignment: .topLeading) {
                if text.isEmpty && !previewing {
                    Text(title == nil ? "写下你的回复…" : "写下你的想法、经验或问题…")
                        .foregroundStyle(.tertiary).padding(15).allowsHitTesting(false)
                }
                ComposerBody(text: $text, input: input, pastePhotos: config.csrf.isEmpty || uploading ? nil : enqueue)
                    .opacity(previewing ? 0 : 1)
                    .accessibilityHidden(previewing)
                    .allowsHitTesting(!previewing && !uploading)
                if previewing { preview }
            }
            .frame(height: height)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func endEditing() {
        titleFocused = false
        input.view?.resignFirstResponder()
    }

    private var toolbar: some View {
        VStack(spacing: 0) {
            Divider()
            if !previewing {
                ComposerAttachments(text: text, uploads: uploads, busy: uploading, retry: { upload([$0]) }) { range, replacement in
                    guard input.view?.text == text else { return }
                    input.replace(range, with: replacement)
                }
            }
            HStack(spacing: 4) {
                tool("撤销", "arrow.uturn.backward") { previewing = false; input.undo(redo: false) }
                tool("重做", "arrow.uturn.forward") { previewing = false; input.undo(redo: true) }
                if !topicAuthor.isEmpty {
                    Button("@楼主") {
                        previewing = false
                        let mention = "@\(topicAuthor) "
                        if !text.contains(mention) { input.insert(mention) }
                    }
                    .font(.footnote.weight(.medium))
                }
                Spacer(minLength: 0)
                Text("\(text.count) 字").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button {
                    endEditing()
                    previewing.toggle()
                } label: {
                    Label(previewing ? "编辑" : "预览", systemImage: previewing ? "pencil" : "eye")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Color.biscuit.opacity(0.12), in: Capsule())
                }
                if previewing {
                    tool("全屏预览", "arrow.up.left.and.arrow.down.right") { endEditing(); fullscreen = true }
                } else {
                    tool("收起键盘", "keyboard.chevron.compact.down") { endEditing() }
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .disabled(uploading)
            if !previewing {
                HStack(spacing: 6) {
                    tool("插入表情包", "face.smiling") { endEditing(); showStickers = true }
                    PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 5, selectionBehavior: .ordered, matching: .images) {
                        Group {
                            if uploading { ProgressView().tint(.white).controlSize(.small) }
                            else { Image(systemName: "photo.on.rectangle.angled") }
                        }
                        .frame(width: 40, height: 34)
                        .foregroundStyle(.white).background(Color.biscuit, in: Capsule())
                    }
                    .accessibilityLabel("上传图片")
                    .disabled(config.csrf.isEmpty)
                    Menu {
                        Picker("图片质量", selection: $quality) {
                            ForEach(ComposerQuality.allCases, id: \.self) { level in
                                if let mode = level.compression {
                                    Text("\(level.rawValue) · \(mode.pixels) px · \(Int((mode.quality * 100).rounded()))%").tag(level)
                                } else { Text(level.rawValue).tag(level) }
                            }
                        }
                        Text("每张最多 \(config.maxUploadMB) MB，动图保留原图")
                    } label: {
                        Text(quality.rawValue).font(.caption.weight(.medium))
                            .frame(width: 50, height: 34)
                            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                    }
                    .accessibilityLabel("图片质量")
                    .accessibilityValue(quality.rawValue)
                    Divider().frame(height: 20)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(ComposerFormat.allCases, id: \.self) { format in
                                tool(format.rawValue, format.symbol) { input.apply(format) }
                                    .foregroundStyle(.primary)
                                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
                .padding(.bottom, 6)
                .disabled(uploading)
            }
        }
        .padding(.horizontal, 10)
        .background(.bar)
    }

    private func tool(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: 38, height: 38).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func enqueue(_ sources: [ComposerPhotoSource]) {
        guard !sources.isEmpty, !uploading, !config.csrf.isEmpty else { return }
        upload(uploads.enqueue(sources))
    }

    private func upload(_ ids: [UUID]) {
        guard !uploading, !config.csrf.isEmpty else { return }
        endEditing()
        uploading = true
        Task { @MainActor in
            defer { uploading = false }
            await uploads.run(ids, quality: quality, maxMB: config.maxUploadMB) { photo in
                try await photo.upload(config: config, prefix: title == nil ? "reply" : "photo")
            } insert: { markdown, previous, next in
                input.insertPhoto(markdown, previous: previous, next: next)
            }
        }
    }
}
