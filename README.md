# 音乐解锁（MusicUnlock）— iOS 版

全平台加密音乐格式转换器 iOS 移植版，原项目：[HRuiCcc/music-geshizhuanhuan](https://github.com/HRuiCcc/music-geshizhuanhuan)（MIT）。
所有解密都在手机上本地完成，不上传任何服务器。

## 支持格式

| 平台 | 扩展名 | 说明 |
|---|---|---|
| 网易云 | `.ncm` | 完整提取歌名 / 歌手 / 专辑 / 封面 |
| QQ音乐 | `.mflac .mflac0 .mgg .mgg0 .mgg1 .mggl .mmp4 .qmcflac .qmcogg .qmc0/2/3/4/6/8` | v2 内嵌 EKey（QTag / PcV1Legacy）离线可用；MusicEx / STag 需 EKey 或安卓端密钥库 |
| QQ音乐旧版 | `.tkm .bkc*`（含十六进制扩展名） | v1 静态密钥 |
| 酷狗 | `.kgm .kgma .vpr` | v1~v4，内置 kugou_key；`.kgg`(v5) 暂不支持 |
| 酷我 | `.kwm` | 老版，密钥自动恢复 |

## 功能

- 文件 / 整个文件夹导入（「文件」App、iCloud、其他 App 的“打开方式”）
- 2 路并发处理，实时进度、封面缩略图、歌名/歌手/专辑标签预览
- 输出格式：保持原样 / MP3(320k LAME) / FLAC / M4A(AAC 256k) / WAV / OGG(Vorbis)
- 标签与封面自动嵌入（MP3 ID3v2.3 / FLAC VORBIS_COMMENT+PICTURE / M4A iTunes metadata）
- 单个分享 / 存储到文件，一键打包 zip
- EKey 手动输入 + QQ音乐安卓端 `player_process_db` 密钥库导入（SQLite，按文件名/MID 匹配）
- 输出保存在「文件」App →「音乐解锁」→ unlocked

## 构建

GitHub Actions（macos-26）自动构建未签名 IPA：`.github/workflows/build-ipa.yml`。
第三方的 LAME / libvorbis 由 `scripts/build_thirdparty.sh` 交叉编译；失败时自动降级（MP3/OGG 目标不可见）。

本地：

```bash
python3 -c "import lzma,pathlib; pathlib.Path('MusicUnlock/Resources/kugou_key.bin').write_bytes(lzma.decompress(pathlib.Path('MusicUnlock/Resources/kugou_key.xz').read_bytes()))"
python3 scripts/gen_xcodeproj.py
xcodebuild -project MusicUnlock.xcodeproj -target MusicUnlock -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO build
```

## 目录

- `MusicUnlock/engine/` 纯 C 解密引擎（mu_engine.c / mu_aes.c / mu_encoders.c），可在 Linux 上用 `tests` 编译验证
- `MusicUnlock/App/` SwiftUI 界面与流程（Decoder / Worker / Transcoder / Tagger / ZipWriter / KeyDB）
- `scripts/gen_xcodeproj.py` 生成 Xcode 工程

仅用于解密自己合法拥有、有权使用的本地文件。
