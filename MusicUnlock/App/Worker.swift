import Foundation

struct ProcessSettings {
    let target: TargetFormat
    let embedTags: Bool
    let ekey: String
    let ekeyDBPath: String
    let outputsDir: URL
    let tempDir: URL
}

enum ProcessResult {
    case done(outputURL: URL, outputName: String, container: String, source: String,
              title: String?, artist: String?, album: String?, cover: Data?, note: String)
    case needsKey(FooterInfo, String)
    case failed(String)
}

enum Worker {
    static func sanitizeStem(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "\\/:*?\"<>|")
        let cleaned = s.components(separatedBy: bad).joined(separator: "_")
        return cleaned.isEmpty ? "audio" : cleaned
    }

    static func uniqueURL(dir: URL, stem: String, ext: String) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent("\(stem).\(ext)")
        if !fm.fileExists(atPath: candidate.path) { return candidate }
        for i in 1..<1000 {
            candidate = dir.appendingPathComponent("\(stem) (\(i)).\(ext)")
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return dir.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(4)).\(ext)")
    }

    static func process(job: Job, settings: ProcessSettings, progress: @escaping @Sendable (Double) -> Void) async -> ProcessResult {
        return await withCheckedContinuation { (cont: CheckedContinuation<ProcessResult, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let res = processSync(job: job, settings: settings, progress: progress)
                cont.resume(returning: res)
            }
        }
    }

    private static func processSync(job: Job, settings: ProcessSettings, progress: @Sendable (Double) -> Void) -> ProcessResult {
        autoreleasepool {
            progress(0.08)
            var ekey = job.ekeyOverride ?? settings.ekey
            if ekey.isEmpty { ekey = "" }
            var outcome = Decoder.decode(path: job.inputURL.path, ekey: ekey.isEmpty ? nil : ekey)

            if case .needsKey(let info, _) = outcome, !settings.ekeyDBPath.isEmpty {
                let candidates = [job.originalName, info.mid, info.mediaFilename, info.resourceID].filter { !$0.isEmpty }
                if let found = KeyDB.resolve(path: settings.ekeyDBPath, candidates: candidates) {
                    outcome = Decoder.decode(path: job.inputURL.path, ekey: found)
                }
            }

            switch outcome {
            case .needsKey(let info, let msg):
                return .needsKey(info, msg)
            case .failure(let msg):
                return .failed(msg)
            case .ok(let file):
                if file.payload.isEmpty { return .failed("解密结果为空") }
                progress(0.4)
                let targetExt = settings.target.ext
                let ext = targetExt ?? (file.container.isEmpty ? "bin" : file.container)
                let stem = sanitizeStem(job.stem)
                let finalURL = uniqueURL(dir: settings.outputsDir, stem: stem, ext: ext)
                let tmpDir = settings.tempDir.appendingPathComponent(UUID().uuidString)
                try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tmpDir) }

                let tmpOut = tmpDir.appendingPathComponent("out.\(ext)")
                let needTranscode = targetExt != nil && settings.target.rawValue != file.container

                if needTranscode {
                    let rawExt = file.container.isEmpty ? "bin" : file.container
                    let rawURL = tmpDir.appendingPathComponent("raw.\(rawExt)")
                    do {
                        try file.payload.write(to: rawURL, options: .atomic)
                    } catch {
                        return .failed("写入临时文件失败: \(error.localizedDescription)")
                    }
                    progress(0.5)
                    do {
                        try Transcoder.transcode(src: rawURL, dst: tmpOut, target: settings.target.rawValue)
                    } catch {
                        return .failed((error as? LocalizedError)?.errorDescription ?? "转码失败: \(error.localizedDescription)")
                    }
                    try? FileManager.default.removeItem(at: rawURL)
                    progress(0.75)
                } else {
                    do {
                        try file.payload.write(to: tmpOut, options: .atomic)
                    } catch {
                        return .failed("写入输出文件失败: \(error.localizedDescription)")
                    }
                }

                let tags: [String: String] = {
                    var t: [String: String] = [:]
                    if let v = file.title, !v.isEmpty { t["title"] = v }
                    if let v = file.artist, !v.isEmpty { t["artist"] = v }
                    if let v = file.album, !v.isEmpty { t["album"] = v }
                    return t
                }()
                let embedContainer = ["mp3", "flac", "m4a"].contains(ext) ? ext : file.container
                if settings.embedTags && (!tags.isEmpty || file.cover != nil), Tagger.isSupportedContainer(embedContainer) {
                    let sem = DispatchSemaphore(value: 0)
                    Task.detached {
                        await Tagger.embed(container: embedContainer, url: tmpOut, tags: tags, cover: file.cover)
                        sem.signal()
                    }
                    sem.wait()
                }
                progress(0.9)
                do {
                    try? FileManager.default.createDirectory(at: settings.outputsDir, withIntermediateDirectories: true)
                    if FileManager.default.fileExists(atPath: finalURL.path) {
                        try FileManager.default.removeItem(at: finalURL)
                    }
                    try FileManager.default.moveItem(at: tmpOut, to: finalURL)
                } catch {
                    return .failed("保存输出文件失败: \(error.localizedDescription)")
                }
                let note = needTranscode ? "\(file.container) → \(ext) 转码" : "\(file.container) 解密完成"
                return .done(outputURL: finalURL, outputName: finalURL.lastPathComponent, container: ext,
                             source: file.source, title: file.title, artist: file.artist, album: file.album,
                             cover: file.cover, note: note)
            }
        }
    }
}
