import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var showDBPicker = false
    @State private var confirmClear = false

    var body: some View {
        NavigationView {
            ZStack {
                Theme.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        outputSection
                        ekeySection
                        keyDBSection
                        kgmSection
                        storageSection
                        aboutSection
                    }
                    .padding(16)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .preferredColorScheme(.dark)
        }
        .fileImporter(isPresented: $showDBPicker, allowedContentTypes: [.data, .item], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                app.setKeyDB(url: url)
            }
        }
        .alert("清空全部结果与缓存？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) {
                app.clearAll()
                app.copiedToast("已清空结果与缓存")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会删除已解密的所有输出文件与临时文件，任务列表会被清空。")
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(Theme.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("输出")
            Toggle(isOn: $app.embedTags) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动嵌入标签与封面").font(.system(size: 14)).foregroundColor(Theme.text)
                    Text("NCM 的歌名/歌手/专辑/封面会写入 MP3 / FLAC / M4A")
                        .font(.system(size: 11)).foregroundColor(Theme.dim)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Theme.accent2))
            Divider().background(Theme.line)
            HStack {
                Text("当前输出格式").font(.system(size: 13)).foregroundColor(Theme.text)
                Spacer()
                Text(app.target.label).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.accent2)
            }
            Text("在首页切换输出格式；专为 iPhone 转码：M4A(AAC 256k) / FLAC / WAV / MP3(320k) / OGG")
                .font(.system(size: 11)).foregroundColor(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Text("MP3 编码器: \(mu_mp3_available() != 0 ? "已内置 (LAME)" : "未内置") · OGG: \(mu_ogg_available() != 0 ? "已内置 (libvorbis)" : "未内置")")
                .font(.system(size: 11)).foregroundColor(Theme.dim)
        }
        .padding(14)
        .glassCard()
    }

    private var ekeySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            title("QQ 音乐 EKey")
            TextField("粘贴 base64 EKey（可留空）", text: $app.ekey)
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(Theme.text)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line, lineWidth: 1))
            Text("用于 MusicEx / STag 这类没有内嵌密钥的新版 .mflac / .mgg 文件；内嵌密钥的文件会自动使用文件自带密钥。")
                .font(.system(size: 11)).foregroundColor(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .glassCard()
    }

    private var keyDBSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            title("QQ 音乐安卓端密钥库")
            if app.ekeyDBPath.isEmpty {
                Text("导入 QQ 音乐安卓端的 player_process_db（SQLite 文件），自动按文件名 / MID 匹配 EKey。")
                    .font(.system(size: 12)).foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    showDBPicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down")
                        Text("导入 player_process_db")
                    }
                }
                .buttonStyle(GhostButtonStyle())
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundColor(Theme.ok)
                    Text("已导入 · \(app.dbEntries.count) 条密钥")
                        .font(.system(size: 13)).foregroundColor(Theme.text)
                    Spacer()
                    Button("移除") {
                        app.clearKeyDB()
                    }
                    .font(.system(size: 12))
                    .foregroundColor(Theme.err)
                }
                HStack(spacing: 8) {
                    TextField("按文件名搜索", text: $app.dbSearch)
                        .font(.system(size: 13))
                        .foregroundColor(Theme.text)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.06)))
                        .onSubmit { app.reloadDB() }
                    Button("搜索") { app.reloadDB() }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.accent2)
                }
                if app.dbEntries.isEmpty {
                    Text("没有匹配的密钥").font(.system(size: 12)).foregroundColor(Theme.dim)
                } else {
                    VStack(spacing: 6) {
                        ForEach(app.dbEntries.prefix(60)) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(entry.name)
                                    .font(.system(size: 12))
                                    .foregroundColor(Theme.text.opacity(0.9))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text(String(entry.ekey.prefix(22)) + (entry.ekey.count > 22 ? "…" : ""))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Theme.dim)
                            }
                        }
                        if app.dbEntries.count > 60 {
                            Text("仅显示前 60 条，共 \(app.dbEntries.count) 条，请用搜索过滤")
                                .font(.system(size: 11)).foregroundColor(Theme.dim)
                        }
                    }
                }
            }
        }
        .padding(14)
        .glassCard()
    }

    private var kgmSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            title("酷狗公钥")
            HStack(spacing: 8) {
                Image(systemName: Decoder.kgmKeyPath != nil ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(Decoder.kgmKeyPath != nil ? Theme.ok : Theme.warn)
                Text(Decoder.kgmKeyPath != nil ? "已内置 kugou_key，可离线解密 .kgm / .kgma / .vpr（v1~v4）" : "未找到内置公钥，.kgm 无法解密")
                    .font(.system(size: 12)).foregroundColor(Theme.text.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("KGG (v5) 需要酷狗客户端密钥库，暂不支持（与原版一致）。")
                .font(.system(size: 11)).foregroundColor(Theme.dim)
        }
        .padding(14)
        .glassCard()
    }

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            title("存储")
            Text("解密输出保存在“文件”App →「音乐解锁」→ unlocked 文件夹，也可以随时分享到其他 App。")
                .font(.system(size: 12)).foregroundColor(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                confirmClear = true
            } label: {
                Text("清空结果与缓存")
            }
            .buttonStyle(GhostButtonStyle())
        }
        .padding(14)
        .glassCard()
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            title("关于")
            Text("音乐解锁 1.0.0")
                .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.text)
            Text("全平台加密音乐格式转换器 iOS 移植版：网易云 NCM / QQ 音乐 QMC(v1,v2) / 酷狗 KGM / 酷我 KWM。")
                .font(.system(size: 12)).foregroundColor(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Text("算法来自开源项目 HRuiCcc/music-geshizhuanhuan（MIT 协议）。所有文件均在本机处理，不上传任何服务器。仅用于解密自己合法拥有、有权使用的本地文件。")
                .font(.system(size: 11)).foregroundColor(Theme.dim.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .glassCard()
    }
}
