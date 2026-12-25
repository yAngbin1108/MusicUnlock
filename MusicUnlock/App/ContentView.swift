import SwiftUI
import UniformTypeIdentifiers

struct GlassCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.panel)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Theme.line, lineWidth: 1)
                    )
            )
    }
}

extension View {
    func glassCard() -> some View { modifier(GlassCard()) }
}

struct PrimaryButtonStyle: ButtonStyle {
    var disabled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.grad)
                    .opacity(disabled ? 0.4 : (configuration.isPressed ? 0.75 : 1))
            )
    }
}

struct GhostButtonStyle: ButtonStyle {
    var disabled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(Theme.text.opacity(disabled ? 0.4 : 0.92))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.panel)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Theme.line, lineWidth: 1)
                    )
                    .opacity(configuration.isPressed ? 0.6 : 1)
            )
    }
}

struct ContentView: View {
    @EnvironmentObject var app: AppState
    @State private var showFilePicker = false
    @State private var showFolderPicker = false
    @State private var ekeyInput = ""
    @State private var promptJobID: UUID? = nil

    var body: some View {
        ZStack {
            backgroundView
            VStack(spacing: 0) {
                header
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        formatBadges
                        outputFormatCard
                        actionButtons
                        if !app.jobs.isEmpty {
                            statsBar
                            jobsList
                        } else {
                            emptyState
                        }
                        footerNote
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 34)
                }
            }
            if let toast = app.toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Theme.text)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Theme.panelStrong.opacity(0.96)))
                        .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                        .padding(.bottom, 26)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .animation(.easeInOut(duration: 0.2), value: app.toast)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: app.toast) { newValue in
            guard let shown = newValue else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_600_000_000)
                if app.toast == shown { app.toast = nil }
            }
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            handlePicker(result)
        }
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            handlePicker(result)
        }
        .sheet(isPresented: $app.showSettings) {
            SettingsView().environmentObject(app)
        }
        .sheet(item: $app.exportFile) { file in
            ShareSheet(items: [file.url])
        }
        .alert("输入 EKey", isPresented: Binding(get: { promptJobID != nil }, set: { if !$0 { promptJobID = nil } })) {
            TextField("base64 EKey", text: $ekeyInput)
            Button("确定") {
                if let id = promptJobID, !ekeyInput.trimmingCharacters(in: .whitespaces).isEmpty {
                    app.submitEKey(jobID: id, ekey: ekeyInput)
                }
                promptJobID = nil
                ekeyInput = ""
            }
            Button("取消", role: .cancel) {
                promptJobID = nil
                ekeyInput = ""
            }
        } message: {
            Text("这个文件没有内嵌密钥。粘贴 QQ 音乐 EKey（base64），或先在设置里导入密钥库。")
        }
    }

    // MARK: - Background

    private var backgroundView: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            Circle().fill(Theme.accent.opacity(0.22)).frame(width: 340, height: 340)
                .blur(radius: 90).offset(x: -120, y: -330)
            Circle().fill(Theme.accent2.opacity(0.14)).frame(width: 280, height: 280)
                .blur(radius: 90).offset(x: 160, y: -160)
            Circle().fill(Theme.netease.opacity(0.10)).frame(width: 260, height: 260)
                .blur(radius: 90).offset(x: -40, y: 420)
        }
        .ignoresSafeArea()
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Theme.grad)
                    .frame(width: 42, height: 42)
                Image(systemName: "music.note.list")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("音乐解锁")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(Theme.text)
                Text("全平台加密音乐格式转换")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.dim)
            }
            Spacer()
            Button {
                app.showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17))
                    .foregroundColor(Theme.text.opacity(0.9))
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    // MARK: - Format badges

    private var formatBadges: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                badge("NCM · 网易云", Theme.netease)
                badge("QMC · QQ音乐", Theme.qq)
                badge("KGM · 酷狗", Theme.kugou)
                badge("KWM · 酷我", Theme.kuwo)
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Theme.text.opacity(0.92))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Capsule().fill(color.opacity(0.14)))
        .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 1))
    }

    // MARK: - Output format

    private var outputFormatCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("输出格式")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.dim)
                Spacer()
                Text(app.embedTags ? "自动嵌入标签与封面" : "不嵌入标签")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim.opacity(0.8))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TargetFormat.allCases) { f in
                        if f.available {
                            Button {
                                app.target = f
                            } label: {
                                Text(f.label)
                                    .font(.system(size: 13, weight: app.target == f ? .semibold : .regular))
                                    .foregroundColor(app.target == f ? .white : Theme.text.opacity(0.85))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(
                                        Group {
                                            if app.target == f {
                                                Capsule().fill(Theme.grad)
                                            } else {
                                                Capsule().fill(Color.white.opacity(0.06))
                                            }
                                        }
                                    )
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .glassCard()
    }

    // MARK: - Actions

    private var actionButtons: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    showFilePicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.badge.plus")
                        Text("选择文件")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    showFolderPicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                        Text("选择文件夹")
                    }
                }
                .buttonStyle(GhostButtonStyle())
                .frame(width: 124)
            }
            HStack(spacing: 10) {
                Button {
                    app.exportZip()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up.on.square")
                        Text("打包下载 zip")
                    }
                }
                .buttonStyle(GhostButtonStyle(disabled: !app.jobs.contains { $0.status == .done }))

                Button {
                    app.clearAll()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                        Text("清空")
                    }
                }
                .buttonStyle(GhostButtonStyle(disabled: app.jobs.isEmpty))
                .frame(width: 92)
            }
        }
    }

    // MARK: - Stats

    private var statsBar: some View {
        let ok = app.jobs.filter { $0.status == .done }.count
        let need = app.jobs.filter { $0.status == .needsKey }.count
        let fail = app.jobs.filter { $0.status == .failed }.count
        let wait = app.jobs.filter { $0.status == .queued || $0.status == .processing }.count
        return HStack(spacing: 8) {
            statPill("成功", ok, Theme.ok)
            if need > 0 { statPill("需密钥", need, Theme.warn) }
            if fail > 0 { statPill("失败", fail, Theme.err) }
            if wait > 0 { statPill("处理中", wait, Theme.accent2) }
            Spacer()
            if app.importing {
                ProgressView().scaleEffect(0.7).tint(Theme.accent2)
                Text("正在读取…").font(.system(size: 12)).foregroundColor(Theme.dim)
            }
        }
    }

    private func statPill(_ title: String, _ n: Int, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 12)).foregroundColor(Theme.dim)
            Text("\(n)").font(.system(size: 12, weight: .bold)).foregroundColor(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.panel))
        .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
    }

    // MARK: - Jobs

    private var jobsList: some View {
        LazyVStack(spacing: 10) {
            ForEach(app.jobs) { job in
                JobCard(job: job,
                        onShare: { app.exportSingle(job.id) },
                        onRetry: { app.retry(job.id) },
                        onRemove: { app.remove(job.id) },
                        onEKey: {
                            ekeyInput = job.ekeyOverride ?? ""
                            promptJobID = job.id
                        })
            }
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 20))
                    .foregroundColor(Theme.accent2)
                Text("把加密音乐变回普通音乐文件")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.text)
            }
            step("1", "选择文件或整个文件夹（支持从“文件”、iCloud、微信/QQ 导入）")
            step("2", "自动识别格式并解密，可选统一转码与标签封面嵌入")
            step("3", "单首分享下载，或一键打包 zip")
            Divider().background(Theme.line)
            Text("支持的格式")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.dim)
            VStack(alignment: .leading, spacing: 7) {
                matrixRow("网易云 .ncm", "全部变体，完整提取歌名/歌手/专辑/封面", Theme.netease)
                matrixRow("QQ音乐 .mflac .mgg .mgg0/1 .mggl .mmp4 .qmc*", "v2 内嵌 EKey（QTag / PcV1Legacy）；旧版 .tkm .bkc* 静态密钥", Theme.qq)
                matrixRow("QQ音乐新版（MusicEx / STag）", "无内嵌密钥：需填写 EKey 或导入安卓 player_process_db 密钥库", Theme.warn)
                matrixRow("酷狗 .kgm .kgma .vpr", "v1~v4，内置酷狗公钥", Theme.kugou)
                matrixRow("酷我 .kwm", "老版格式，密钥自动恢复", Theme.kuwo)
            }
            Divider().background(Theme.line)
            Text("所有处理均在本机完成，文件不会上传到任何服务器。输出保存在“文件”App 的「音乐解锁」文件夹。")
                .font(.system(size: 11))
                .foregroundColor(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .glassCard()
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(n)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.grad))
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(Theme.text.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func matrixRow(_ title: String, _ desc: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(color).frame(width: 6, height: 6).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.text)
                Text(desc).font(.system(size: 11)).foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var footerNote: some View {
        Text("仅用于解密自己合法拥有、有权使用的本地文件 · 算法来自开源项目 music-geshizhuanhuan（MIT）")
            .font(.system(size: 10))
            .foregroundColor(Theme.dim.opacity(0.7))
            .multilineTextAlignment(.center)
            .padding(.top, 6)
    }

    private func handlePicker(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            app.addFiles(urls: urls)
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                app.copiedToast("选择失败: \(error.localizedDescription)")
            }
        }
    }
}
