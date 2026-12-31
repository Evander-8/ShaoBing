import SwiftUI

struct ReadingReplyRow: View {
    let reply: TopicReply
    let reference: Int?
    let isChild: Bool
    let childCount: Int
    let isExpanded: Bool
    let likeCount: Int
    let isLiked: Bool
    let isLiking: Bool
    let onToggleChildren: () -> Void
    let onReply: () -> Void
    let onLike: (() -> Void)?
    let onEdit: (() -> Void)?
    let onDelete: (() -> Void)?
    let onTapImage: (URL) -> Void
    let shareURL: URL
    let collapsed: Bool
    let onToggleBody: () -> Void
    let onFilter: () -> Void
    let onJump: (Int) -> Void

    @ViewBuilder private var actions: some View {
        Button(collapsed ? "展开本条" : "折叠本条", systemImage: collapsed ? "chevron.down" : "chevron.up", action: onToggleBody)
        Button("只看 \(reply.author)", systemImage: "person", action: onFilter)
        ShareLink(item: shareURL, subject: Text("回复 #\(reply.floor)"), message: Text("\(reply.author) · #\(reply.floor)")) {
            Label("分享楼层", systemImage: "square.and.arrow.up")
        }
        if let onEdit { Button("编辑回复", systemImage: "pencil", action: onEdit) }
        if let onDelete { Button("删除回复", systemImage: "trash", role: .destructive, action: onDelete) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Avatar(url: reply.avatar, name: reply.author, tint: .secondary, size: isChild ? 24 : 28)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(reply.author).font(.subheadline.weight(.semibold))
                        if reply.isOP {
                            Text("楼主")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(Color.pillTrack, in: RoundedRectangle(cornerRadius: 3.5))
                        }
                        if let floor = reference, floor != reply.floor {
                            Button(reply.replyRef.isEmpty ? "引用 #\(floor)" : reply.replyRef) { onJump(floor) }
                                .font(.caption)
                                .lineLimit(1)
                                .buttonStyle(.borderless)
                                .accessibilityLabel("定位到引用楼层 #\(floor)")
                        } else if !reply.replyRef.isEmpty {
                            Text(reply.replyRef).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(reply.time).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        if let reward = reply.reward {
                            ReplyRewardBadge(reward: reward)
                        }
                        Text("#\(reply.floor)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                    }
                }
            }

            if collapsed {
                Button("展开本条", systemImage: "chevron.down", action: onToggleBody)
                    .buttonStyle(.borderless).font(.caption)
            } else {
                ForEach(reply.blocks.indices, id: \.self) { index in
                    ContentBlockView(block: reply.blocks[index], onTapImage: onTapImage)
                }
            }

            HStack(spacing: 14) {
                if let onLike {
                    Button(action: onLike) {
                        HStack(spacing: 4) {
                            Image(systemName: isLiked ? "heart.fill" : "heart")
                                .foregroundStyle(isLiked ? Color.pink : Color.secondary)
                            if likeCount > 0 {
                                Text("\(likeCount)")
                                    .foregroundStyle(isLiked ? Color.pink : Color.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .font(.caption)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(isLiking)
                    .accessibilityLabel(isLiked ? "取消点赞" : "点赞")
                } else if likeCount > 0 {
                    Label("\(likeCount)", systemImage: "heart")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if childCount > 0 {
                    Button(action: onToggleChildren) {
                        Label(
                            isExpanded ? "收起子回复" : "展开 \(childCount) 条子回复",
                            systemImage: isExpanded ? "chevron.up" : "chevron.down"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.biscuit)
                    }
                    .buttonStyle(.borderless)
                }
                Spacer(minLength: 0)
                Menu { actions } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("楼层 #\(reply.floor) 更多操作")
                Button(action: onReply) {
                    Label("回复", systemImage: "arrowshape.turn.up.left")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("回复 #\(reply.floor) \(reply.author)")
            }
            .padding(.top, 2)
        }
        .padding(.leading, isChild ? 44 : 16)
        .padding(.trailing, 16)
        .padding(.vertical, isChild ? 10 : 12)
        .contextMenu {
            Button("回复此评论", systemImage: "arrowshape.turn.up.left", action: onReply)
            if let onLike {
                Button(isLiked ? "取消点赞" : "点赞", systemImage: isLiked ? "heart.slash" : "heart", action: onLike)
            }
            actions
        }
    }
}

private struct ReplyRewardBadge: View {
    let reward: TopicReply.Reward
    @State private var showingDetail = false

    var body: some View {
        Button { showingDetail = true } label: {
            HStack(spacing: 3) {
                Image(systemName: "gift")
                Text("+\(reward.points)").monospacedDigit()
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.red)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.red.opacity(0.08), in: Capsule())
            .overlay(Capsule().stroke(.red.opacity(0.22)))
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("红包到账 \(reward.points) 积分")
        .alert("红包明细", isPresented: $showingDetail) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(reward.detail.isEmpty ? "到账 \(reward.points) 积分" : reward.detail)
        }
    }
}

