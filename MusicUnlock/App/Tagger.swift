import Foundation
import AVFoundation

/// Writes tags (title/artist/album) and cover art into output audio files.
enum Tagger {
    static func isSupportedContainer(_ c: String) -> Bool {
        c == "mp3" || c == "flac" || c == "m4a"
    }

    static func embed(container: String, url: URL, tags: [String: String], cover: Data?) async {
        let hasTags = !tags.isEmpty
        let hasCover = cover != nil && !(cover!.isEmpty)
        if !hasTags && !hasCover { return }
        switch container {
        case "mp3":
            embedMP3(url: url, tags: tags, cover: cover)
        case "flac":
            embedFLAC(url: url, tags: tags, cover: cover)
        case "m4a":
            await embedM4A(url: url, tags: tags, cover: cover)
        default:
            break
        }
    }

    // MARK: - MP3 (ID3v2.3)

    private static func id3Frame(_ id: String, _ payload: Data) -> Data {
        var f = Data()
        f.append(id.data(using: .ascii) ?? Data())
        let n = payload.count
        f.append(contentsOf: [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
        f.append(contentsOf: [0, 0])
        f.append(payload)
        return f
    }

    private static func textPayload(_ text: String, encodingByte: UInt8 = 1) -> Data {
        var p = Data([encodingByte])
        if encodingByte == 1 {
            p.append(contentsOf: [0xFF, 0xFE])
            for u in text.utf16 {
                p.append(UInt8(u & 0xFF))
                p.append(UInt8((u >> 8) & 0xFF))
            }
        } else {
            p.append(text.data(using: .utf8) ?? Data())
            p.append(0)
        }
        return p
    }

    static func buildID3Tag(tags: [String: String], cover: Data?) -> Data {
        var frames = Data()
        if let t = tags["title"], !t.isEmpty { frames.append(id3Frame("TIT2", textPayload(t))) }
        if let a = tags["artist"], !a.isEmpty { frames.append(id3Frame("TPE1", textPayload(a))) }
        if let al = tags["album"], !al.isEmpty { frames.append(id3Frame("TALB", textPayload(al))) }
        if let cover = cover, !cover.isEmpty {
            var p = Data([0]) // latin1
            let mime = cover.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
            p.append(mime.data(using: .ascii) ?? Data())
            p.append(0)
            p.append(3) // front cover
            p.append(0) // empty description
            p.append(cover)
            frames.append(id3Frame("APIC", p))
        }
        let size = frames.count
        var tag = Data("ID3".utf8)
        tag.append(contentsOf: [3, 0, 0]) // v2.3, flags
        tag.append(contentsOf: [
            UInt8((size >> 21) & 0x7F),
            UInt8((size >> 14) & 0x7F),
            UInt8((size >> 7) & 0x7F),
            UInt8(size & 0x7F)
        ])
        tag.append(frames)
        return tag
    }

    private static func embedMP3(url: URL, tags: [String: String], cover: Data?) {
        do {
            let audio = try Data(contentsOf: url)
            let tag = buildID3Tag(tags: tags, cover: cover)
            var out = Data(capacity: tag.count + audio.count)
            out.append(tag)
            out.append(audio)
            try out.write(to: url, options: .atomic)
        } catch {
            // tag failure should not fail the main flow
        }
    }

    // MARK: - FLAC

    private static func be32(_ v: UInt32) -> Data {
        Data([UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)])
    }
    private static func le32(_ v: UInt32) -> Data {
        Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
    }
    private static func readBE24(_ d: Data, _ off: Int) -> Int {
        Int(d[off]) << 16 | Int(d[off + 1]) << 8 | Int(d[off + 2])
    }

    static func buildVorbisComment(tags: [String: String], vendor: String = "MusicUnlock") -> Data {
        var out = Data()
        let vd = vendor.data(using: .utf8) ?? Data()
        out.append(le32(UInt32(vd.count)))
        out.append(vd)
        var entries: [String] = []
        if let t = tags["title"], !t.isEmpty { entries.append("TITLE=" + t) }
        if let a = tags["artist"], !a.isEmpty { entries.append("ARTIST=" + a) }
        if let al = tags["album"], !al.isEmpty { entries.append("ALBUM=" + al) }
        out.append(le32(UInt32(entries.count)))
        for e in entries {
            let ed = e.data(using: .utf8) ?? Data()
            out.append(le32(UInt32(ed.count)))
            out.append(ed)
        }
        return out
    }

    static func buildFLACPicture(cover: Data) -> Data {
        var out = Data()
        out.append(be32(3)) // front cover
        let mime = cover.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
        let md = mime.data(using: .ascii) ?? Data()
        out.append(be32(UInt32(md.count)))
        out.append(md)
        out.append(be32(0)) // description
        out.append(be32(0)) // width
        out.append(be32(0)) // height
        out.append(be32(0)) // depth
        out.append(be32(0)) // colors
        out.append(be32(UInt32(cover.count)))
        out.append(cover)
        return out
    }

    private static func embedFLAC(url: URL, tags: [String: String], cover: Data?) {
        do {
            let data = try Data(contentsOf: url)
            guard data.count > 4, data.prefix(4) == Data("fLaC".utf8) else { return }
            var pos = 4
            var blocks: [(type: UInt8, body: Data)] = []
            while pos + 4 <= data.count {
                let h = data[pos]
                let type = h & 0x7F
                let last = (h & 0x80) != 0
                let len = readBE24(data, pos + 1)
                let start = pos + 4
                guard start + len <= data.count else { return }
                blocks.append((type, data.subdata(in: start..<(start + len))))
                pos = start + len
                if last { break }
            }
            let audio = pos < data.count ? data.subdata(in: pos..<data.count) : Data()
            guard let streaminfo = blocks.first(where: { $0.type == 0 }) else { return }

            var newBlocks: [(type: UInt8, body: Data)] = [streaminfo]
            if !tags.isEmpty {
                newBlocks.append((4, buildVorbisComment(tags: tags)))
            }
            if let cover = cover, !cover.isEmpty {
                newBlocks.append((6, buildFLACPicture(cover: cover)))
            }
            for b in blocks where b.type != 0 && b.type != 4 && b.type != 6 {
                newBlocks.append(b)
            }
            var out = Data("fLaC".utf8)
            for (i, b) in newBlocks.enumerated() {
                let isLast = i == newBlocks.count - 1
                let len = b.body.count
                out.append((isLast ? 0x80 : 0x00) | (b.type & 0x7F))
                out.append(UInt8((len >> 16) & 0xFF))
                out.append(UInt8((len >> 8) & 0xFF))
                out.append(UInt8(len & 0xFF))
                out.append(b.body)
            }
            out.append(audio)
            try out.write(to: url, options: .atomic)
        } catch {
        }
    }

    // MARK: - M4A (via AVAssetExportSession passthrough + metadata)

    private static func embedM4A(url: URL, tags: [String: String], cover: Data?) async {
        let asset = AVURLAsset(url: url)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { return }
        var meta: [AVMetadataItem] = []
        func add(_ id: AVMetadataIdentifier, _ value: Any) {
            let item = AVMutableMetadataItem()
            item.identifier = id
            item.extendedLanguageTag = "und"
            if let s = value as? String {
                item.value = s as NSString
            } else if let d = value as? Data {
                item.value = d as NSData
            }
            meta.append(item)
        }
        if let t = tags["title"], !t.isEmpty { add(.iTunesMetadataSongName, t) }
        if let a = tags["artist"], !a.isEmpty { add(.iTunesMetadataArtist, a) }
        if let al = tags["album"], !al.isEmpty { add(.iTunesMetadataAlbum, al) }
        if let cover = cover, !cover.isEmpty { add(.iTunesMetadataCoverArt, cover) }
        if meta.isEmpty { return }

        let tmp = url.deletingLastPathComponent().appendingPathComponent("tag-\(UUID().uuidString).m4a")
        export.outputURL = tmp
        export.outputFileType = .m4a
        export.metadata = meta
        export.shouldOptimizeForNetworkUse = false
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { cont.resume() }
        }
        if export.status == .completed {
            do {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            } catch {
                if FileManager.default.fileExists(atPath: tmp.path) {
                    try? FileManager.default.removeItem(at: url)
                    try? FileManager.default.moveItem(at: tmp, to: url)
                }
            }
        } else {
            try? FileManager.default.removeItem(at: tmp)
        }
    }
}
