import Foundation
import AVFoundation

enum TranscodeError: LocalizedError {
    case unsupported(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let m): return m
        case .failed(let m): return m
        }
    }
}

/// Converts decrypted audio between containers (mp3 via LAME, ogg via libvorbis,
/// m4a/flac/wav via AVFoundation).
enum Transcoder {
    static func transcode(src: URL, dst: URL, target: String) throws {
        switch target {
        case "mp3":
            guard mu_mp3_available() != 0 else { throw TranscodeError.unsupported("MP3 编码器不可用") }
            try encodeMP3(src: src, dst: dst)
        case "ogg":
            guard mu_ogg_available() != 0 else { throw TranscodeError.unsupported("OGG 编码器不可用") }
            try encodeOGG(src: src, dst: dst)
        case "m4a", "flac", "wav":
            try encodeAV(src: src, dst: dst, target: target)
        default:
            throw TranscodeError.unsupported("不支持的转码目标: \(target)")
        }
    }

    // MARK: - Source opening

    /// Returns a URL readable by AVFoundation. OGG sources are decoded to WAV first.
    private static func readableSource(_ src: URL) throws -> (url: URL, temp: Bool) {
        if (try? AVAudioFile(forReading: src)) != nil { return (src, false) }
        let ext = src.pathExtension.lowercased()
        if ext == "ogg" || ext == "oga" {
            if let wav = oggToWav(src) { return (wav, true) }
            throw TranscodeError.failed("无法解码 OGG 音源")
        }
        throw TranscodeError.failed("无法读取音频源码（\(ext) 可能不受支持）")
    }

    // MARK: - AVFoundation encoders (m4a / flac / wav)

    private static func encodeAV(src: URL, dst: URL, target: String) throws {
        let (inputURL, temp) = try readableSource(src)
        defer { if temp { try? FileManager.default.removeItem(at: inputURL) } }
        let inFile: AVAudioFile
        do {
            inFile = try AVAudioFile(forReading: inputURL)
        } catch {
            throw TranscodeError.failed("无法读取音频源码: \(error.localizedDescription)")
        }
        let inFormat = inFile.processingFormat
        let sr = inFormat.sampleRate
        let ch = inFormat.channelCount
        var settings: [String: Any]
        switch target {
        case "wav":
            settings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sr,
                AVNumberOfChannelsKey: ch,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
        case "flac":
            settings = [
                AVFormatIDKey: kAudioFormatFLAC,
                AVSampleRateKey: sr,
                AVNumberOfChannelsKey: ch,
                AVEncoderBitDepthHintKey: 16,
            ]
        default:
            settings = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sr,
                AVNumberOfChannelsKey: ch,
                AVEncoderBitRateKey: 256000,
            ]
        }
        let outFile: AVAudioFile
        do {
            outFile = try AVAudioFile(forWriting: dst, settings: settings)
        } catch {
            throw TranscodeError.failed("无法创建输出文件: \(error.localizedDescription)")
        }
        let outFormat = outFile.processingFormat
        let inIsFloatNonInterleaved = inFormat.commonFormat == .pcmFormatFloat32 && !inFormat.isInterleaved
        if formatsMatch(inFormat, outFormat) {
            let cap: AVAudioFrameCount = 16384
            guard let buf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: cap) else {
                throw TranscodeError.failed("内存不足")
            }
            while true {
                do { try inFile.read(into: buf) } catch { throw TranscodeError.failed("读取音频失败: \(error.localizedDescription)") }
                if buf.frameLength == 0 { break }
                do { try outFile.write(from: buf) } catch { throw TranscodeError.failed("写入音频失败: \(error.localizedDescription)") }
            }
        } else if inIsFloatNonInterleaved, let conv = AVAudioConverter(from: inFormat, to: outFormat) {
            let inCap: AVAudioFrameCount = 16384
            guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: inCap),
                  let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat,
                                                frameCapacity: AVAudioFrameCount(Double(inCap) * outFormat.sampleRate / inFormat.sampleRate) + 512)
            else { throw TranscodeError.failed("内存不足") }
            var inputDone = false
            var iterations = 0
            while iterations < 5_000_000 {
                iterations += 1
                var err: NSError?
                let status = conv.convert(to: outBuf, error: &err) { _, outStatus in
                    if inputDone { outStatus.pointee = .endOfStream; return nil }
                    do { try inFile.read(into: inBuf) } catch { inputDone = true; outStatus.pointee = .endOfStream; return nil }
                    if inBuf.frameLength == 0 { inputDone = true; outStatus.pointee = .endOfStream; return nil }
                    outStatus.pointee = .haveData
                    return inBuf
                }
                if let err = err { throw TranscodeError.failed("音频转换失败: \(err.localizedDescription)") }
                if status == .error { throw TranscodeError.failed("音频转换失败") }
                if outBuf.frameLength > 0 {
                    do { try outFile.write(from: outBuf) } catch { throw TranscodeError.failed("写入音频失败: \(error.localizedDescription)") }
                }
                if status == .endOfStream { break }
                if inputDone && outBuf.frameLength == 0 { break }
            }
        } else {
            guard let floatFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inFormat.sampleRate,
                                                  channels: inFormat.channelCount, interleaved: false),
                  let conv = AVAudioConverter(from: inFormat, to: floatFormat) else {
                throw TranscodeError.failed("不支持的音频格式组合")
            }
            let inCap: AVAudioFrameCount = 16384
            guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: inCap),
                  let midBuf = AVAudioPCMBuffer(pcmFormat: floatFormat, frameCapacity: inCap + 512)
            else { throw TranscodeError.failed("内存不足") }
            var inputDone = false
            var iterations = 0
            while iterations < 5_000_000 {
                iterations += 1
                var err: NSError?
                let status = conv.convert(to: midBuf, error: &err) { _, outStatus in
                    if inputDone { outStatus.pointee = .endOfStream; return nil }
                    do { try inFile.read(into: inBuf) } catch { inputDone = true; outStatus.pointee = .endOfStream; return nil }
                    if inBuf.frameLength == 0 { inputDone = true; outStatus.pointee = .endOfStream; return nil }
                    outStatus.pointee = .haveData
                    return inBuf
                }
                if let err = err { throw TranscodeError.failed("音频转换失败: \(err.localizedDescription)") }
                if status == .error { throw TranscodeError.failed("音频转换失败") }
                if midBuf.frameLength > 0 {
                    do { try outFile.write(from: midBuf) } catch { throw TranscodeError.failed("写入音频失败: \(error.localizedDescription)") }
                }
                if status == .endOfStream { break }
                if inputDone && midBuf.frameLength == 0 { break }
            }
        }
    }

    // MARK: - MP3 (LAME)

    private static func encodeMP3(src: URL, dst: URL) throws {
        let (inputURL, temp) = try readableSource(src)
        defer { if temp { try? FileManager.default.removeItem(at: inputURL) } }
        let inFile: AVAudioFile
        do { inFile = try AVAudioFile(forReading: inputURL) } catch {
            throw TranscodeError.failed("无法读取音频源码: \(error.localizedDescription)")
        }
        let inFormat = inFile.processingFormat
        let channels = min(2, inFormat.channelCount)
        let supported = [8000.0, 11025.0, 12000.0, 16000.0, 22050.0, 24000.0, 32000.0, 44100.0, 48000.0]
        let srcRate = inFormat.sampleRate
        let rate = supported.contains(where: { abs($0 - srcRate) < 1.0 }) ? srcRate : 44100.0
        guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                               channels: channels, interleaved: false) else {
            throw TranscodeError.failed("无法创建 MP3 编码格式")
        }
        guard let enc = mu_mp3_open(dst.path, Int32(channels), Int32(rate), 320) else {
            throw TranscodeError.failed("MP3 编码器初始化失败")
        }
        var closed = false
        defer { if !closed { _ = mu_mp3_close(enc) } }
        try pump(inFile: inFile, to: targetFormat) { samples, frames in
            let rc = samples.withUnsafeBufferPointer { p in
                mu_mp3_write(enc, p.baseAddress, Int32(frames))
            }
            if rc != 0 { throw TranscodeError.failed("MP3 编码失败") }
        }
        closed = true
        if mu_mp3_close(enc) != 0 { throw TranscodeError.failed("MP3 编码收尾失败") }
    }

    // MARK: - OGG (libvorbis)

    private static func encodeOGG(src: URL, dst: URL) throws {
        let (inputURL, temp) = try readableSource(src)
        defer { if temp { try? FileManager.default.removeItem(at: inputURL) } }
        let inFile: AVAudioFile
        do { inFile = try AVAudioFile(forReading: inputURL) } catch {
            throw TranscodeError.failed("无法读取音频源码: \(error.localizedDescription)")
        }
        let inFormat = inFile.processingFormat
        let channels = min(2, inFormat.channelCount)
        let rate = inFormat.sampleRate
        guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                               channels: channels, interleaved: false) else {
            throw TranscodeError.failed("无法创建 OGG 编码格式")
        }
        guard let enc = mu_ogg_open(dst.path, Int32(channels), Int32(rate), 0.6) else {
            throw TranscodeError.failed("OGG 编码器初始化失败")
        }
        var closed = false
        defer { if !closed { _ = mu_ogg_close(enc) } }
        try pump(inFile: inFile, to: targetFormat) { samples, frames in
            let rc = samples.withUnsafeBufferPointer { p in
                mu_ogg_write(enc, p.baseAddress, Int32(frames))
            }
            if rc != 0 { throw TranscodeError.failed("OGG 编码失败") }
        }
        closed = true
        if mu_ogg_close(enc) != 0 { throw TranscodeError.failed("OGG 编码收尾失败") }
    }

    // MARK: - Helpers

    private static func formatsMatch(_ a: AVAudioFormat, _ b: AVAudioFormat) -> Bool {
        a.commonFormat == b.commonFormat && a.isInterleaved == b.isInterleaved &&
        a.channelCount == b.channelCount && abs(a.sampleRate - b.sampleRate) < 0.5
    }

    private static func interleave(_ buf: AVAudioPCMBuffer, _ ch: Int) -> [Float] {
        let n = Int(buf.frameLength)
        var out = [Float](repeating: 0, count: n * ch)
        guard let cd = buf.floatChannelData else { return out }
        let srcCh = Int(buf.format.channelCount)
        for c in 0..<min(ch, srcCh) {
            let p = cd[c]
            for i in 0..<n { out[i * ch + c] = p[i] }
        }
        return out
    }

    /// Reads `inFile` and delivers interleaved Float32 PCM (target format channel count).
    private static func pump(inFile: AVAudioFile, to fmt: AVAudioFormat, _ body: ([Float], Int) throws -> Void) throws {
        let inFormat = inFile.processingFormat
        let ch = Int(fmt.channelCount)
        if formatsMatch(inFormat, fmt) {
            let cap: AVAudioFrameCount = 8192
            guard let buf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: cap) else {
                throw TranscodeError.failed("内存不足")
            }
            while true {
                do { try inFile.read(into: buf) } catch { throw TranscodeError.failed("读取音频失败: \(error.localizedDescription)") }
                let n = Int(buf.frameLength)
                if n == 0 { break }
                try body(interleave(buf, ch), n)
            }
            return
        }
        if inFormat.commonFormat == .pcmFormatFloat32 && !inFormat.isInterleaved,
           let conv = AVAudioConverter(from: inFormat, to: fmt) {
            let inCap: AVAudioFrameCount = 8192
            guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: inCap),
                  let outBuf = AVAudioPCMBuffer(pcmFormat: fmt,
                                                frameCapacity: AVAudioFrameCount(Double(inCap) * fmt.sampleRate / inFormat.sampleRate) + 512)
            else { throw TranscodeError.failed("内存不足") }
            var inputDone = false
            var iterations = 0
            while iterations < 5_000_000 {
                iterations += 1
                var err: NSError?
                let status = conv.convert(to: outBuf, error: &err) { _, outStatus in
                    if inputDone { outStatus.pointee = .endOfStream; return nil }
                    do { try inFile.read(into: inBuf) } catch { inputDone = true; outStatus.pointee = .endOfStream; return nil }
                    if inBuf.frameLength == 0 { inputDone = true; outStatus.pointee = .endOfStream; return nil }
                    outStatus.pointee = .haveData
                    return inBuf
                }
                if let err = err { throw TranscodeError.failed("音频转换失败: \(err.localizedDescription)") }
                if status == .error { throw TranscodeError.failed("音频转换失败") }
                let n = Int(outBuf.frameLength)
                if n > 0 { try body(interleave(outBuf, ch), n) }
                if status == .endOfStream { break }
                if inputDone && n == 0 { break }
            }
            return
        }
        throw TranscodeError.failed("不支持的音频格式")
    }

    // MARK: - OGG decode → WAV

    private final class WavBuilder {
        let url: URL
        let channels: Int
        let sampleRate: Int
        var payload = Data()

        init(url: URL, channels: Int, sampleRate: Int) {
            self.url = url
            self.channels = channels
            self.sampleRate = sampleRate
        }

        func append(_ samples: [Float], count: Int) {
            var data = Data(capacity: count * channels * 2)
            for i in 0..<(count * channels) {
                let v = samples[i]
                let x = max(-32768.0, min(32767.0, Double(v) * 32767.0))
                let s = Int16(x)
                let u = UInt16(bitPattern: s)
                data.append(UInt8(u & 0xFF))
                data.append(UInt8((u >> 8) & 0xFF))
            }
            payload.append(data)
        }

        func finish() -> Bool {
            let byteRate = sampleRate * channels * 2
            let dataSize = payload.count
            var header = Data()
            header.append(Data("RIFF".utf8))
            header.append(le32(UInt32(36 + dataSize)))
            header.append(Data("WAVE".utf8))
            header.append(Data("fmt ".utf8))
            header.append(le32(16))
            header.append(le16(1))
            header.append(le16(UInt16(channels)))
            header.append(le32(UInt32(sampleRate)))
            header.append(le32(UInt32(byteRate)))
            header.append(le16(UInt16(channels * 2)))
            header.append(le16(16))
            header.append(Data("data".utf8))
            header.append(le32(UInt32(dataSize)))
            var out = Data(capacity: header.count + dataSize)
            out.append(header)
            out.append(payload)
            do {
                try out.write(to: url, options: .atomic)
                return true
            } catch { return false }
        }

        private func le16(_ v: UInt16) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8)]) }
        private func le32(_ v: UInt32) -> Data {
            Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
        }
    }

    private static func oggToWav(_ src: URL) -> URL? {
        guard mu_ogg_decode_available() != 0 else { return nil }
        var ch: Int32 = 0
        var sr: Int32 = 0
        guard let dec = mu_ogg_decode_open(src.path, &ch, &sr), ch > 0, sr > 0 else { return nil }
        defer { mu_ogg_decode_close(dec) }
        let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("oggdec-\(UUID().uuidString).wav")
        let builder = WavBuilder(url: outURL, channels: Int(ch), sampleRate: Int(sr))
        let cap: Int = 4096
        var buf = [Float](repeating: 0, count: cap * Int(ch))
        while true {
            let n = buf.withUnsafeMutableBufferPointer { p in
                mu_ogg_decode_read(dec, p.baseAddress, Int32(cap))
            }
            if n <= 0 { break }
            builder.append(buf, count: Int(n))
        }
        return builder.finish() ? outURL : nil
    }
}
