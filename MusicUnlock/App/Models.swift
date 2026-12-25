import Foundation

enum TargetFormat: String, CaseIterable, Identifiable {
    case original = "original"
    case mp3 = "mp3"
    case flac = "flac"
    case m4a = "m4a"
    case wav = "wav"
    case ogg = "ogg"

    var id: String { rawValue }
    var ext: String? { self == .original ? nil : rawValue }
    var label: String {
        switch self {
        case .original: return "保持原样"
        default: return rawValue.uppercased()
        }
    }
    var available: Bool {
        switch self {
        case .original, .flac, .m4a, .wav: return true
        case .mp3: return mu_mp3_available() != 0
        case .ogg: return mu_ogg_available() != 0
        }
    }
}

enum JobStatus {
    case queued, processing, done, failed, needsKey
}

struct FooterInfo {
    var kind: String = ""
    var mid: String = ""
    var mediaFilename: String = ""
    var resourceID: String = ""

    var summary: String {
        var parts: [String] = []
        if !kind.isEmpty { parts.append("类型 \(kind)") }
        if !mediaFilename.isEmpty { parts.append("文件 \(mediaFilename)") }
        if !mid.isEmpty { parts.append("MID \(mid)") }
        if !resourceID.isEmpty { parts.append("ID \(resourceID)") }
        return parts.joined(separator: " · ")
    }
}

struct Job: Identifiable {
    let id = UUID()
    let inputURL: URL
    let originalName: String
    var status: JobStatus = .queued
    var progress: Double = 0
    var note: String = ""
    var outputURL: URL? = nil
    var outputName: String = ""
    var container: String = ""
    var source: String = ""
    var title: String? = nil
    var artist: String? = nil
    var album: String? = nil
    var cover: Data? = nil
    var footer: FooterInfo? = nil
    var ekeyOverride: String? = nil

    var displayTags: String {
        let parts = [title, artist, album].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }
    var stem: String {
        let s = (originalName as NSString).deletingPathExtension
        return s.isEmpty ? "audio" : s
    }
}

struct EKeyEntry: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let ekey: String
}

struct ExportedFile: Identifiable {
    let id = UUID()
    let url: URL
}
