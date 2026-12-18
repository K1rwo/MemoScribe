import AVFoundation
import Foundation

/// 用 macOS 自带的 AVFoundation 读取音频，不依赖 ffmpeg。
enum AudioDecoder {
    struct Info {
        var recordedAt: Date?
        var duration: TimeInterval?
    }

    enum DecodeError: LocalizedError {
        case noAudioTrack, readerFailed(String)
        var errorDescription: String? {
            switch self {
            case .noAudioTrack: "这个文件里没有声音"
            case .readerFailed(let m): "无法读取这个文件：\(m)"
            }
        }
    }

    /// 读取录制时间和时长。语音备忘录导出的 m4a 会在文件里记录录制时间。
    static func info(of url: URL) async -> Info {
        let asset = AVURLAsset(url: url)
        var info = Info()
        if let d = try? await asset.load(.duration), d.isNumeric { info.duration = d.seconds }
        if let item = try? await asset.load(.creationDate) {
            if let date = try? await item.load(.dateValue) {
                info.recordedAt = date
            } else if let s = try? await item.load(.stringValue) {
                info.recordedAt = parseISODate(s)
            }
        }
        if info.recordedAt == nil {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            info.recordedAt = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        }
        return info
    }

    /// 把任意音频/视频转成 whisper 需要的 16kHz 单声道 16 位 WAV。
    static func decodeToWhisperWAV(_ url: URL, to out: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw DecodeError.noAudioTrack
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw DecodeError.readerFailed(reader.error?.localizedDescription ?? "未知错误")
        }

        FileManager.default.createFile(atPath: out.path, contents: nil)
        let fh = try FileHandle(forWritingTo: out)
        defer { try? fh.close() }
        try fh.write(contentsOf: Data(count: 44)) // 先占位，最后写 WAV 头
        var dataBytes: UInt32 = 0

        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let len = CMBlockBufferGetDataLength(block)
            var chunk = Data(count: len)
            let status = chunk.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            try fh.write(contentsOf: chunk)
            dataBytes &+= UInt32(len)
        }
        if reader.status == .failed {
            throw DecodeError.readerFailed(reader.error?.localizedDescription ?? "未知错误")
        }
        try fh.seek(toOffset: 0)
        try fh.write(contentsOf: wavHeader(dataBytes: dataBytes))
    }

    private static func wavHeader(dataBytes: UInt32, sampleRate: UInt32 = 16_000) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        return d
    }

    static func parseISODate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        for opts: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
            f.formatOptions = opts
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
