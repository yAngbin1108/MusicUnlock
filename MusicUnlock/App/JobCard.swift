import SwiftUI
import UIKit

struct JobCard: View {
    let job: Job
    let onShare: () -> Void
    let onRetry: () -> Void
    let onRemove: () -> Void
    let onEKey: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            cover
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(job.originalName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    trailingButton
                }
                if !job.displayTags.isEmpty {
                    Text(job.displayTags)
                        .font(.system(size: 12))
                        .foregroundColor(Theme.text.opacity(0.82))
                        .lineLimit(1)
                }
                if job.status == .done, !job.source.isEmpty {
                    HStack(spacing: 6) {
                        Text(sourceLabel(job.source))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(sourceColor(job.source))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(sourceColor(job.source).opacity(0.16)))
                        Text(job.outputName)
                            .font(.system(size: 11))
                            .foregroundColor(Theme.dim)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                statusArea
            }
        }
        .padding(12)
        .glassCard()
        .contextMenu {
            if job.status == .done {
                Button { onShare() } label: { Label("分享 / 存储到文件", systemImage: "square.and.arrow.up") }
            }
            if job.status == .failed || job.status == .needsKey {
                Button { onRetry() } label: { Label("重试", systemImage: "arrow.clockwise") }
            }
            if job.status == .needsKey {
                Button { onEKey() } label: { Label("填写 EKey", systemImage: "key") }
            }
            if job.status != .processing {
                Button(role: .destructive) { onRemove() } label: { Label("删除", systemImage: "trash") }
            }
        }
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: [sourceColor(job.source.isEmpty ? "x" : job.source).opacity(0.35),
                                              Theme.accent.opacity(0.18)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 50, height: 50)
            if let data = job.cover, let img = UIImage(data: data) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(Theme.text.opacity(0.85))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var trailingButton: some View {
        switch job.status {
        case .done:
            Button(action: onShare) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.ok)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.ok.opacity(0.14)))
            }
            .buttonStyle(.plain)
        case .failed:
            Button(action: onRetry) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.warn)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.warn.opacity(0.14)))
            }
            .buttonStyle(.plain)
        case .processing:
            ProgressView().scaleEffect(0.65).frame(width: 30, height: 30)
        case .queued:
            Image(systemName: "clock")
                .font(.system(size: 13))
                .foregroundColor(Theme.dim)
                .frame(width: 30, height: 30)
        case .needsKey:
            Image(systemName: "key.fill")
                .font(.system(size: 13))
                .foregroundColor(Theme.warn)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Theme.warn.opacity(0.14)))
        }
    }

    @ViewBuilder
    private var statusArea: some View {
        switch job.status {
        case .queued:
            Text("排队中")
                .font(.system(size: 12))
                .foregroundColor(Theme.dim)
        case .processing:
            VStack(alignment: .leading, spacing: 5) {
                progressBar
                Text(job.note.isEmpty ? "处理中…" : job.note)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
            }
        case .done:
            Text(job.note.isEmpty ? "解密完成" : job.note)
                .font(.system(size: 12))
                .foregroundColor(Theme.ok)
        case .failed:
            Text(job.note.isEmpty ? "处理失败" : job.note)
                .font(.system(size: 12))
                .foregroundColor(Theme.err)
                .fixedSize(horizontal: false, vertical: true)
        case .needsKey:
            VStack(alignment: .leading, spacing: 6) {
                Text("此文件没有内嵌密钥，需要 EKey")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Theme.warn)
                if let footer = job.footer, !footer.summary.isEmpty {
                    Text(footer.summary)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button(action: onEKey) {
                        Text("填写 EKey")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Theme.grad))
                    }
                    Button(action: onRetry) {
                        Text("重试")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.text.opacity(0.9))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(Theme.grad)
                    .frame(width: max(6, geo.size.width * CGFloat(min(1, max(0, job.progress)))))
                    .animation(.easeInOut(duration: 0.25), value: job.progress)
            }
        }
        .frame(height: 5)
    }
}
