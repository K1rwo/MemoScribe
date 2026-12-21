import Foundation

enum Lang: String, CaseIterable, Identifiable {
    case zh = "中文 / 中日混杂", ja = "日语", en = "英语", auto = "自动识别"
    var id: String { rawValue }
    var code: String {
        switch self { case .zh: "zh"; case .ja: "ja"; case .en: "en"; case .auto: "auto" }
    }
    /// 中文模式下加提示词：输出简体、带标点。日语片段仍会保留日文原文。
    var prompt: String? { self == .zh ? "以下是普通话的句子，使用简体中文，带标点符号。" : nil }
}

@MainActor
final class Job: ObservableObject, Identifiable {
    let id = UUID()
    let source: URL
    @Published var status = "排队中"
    @Published var progress: Double = 0
    @Published var text = ""
    @Published var done = false
    @Published var failed = false
    @Published var savedTo: URL?
    @Published var recordedAt = ""
    @Published var errorDetail = ""
    init(source: URL) { self.source = source }
    var waiting: Bool { !done && !failed && status == "排队中" }
}

@MainActor
final class Transcriber: ObservableObject {
    static let shared = Transcriber()
    @Published var jobs: [Job] = []
    @Published var selected: UUID?
    @Published var lang: Lang = .zh
    private var running = false

    private var whisperCLI: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/whisper-cli") }

    func add(_ urls: [URL]) {
        for u in urls {
            let j = Job(source: u)
            jobs.append(j)
            if selected == nil { selected = j.id }
        }
        runNext()
    }

    func retry(_ job: Job) {
        job.failed = false
        job.errorDetail = ""
        job.progress = 0
        job.status = "排队中"
        runNext()
    }

    func runNext() {
        // 模型还没下载好时先排队，下载完成后再开始
        guard !running, FileManager.default.fileExists(atPath: ModelManager.modelURL.path),
              let job = jobs.first(where: { $0.waiting }) else { return }
        running = true
        selected = job.id
        let lang = lang, cli = whisperCLI
        Task {
            await Self.process(job, lang: lang, cli: cli)
            running = false
            runNext()
        }
    }

    private static func process(_ job: Job, lang: Lang, cli: URL) async {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let wav = tmp.appendingPathComponent("in.wav")
        let outBase = tmp.appendingPathComponent("out")

        job.status = "正在读取音频…"
        let info = await AudioDecoder.info(of: job.source)
        do {
            try await AudioDecoder.decodeToWhisperWAV(job.source, to: wav)
        } catch {
            job.failed = true
            job.status = error.localizedDescription
            return
        }

        job.status = "正在转文字… 0%"
        var args = ["-m", ModelManager.modelURL.path, "-l", lang.code, "-pp", "-otxt", "-of", outBase.path,
                    "-t", String(max(4, ProcessInfo.processInfo.activeProcessorCount - 2)),
                    // 防止"重复幻觉"：不把上一段的输出当作下一段的上下文
                    "-mc", "0",
                    // 不输出 [音乐]、(笑) 这类非语音标记
                    "-sns"]
        // 人声检测：跳过静音和噪音段，长录音里的空白不会再被"脑补"成重复的句子
        if let vad = Bundle.main.url(forResource: "ggml-silero-v5.1.2", withExtension: "bin") {
            args += ["--vad", "-vm", vad.path]
        }
        if let p = lang.prompt { args += ["--prompt", p, "--carry-initial-prompt"] }
        args.append(wav.path)

        let onLine: @Sendable (String) -> Void = { line in
            // whisper-cli 会打印："whisper_print_progress_callback: progress =  45%"
            guard let r = line.range(of: "progress =") else { return }
            let n = Double(line[r.upperBound...].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")) ?? 0
            Task { @MainActor in
                job.progress = n / 100
                job.status = "正在转文字… \(Int(n))%"
            }
        }
        let txt = outBase.appendingPathExtension("txt")
        var result = await runProcess(cli, args, onLine: onLine)
        if !result.ok || !FileManager.default.fileExists(atPath: txt.path) {
            // 偶发失败（比如 GPU 一时被占用）时自动重试一次
            Log.write("第一次转写失败，自动重试：\(job.source.lastPathComponent)\n" + result.summary)
            job.status = "出了点问题，正在重试…"
            job.progress = 0
            result = await runProcess(cli, args, onLine: onLine)
        }
        guard result.ok, let raw = try? String(contentsOf: txt, encoding: .utf8) else {
            Log.write("转写失败：\(job.source.lastPathComponent)\n参数：\(args.joined(separator: " "))\n" + result.summary)
            job.failed = true
            job.status = "转写失败"
            job.errorDetail = result.summary
            return
        }

        let lines = raw.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let body = collapseRepeats(lines).joined(separator: "\n")
        let when = info.recordedAt.map(formatDate) ?? "未知"
        var header = "录音时间：\(when)"
        if let d = info.duration { header += "\n时长：\(formatDuration(d))" }
        header += "\n文件：\(job.source.lastPathComponent)"
        let text = header + "\n\n" + body

        job.text = text
        job.recordedAt = when
        job.savedTo = save(text, nextTo: job.source)
        job.progress = 1
        job.done = true
        job.status = "完成"
    }

    /// 文字稿存在音频旁边；那里不能写的话，存到「文稿/MemoScribe」
    private static func save(_ text: String, nextTo source: URL) -> URL? {
        let name = source.deletingPathExtension().lastPathComponent + ".txt"
        let first = source.deletingLastPathComponent().appendingPathComponent(name)
        if (try? text.write(to: first, atomically: true, encoding: .utf8)) != nil { return first }
        let fallback = AppPaths.documents.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: AppPaths.documents, withIntermediateDirectories: true)
        return (try? text.write(to: fallback, atomically: true, encoding: .utf8)) != nil ? fallback : nil
    }

    struct RunResult: Sendable {
        var ok: Bool
        var code: Int32
        var signaled = false
        var tail: [String]
        var summary: String {
            let reason = code == -1 ? "无法启动 whisper-cli"
                : signaled ? "whisper-cli 被系统中止（信号 \(code)）" : "whisper-cli 退出码 \(code)"
            let lines = tail.filter { !$0.contains("progress =") }.suffix(8)
            return ([reason] + lines).joined(separator: "\n")
        }
    }

    private static func runProcess(_ exe: URL, _ args: [String], onLine: @escaping @Sendable (String) -> Void) async -> RunResult {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = exe
            p.arguments = args
            let pipe = Pipe()
            p.standardError = pipe
            p.standardOutput = FileHandle.nullDevice
            let splitter = LineSplitter(onLine)
            pipe.fileHandleForReading.readabilityHandler = { h in splitter.feed(h.availableData) }
            p.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                splitter.feed((try? pipe.fileHandleForReading.readToEnd()) ?? Data())
                let sig = proc.terminationReason == .uncaughtSignal
                cont.resume(returning: RunResult(ok: !sig && proc.terminationStatus == 0,
                                                 code: proc.terminationStatus, signaled: sig, tail: splitter.tail))
            }
            do { try p.run() } catch {
                cont.resume(returning: RunResult(ok: false, code: -1, tail: [error.localizedDescription]))
            }
        }
    }

    /// 最后一道保险：同一句话连续出现 3 次以上，基本是模型卡住了，只保留一次
    static func collapseRepeats(_ lines: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < lines.count {
            var j = i + 1
            while j < lines.count && lines[j] == lines[i] { j += 1 }
            let n = j - i
            out.append(lines[i])
            if n == 2 { out.append(lines[i]) }
            if n >= 3 { out.append("（以上这句被重复识别了 \(n) 次，已合并；这里可能是静音或听不清）") }
            i = j
        }
        return out
    }

    static func formatDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 EEEE HH:mm"
        return f.string(from: d)
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let t = Int(seconds.rounded())
        let h = t / 3600, m = t % 3600 / 60, s = t % 60
        return h > 0 ? "\(h)小时\(m)分\(s)秒" : (m > 0 ? "\(m)分\(s)秒" : "\(s)秒")
    }
}

private final class LineSplitter: @unchecked Sendable {
    private var buf = Data()
    private var lastLines: [String] = []
    private let lock = NSLock()
    var tail: [String] { lock.lock(); defer { lock.unlock() }; return lastLines }
    private let onLine: @Sendable (String) -> Void
    init(_ onLine: @escaping @Sendable (String) -> Void) { self.onLine = onLine }
    func feed(_ d: Data) {
        guard !d.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        buf.append(d)
        while let i = buf.firstIndex(where: { $0 == 10 || $0 == 13 }) {
            let line = String(decoding: buf[buf.startIndex..<i], as: UTF8.self)
            buf.removeSubrange(buf.startIndex...i)
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                lastLines.append(line); if lastLines.count > 40 { lastLines.removeFirst() }
            }
            onLine(line)
        }
    }
}

/// 日志：~/Library/Logs/MemoScribe/MemoScribe.log，方便用户反馈问题
enum Log {
    static let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/MemoScribe/MemoScribe.log")
    static func write(_ message: String) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

enum AppPaths {
    /// 从语音备忘录拖进来的录音和文字稿都放这里
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemoScribe", isDirectory: true)
    }
}
