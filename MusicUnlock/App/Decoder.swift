import Foundation

struct DecodedFile {
    let payload: Data
    let container: String
    let source: String
    let cover: Data?
    let title: String?
    let artist: String?
    let album: String?
}

enum DecodeOutcome {
    case ok(DecodedFile)
    case needsKey(FooterInfo, String)
    case failure(String)
}

enum Decoder {
    static var kgmKeyPath: String? {
        Bundle.main.path(forResource: "kugou_key", ofType: "bin")
    }

    private static func cstr<T>(_ value: inout T) -> String {
        withUnsafePointer(to: &value) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { p in
                String(cString: p)
            }
        }
    }

    static func decode(path: String, ekey: String?) -> DecodeOutcome {
        var r = mu_result()
        mu_result_init(&r)
        let key = (ekey?.isEmpty ?? true) ? nil : ekey
        let rc = withUnsafeMutablePointer(to: &r) { ptr -> Int32 in
            mu_decode_file(path, key, Decoder.kgmKeyPath, ptr)
        }
        let errMsg = cstr(&r.error)
        let kind = cstr(&r.footer_kind)

        if rc != 0 {
            if rc == MU_ERR_NEED_EKEY {
                let info = FooterInfo(
                    kind: kind,
                    mid: cstr(&r.mid),
                    mediaFilename: cstr(&r.media_filename),
                    resourceID: cstr(&r.resource_id)
                )
                mu_result_free(&r)
                return .needsKey(info, errMsg.isEmpty ? "需要 EKey" : errMsg)
            }
            mu_result_free(&r)
            return .failure(errMsg.isEmpty ? "解码失败（错误码 \(rc)）" : errMsg)
        }

        // Take ownership of the C buffers as Swift Data.
        let payload: Data
        if let p = r.payload, r.payload_len > 0 {
            payload = Data(bytesNoCopy: p, count: r.payload_len, deallocator: .free)
            r.payload = nil
            r.payload_len = 0
        } else {
            payload = Data()
        }
        var cover: Data? = nil
        if let c = r.cover, r.cover_len > 0 {
            cover = Data(bytesNoCopy: c, count: r.cover_len, deallocator: .free)
            r.cover = nil
            r.cover_len = 0
        }
        var title: String? = nil
        var artist: String? = nil
        var album: String? = nil
        if let metaPtr = r.meta_json {
            let jsonStr = String(cString: metaPtr)
            free(metaPtr)
            r.meta_json = nil
            if let data = jsonStr.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let name = obj["musicName"] as? String { title = name }
                if let albumName = obj["album"] as? String { album = albumName }
                if let artists = obj["artist"] as? [Any], let first = artists.first {
                    if let pair = first as? [Any], let name = pair.first as? String {
                        artist = name
                    } else if let name = first as? String {
                        artist = name
                    }
                }
            }
        }
        let container = cstr(&r.container)
        let source = cstr(&r.source)
        mu_result_free(&r)
        return .ok(DecodedFile(payload: payload, container: container.isEmpty ? "bin" : container,
                               source: source, cover: cover, title: title, artist: artist, album: album))
    }

    static func isSupported(path: String) -> Bool {
        mu_is_supported_file(path) != 0
    }
}
