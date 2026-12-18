import CryptoKit
import Foundation

/// 负责识别模型：首次启动时下载，保存在 ~/Library/Application Support/MemoScribe/
@MainActor
final class ModelManager: NSObject, ObservableObject {
    nonisolated static let fileName = "ggml-large-v3-turbo.bin"
    nonisolated static let expectedSize: Int64 = 1_624_555_275
    nonisolated static let expectedSHA256 = "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69"
    /// 官方地址，以及国内可用的镜像
    static let sources = [
        URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin")!,
        URL(string: "https://hf-mirror.com/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin")!,
    ]

    enum State: Equatable {
        case missing
        case downloading(progress: Double, detail: String)
        case verifying
        case ready
        case failed(String)
    }

    @Published var state: State = .missing

    nonisolated static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemoScribe", isDirectory: true)
    }
    nonisolated static var modelURL: URL { directory.appendingPathComponent(fileName) }

    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var sourceIndex = 0
    private var continuation: CheckedContinuation<URL, Error>?

    override init() {
        super.init()
        if let size = try? FileManager.default.attributesOfItem(atPath: Self.modelURL.path)[.size] as? Int64,
           size == Self.expectedSize {
            state = .ready
        }
    }

    func download() {
        guard state != .ready else { return }
        sourceIndex = 0
        Task { await runDownload() }
    }

    func cancel() {
        task?.cancel()
        session?.invalidateAndCancel()
        state = .missing
    }

    /// 让用户选一个已经下载好的模型文件（比如从别的 whisper 工具里拿来的）
    func importModel(from url: URL) {
        state = .verifying
        Task.detached {
            do {
                try await Self.verify(url)
                try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: Self.modelURL)
                // APFS 上是"克隆"，不额外占空间
                try FileManager.default.copyItem(at: url, to: Self.modelURL)
                await MainActor.run { self.state = .ready }
            } catch {
                await MainActor.run { self.state = .failed(error.localizedDescription) }
            }
        }
    }

    private func runDownload() async {
        while sourceIndex < Self.sources.count {
            let src = Self.sources[sourceIndex]
            state = .downloading(progress: 0, detail: "正在连接 \(src.host ?? "")…")
            do {
                let tmp = try await fetch(src)
                state = .verifying
                try await Self.verify(tmp)
                try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: Self.modelURL)
                try FileManager.default.moveItem(at: tmp, to: Self.modelURL)
                state = .ready
                return
            } catch let e as URLError where e.code == .cancelled {
                return
            } catch {
                sourceIndex += 1
                if sourceIndex >= Self.sources.count {
                    state = .failed("下载失败：\(error.localizedDescription)。请检查网络后重试，或者选择已有的模型文件。")
                }
            }
        }
    }

    private func fetch(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 30
            let s = URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
            self.session = s
            let t = s.downloadTask(with: url)
            self.task = t
            t.resume()
        }
    }

    nonisolated static func verify(_ url: URL) async throws {
        struct Bad: LocalizedError { var errorDescription: String? }
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        guard size == expectedSize else {
            throw Bad(errorDescription: "模型文件大小不对（需要 large-v3-turbo 模型）")
        }
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var hasher = SHA256()
        while let chunk = try fh.read(upToCount: 8 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard hex == expectedSHA256 else { throw Bad(errorDescription: "模型文件校验失败，可能下载不完整") }
    }
}

extension ModelManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData _: Int64, totalBytesWritten done: Int64, totalBytesExpectedToWrite total: Int64) {
        let all = total > 0 ? total : ModelManager.expectedSize
        let p = Double(done) / Double(all)
        let detail = String(format: "%.0f MB / %.0f MB", Double(done) / 1e6, Double(all) / 1e6)
        MainActor.assumeIsolated { self.state = .downloading(progress: p, detail: detail) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // 系统会马上删掉 location，先挪到自己的临时位置
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bin")
        let result: Result<URL, Error>
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            result = .failure(URLError(.badServerResponse))
        } else {
            do { try FileManager.default.moveItem(at: location, to: keep); result = .success(keep) }
            catch { result = .failure(error) }
        }
        MainActor.assumeIsolated {
            self.continuation?.resume(with: result); self.continuation = nil
            session.finishTasksAndInvalidate()
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        MainActor.assumeIsolated {
            self.continuation?.resume(throwing: error); self.continuation = nil
        }
    }
}
