import SwiftUI
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published var jobs: [Job] = []
    @Published var target: TargetFormat = .original { didSet { save() } }
    @Published var embedTags: Bool = true { didSet { save() } }
    @Published var ekey: String = "" { didSet { save() } }
    @Published var ekeyDBPath: String = "" { didSet { save() } }
    @Published var dbEntries: [EKeyEntry] = []
    @Published var dbSearch: String = ""
    @Published var showSettings = false
    @Published var importing = false
    @Published var toast: String? = nil
    @Published var exportFile: ExportedFile? = nil
    @Published var ekeyPromptJob: Job? = nil

    private var running = 0
    private let maxConcurrent = 2

    let documentsDir: URL
    let outputsDir: URL
    let inputsDir: URL
    let tempDir: URL
    let dbDir: URL

    init() {
        let fm = FileManager.default
        documentsDir = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        outputsDir = documentsDir.appendingPathComponent("unlocked", isDirectory: true)
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        inputsDir = caches.appendingPathComponent("inputs", isDirectory: true)
        tempDir = caches.appendingPathComponent("work", isDirectory: true)
        dbDir = documentsDir.appendingPathComponent("keydb", isDirectory: true)

        let d = UserDefaults.standard
        let t = TargetFormat(rawValue: d.string(forKey: "mu.target") ?? "original") ?? .original
        target = t.available ? t : .original
        if d.object(forKey: "mu.embedTags") != nil {
            embedTags = d.bool(forKey: "mu.embedTags")
        }
        ekey = d.string(forKey: "mu.ekey") ?? ""
        ekeyDBPath = d.string(forKey: "mu.ekeyDBPath") ?? ""
        if !ekeyDBPath.isEmpty, !fm.fileExists(atPath: ekeyDBPath) {
            ekeyDBPath = ""
        }
        createDirs()
    }

    private func createDirs() {
        let fm = FileManager.default
        for d in [outputsDir, inputsDir, tempDir, dbDir] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        var ignore = URLResourceValues()
        ignore.isExcludedFromBackup = true
        var v = inputsDir
        try? v.setResourceValues(ignore)
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(target.rawValue, forKey: "mu.target")
        d.set(embedTags, forKey: "mu.embedTags")
        d.set(ekey, forKey: "mu.ekey")
        d.set(ekeyDBPath, forKey: "mu.ekeyDBPath")
    }

    // MARK: - Import

    func addFiles(urls: [URL]) {
        if urls.isEmpty { return }
        importing = true
        let inputsDir = self.inputsDir
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var imported: [(URL, String)] = []
            var skipped = 0
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                var candidates: [URL] = []
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    if let en = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                        for case let f as URL in en {
                            if (try? f.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                                candidates.append(f)
                            }
                        }
                    }
                } else {
                    candidates.append(url)
                }
                for f in candidates {
                    let name = f.lastPathComponent
                    let dir = inputsDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    let dest = dir.appendingPathComponent(name)
                    do {
                        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                        try fm.copyItem(at: f, to: dest)
                    } catch {
                        skipped += 1
                        continue
                    }
                    if Decoder.isSupported(path: dest.path) {
                        imported.append((dest, name))
                    } else {
                        try? fm.removeItem(at: dir)
                        skipped += 1
                    }
                }
            }
            let result = imported
            let skippedCount = skipped
            await MainActor.run { [weak self] in
                self?.didImport(result, skipped: skippedCount)
            }
        }
    }

    private func didImport(_ items: [(URL, String)], skipped: Int) {
        importing = false
        for (url, name) in items {
            jobs.append(Job(inputURL: url, originalName: name))
        }
        if items.isEmpty {
            toast = skipped > 0 ? "没有受支持的加密文件（跳过 \(skipped) 个）" : "没有找到可处理的文件"
        } else if skipped > 0 {
            toast = "已添加 \(items.count) 个，跳过 \(skipped) 个不支持的文件"
        } else {
            toast = "已添加 \(items.count) 个文件"
        }
        schedule()
    }

    // MARK: - Queue

    func schedule() {
        while running < maxConcurrent {
            guard let job = jobs.first(where: { $0.status == .queued }) else { break }
            start(job)
        }
    }

    private func start(_ job: Job) {
        guard let idx = jobs.firstIndex(where: { $0.id == job.id }) else { return }
        jobs[idx].status = .processing
        jobs[idx].progress = 0.02
        jobs[idx].note = "正在解密…"
        running += 1
        let settings = ProcessSettings(target: target, embedTags: embedTags, ekey: ekey,
                                       ekeyDBPath: ekeyDBPath, outputsDir: outputsDir, tempDir: tempDir)
        let id = job.id
        let snapshot = jobs[idx]
        Task.detached(priority: .userInitiated) { [weak self] in
            let res = await Worker.process(job: snapshot, settings: settings) { p in
                Task { @MainActor in
                    self?.updateProgress(id, p)
                }
            }
            await MainActor.run {
                self?.finish(id, res)
            }
        }
    }

    private func updateProgress(_ id: UUID, _ p: Double) {
        guard let idx = jobs.firstIndex(where: { $0.id == id }), jobs[idx].status == .processing else { return }
        if p > jobs[idx].progress { jobs[idx].progress = p }
    }

    private func finish(_ id: UUID, _ res: ProcessResult) {
        running = max(0, running - 1)
        defer { schedule() }
        guard let idx = jobs.firstIndex(where: { $0.id == id }) else { return }
        switch res {
        case .done(let url, let name, let container, let source, let title, let artist,
                  let album, let cover, let note):
            jobs[idx].status = .done
            jobs[idx].progress = 1
            jobs[idx].outputURL = url
            jobs[idx].outputName = name
            jobs[idx].container = container
            jobs[idx].source = source
            if let t = title, !t.isEmpty { jobs[idx].title = t }
            if let a = artist, !a.isEmpty { jobs[idx].artist = a }
            if let al = album, !al.isEmpty { jobs[idx].album = al }
            if let c = cover, !c.isEmpty { jobs[idx].cover = c }
            jobs[idx].note = note
            jobs[idx].footer = nil
        case .needsKey(let info, let msg):
            jobs[idx].status = .needsKey
            jobs[idx].progress = 0
            jobs[idx].footer = info
            jobs[idx].note = msg
        case .failed(let msg):
            jobs[idx].status = .failed
            jobs[idx].progress = 0
            jobs[idx].note = msg
        }
    }

    // MARK: - User actions

    func submitEKey(jobID: UUID, ekey value: String) {
        guard let idx = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        jobs[idx].ekeyOverride = value.trimmingCharacters(in: .whitespacesAndNewlines)
        jobs[idx].status = .queued
        jobs[idx].progress = 0
        jobs[idx].note = ""
        schedule()
    }

    func retry(_ id: UUID) {
        guard let idx = jobs.firstIndex(where: { $0.id == id }) else { return }
        if jobs[idx].status == .processing { return }
        jobs[idx].status = .queued
        jobs[idx].progress = 0
        jobs[idx].note = ""
        schedule()
    }

    func remove(_ id: UUID) {
        guard let idx = jobs.firstIndex(where: { $0.id == id }) else { return }
        if jobs[idx].status == .processing { return }
        let job = jobs.remove(at: idx)
        if let out = job.outputURL { try? FileManager.default.removeItem(at: out) }
        try? FileManager.default.removeItem(at: job.inputURL.deletingLastPathComponent())
    }

    func clearAll() {
        let fm = FileManager.default
        for j in jobs where j.status != .processing {
            if let out = j.outputURL { try? fm.removeItem(at: out) }
            try? fm.removeItem(at: j.inputURL.deletingLastPathComponent())
        }
        jobs.removeAll { $0.status != .processing }
        try? fm.removeItem(at: outputsDir)
        try? fm.removeItem(at: documentsDir.appendingPathComponent("unlocked.zip"))
        try? fm.removeItem(at: inputsDir)
        try? fm.removeItem(at: tempDir)
        createDirs()
    }

    func exportSingle(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }), let url = job.outputURL else { return }
        exportFile = ExportedFile(url: url)
    }

    func exportZip() {
        let done = jobs.filter { $0.status == .done && $0.outputURL != nil }
        guard !done.isEmpty else {
            toast = "还没有可下载的结果"
            return
        }
        let files = done.map { (url: $0.outputURL!, name: $0.outputName.isEmpty ? ($0.outputURL!.lastPathComponent) : $0.outputName) }
        let zipURL = documentsDir.appendingPathComponent("unlocked.zip")
        do {
            let data = try ZipWriter.zip(files: files)
            try data.write(to: zipURL, options: .atomic)
            exportFile = ExportedFile(url: zipURL)
        } catch {
            toast = "打包失败: \(error.localizedDescription)"
        }
    }

    // MARK: - Key database

    func setKeyDB(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: dbDir, withIntermediateDirectories: true)
            let dest = dbDir.appendingPathComponent("player_process_db.sqlite")
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.copyItem(at: url, to: dest)
            ekeyDBPath = dest.path
            reloadDB()
            toast = "密钥库已导入，共 \(dbEntries.count) 条密钥"
        } catch {
            toast = "导入密钥库失败: \(error.localizedDescription)"
        }
    }

    func reloadDB() {
        guard !ekeyDBPath.isEmpty else {
            dbEntries = []
            return
        }
        let path = ekeyDBPath
        let find = dbSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        dbEntries = KeyDB.list(path: path, find: find.isEmpty ? nil : find)
    }

    func clearKeyDB() {
        ekeyDBPath = ""
        dbEntries = []
        try? FileManager.default.removeItem(at: dbDir)
    }

    func copiedToast(_ message: String) {
        toast = message
    }
}
