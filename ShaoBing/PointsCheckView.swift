import SwiftUI

struct PointsCheckFormView: View {
    let userID: Int
    let mode: PointsViewKind

    @Environment(Reader.self) private var reader
    @State private var page: PointsCheckPage?
    @State private var loading = false
    @State private var submitting = false
    @State private var loadError: String?
    @State private var unitsText = "1"
    @State private var quantityText = "1"
    @State private var redeemCode = ""
    @State private var confirming = false
    @State private var submitResult: CheckSubmitResult?
    @State private var copiedCodes = false

    private var unitsValue: Int { Int(unitsText.filter(\.isNumber)) ?? 0 }
    private var quantityValue: Int { Int(quantityText.filter(\.isNumber)) ?? 0 }
    private var feeRate: Int { page?.feeRate ?? 5 }

    private var calc: (facePerUnit: Int, faceTotal: Int, feeTotal: Int, grandTotal: Int) {
        PointsCheckService.feeCalculation(units: unitsValue, quantity: quantityValue, ratePercent: feeRate)
    }

    private var canSubmitIssue: Bool {
        unitsValue >= 1 && unitsValue <= 1_000_000 && quantityValue >= 1 && quantityValue <= 100 && !(page?.csrf.isEmpty ?? true) && !submitting
    }

    private var canSubmitRedeem: Bool {
        !redeemCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !(page?.csrf.isEmpty ?? true) && !submitting
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard

                if loading && page == nil {
                    ProgressView("正在加载表单…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else if let loadError, page == nil {
                    ContentUnavailableView {
                        Label("表单加载失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("重试") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else if let page {
                    if !page.notes.isEmpty {
                        notesCard(page.notes)
                    }

                    if mode == .issue {
                        issueFormCard
                    } else {
                        redeemFormCard
                    }

                    if let submitResult {
                        resultCard(submitResult)
                    }

                    recordsCard(page)
                }
            }
            .padding(16)
        }
        .background(Color.surface)
        .refreshable { await load() }
        .task(id: mode) {
            submitResult = nil
            copiedCodes = false
            await load()
        }
        .alert(
            mode == .issue ? "确认生成积分支票？" : "确认提取该积分支票？",
            isPresented: $confirming
        ) {
            Button(mode == .issue ? "确认扣除 \(calc.grandTotal) 积分并生成" : "确认提取") {
                Task { await submit() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if mode == .issue {
                Text("生成 \(quantityValue) 份 × \(calc.facePerUnit) 积分（面额共 \(calc.faceTotal)），手续费 \(calc.feeTotal)，合计扣除 \(calc.grandTotal) 积分。兑换码仅显示一次。")
            } else {
                Text("将使用当前账号提交兑换码。")
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 12) {
            Image(systemName: mode == .issue ? "doc.badge.plus" : "ticket")
                .font(.title2)
                .foregroundStyle(Color.biscuit)
                .frame(width: 44, height: 44)
                .background(Color.biscuit.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(mode == .issue ? "生成积分支票" : "提取积分支票").font(.headline)
                Text(mode == .issue ? "原生提交，实时计算面额与手续费" : "粘贴兑换码或含编号整行即可提取")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func notesCard(_ notes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(notes, id: \.self) { note in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 12))
    }

    private var issueFormCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("每份面额（单位：1000 积分）").font(.subheadline.weight(.medium))
                TextField("1～1000000", text: $unitsText)
                    .keyboardType(.numberPad)
                    .padding(10)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hairline))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("生成份数（1～100）").font(.subheadline.weight(.medium))
                TextField("1～100", text: $quantityText)
                    .keyboardType(.numberPad)
                    .padding(10)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hairline))
            }

            VStack(spacing: 6) {
                feeRow("单份面额", "\(calc.facePerUnit) 积分")
                feeRow("支票总面额", "\(calc.faceTotal) 积分")
                feeRow("手续费（\(feeRate)%）", "\(calc.feeTotal) 积分")
                Divider().overlay(Color.hairline)
                feeRow("预计扣除", "\(calc.grandTotal) 积分", highlight: true)
            }
            .padding(12)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 10))

            Button {
                confirming = true
            } label: {
                Group {
                    if submitting {
                        ProgressView().tint(.white)
                    } else {
                        Text("生成支票")
                    }
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.biscuit)
            .disabled(!canSubmitIssue)
        }
        .padding(14)
        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 14))
    }

    private var redeemFormCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("支票兑换码").font(.subheadline.weight(.medium))
                TextField("粘贴兑换码或含编号的整行", text: $redeemCode, axis: .vertical)
                    .lineLimit(2...4)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hairline))
            }

            Button {
                confirming = true
            } label: {
                Group {
                    if submitting {
                        ProgressView().tint(.white)
                    } else {
                        Text("提取支票")
                    }
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.biscuit)
            .disabled(!canSubmitRedeem)
        }
        .padding(14)
        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 14))
    }

    private func resultCard(_ result: CheckSubmitResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(result.succeeded ? .green : .red)
                Text(result.message).font(.subheadline.weight(.medium))
            }
            if !result.codes.isEmpty {
                Text(result.codes.joined(separator: "\n"))
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 8))
                Button {
                    UIPasteboard.general.string = result.codes.joined(separator: "\n")
                    copiedCodes = true
                } label: {
                    Label(copiedCodes ? "已复制全部兑换码" : "一键复制兑换码",
                          systemImage: copiedCodes ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.biscuit)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((result.succeeded ? Color.green : Color.red).opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func recordsCard(_ page: PointsCheckPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(page.recordsTitle.isEmpty ? (mode == .issue ? "最近 20 条生成记录" : "最近 20 条提取记录") : page.recordsTitle)
                .font(.subheadline.weight(.semibold))
            if page.records.isEmpty {
                Text(page.emptyText.isEmpty ? "暂无记录" : page.emptyText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            } else {
                ForEach(page.records.indices, id: \.self) { idx in
                    Text(page.records[idx])
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                    if idx < page.records.count - 1 {
                        Divider().overlay(Color.hairline)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 14))
    }

    private func feeRow(_ label: String, _ value: String, highlight: Bool = false) -> some View {
        HStack {
            Text(label).font(highlight ? .subheadline.weight(.semibold) : .footnote)
                .foregroundStyle(highlight ? .primary : .secondary)
            Spacer()
            Text(value).font(highlight ? .subheadline.weight(.bold).monospacedDigit() : .footnote.monospacedDigit())
                .foregroundStyle(highlight ? Color.biscuit : .primary)
        }
    }

    @MainActor private func load() async {
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            let loaded = try await PointsCheckService.load(userID: userID, mode: mode)
            try Task.checkCancellation()
            page = loaded
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
        }
    }

    @MainActor private func submit() async {
        guard let current = page else { return }
        submitting = true
        copiedCodes = false
        defer { submitting = false }
        do {
            let result = try await PointsCheckService.submit(
                page: current,
                userID: userID,
                mode: mode,
                units: unitsValue,
                quantity: quantityValue,
                code: redeemCode
            )
            submitResult = result
            if result.succeeded {
                if mode == .redeem { redeemCode = "" }
                await reader.refreshAccount(syncWeb: false)
                await load()
            }
        } catch {
            submitResult = CheckSubmitResult(succeeded: false, message: "提交失败：\(error.localizedDescription)", codes: [])
        }
    }
}
