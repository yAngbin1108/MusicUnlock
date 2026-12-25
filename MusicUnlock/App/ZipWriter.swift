import Foundation

/// Simple store-only (no compression) ZIP archive writer, enough for packaging
/// already-compressed audio files. Uses UTF-8 names (flag bit 11).
enum ZipWriter {
    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            table[i] = c
        }
        return table
    }()

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let ptr = raw.bindMemory(to: UInt8.self)
            for b in ptr {
                crc = crcTable[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func le16(_ v: UInt16) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8)]) }
    private static func le32(_ v: UInt32) -> Data {
        Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
    }

    /// Build a zip containing `files`: array of (url on disk, name inside zip).
    static func zip(files: [(url: URL, name: String)]) throws -> Data {
        var body = Data()
        var central = Data()
        var count: UInt16 = 0
        let flags: UInt16 = 0x0800
        for item in files {
            let data = try Data(contentsOf: item.url)
            var name = item.name
            if name.isEmpty { name = item.url.lastPathComponent }
            let nameData = name.data(using: .utf8) ?? Data()
            let crc = crc32(data)
            let offset = UInt32(body.count)

            // local file header
            var lh = Data()
            lh.append(le32(0x04034b50))
            lh.append(le16(20))          // version needed
            lh.append(le16(flags))
            lh.append(le16(0))           // method: store
            lh.append(le16(0))           // time
            lh.append(le16(0x21))        // date (1980-01-01)
            lh.append(le32(crc))
            lh.append(le32(UInt32(data.count)))
            lh.append(le32(UInt32(data.count)))
            lh.append(le16(UInt16(nameData.count)))
            lh.append(le16(0))           // extra len
            lh.append(nameData)
            body.append(lh)
            body.append(data)

            // central directory entry
            var ch = Data()
            ch.append(le32(0x02014b50))
            ch.append(le16(20))          // version made by
            ch.append(le16(20))          // version needed
            ch.append(le16(flags))
            ch.append(le16(0))
            ch.append(le16(0))
            ch.append(le16(0x21))
            ch.append(le32(crc))
            ch.append(le32(UInt32(data.count)))
            ch.append(le32(UInt32(data.count)))
            ch.append(le16(UInt16(nameData.count)))
            ch.append(le16(0))           // extra
            ch.append(le16(0))           // comment
            ch.append(le16(0))           // disk number
            ch.append(le16(0))           // internal attrs
            ch.append(le32(0))           // external attrs
            ch.append(le32(offset))
            ch.append(nameData)
            central.append(ch)
            count &+= 1
        }
        let cdOffset = UInt32(body.count)
        var out = body
        out.append(central)
        var eocd = Data()
        eocd.append(le32(0x06054b50))
        eocd.append(le16(0))
        eocd.append(le16(0))
        eocd.append(le16(count))
        eocd.append(le16(count))
        eocd.append(le32(UInt32(central.count)))
        eocd.append(le32(cdOffset))
        eocd.append(le16(0))
        out.append(eocd)
        return out
    }
}
