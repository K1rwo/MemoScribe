import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 处理"拖到程序坞图标"/"打开方式"：一次打开多个文件时 SwiftUI 的 onOpenURL 只收到第一个，所以用 AppKit 的接口
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in Transcriber.shared.add(urls) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MemoScribeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        WindowGroup("MemoScribe · 录音转文字") { RootView() }
            .windowToolbarStyle(.unified)
            .handlesExternalEvents(matching: [])  // 打开文件时不新开窗口
    }
}

struct RootView: View {
    @StateObject private var model = ModelManager()
    var body: some View {
        Group {
            if model.state == .ready { ContentView() } else { ModelSetupView(model: model) }
        }
        .onChange(of: model.state) { _, s in if s == .ready { Transcriber.shared.runNext() } }
        .frame(minWidth: 720, minHeight: 480)
    }
}

// MARK: - 首次启动：下载模型

struct ModelSetupView: View {
    @ObservedObject var model: ModelManager
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "waveform.and.mic").font(.system(size: 56)).foregroundStyle(.tint)
            Text("欢迎使用 MemoScribe").font(.title.weight(.semibold))
            Text("第一次使用需要下载语音识别模型（Whisper large-v3-turbo，约 1.6 GB）。\n只需下载一次，之后所有转写都在本机完成，不联网。")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)

            switch model.state {
            case .downloading(let p, let detail):
                ProgressView(value: p).frame(width: 320)
                Text(detail).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Button("取消") { model.cancel() }
            case .verifying:
                ProgressView().controlSize(.small)
                Text("正在校验模型文件…").foregroundStyle(.secondary)
            case .failed(let msg):
                Text(msg).foregroundStyle(.red).multilineTextAlignment(.center).frame(maxWidth: 440)
                buttons
            default:
                buttons
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button("下载模型") { model.download() }.buttonStyle(.borderedProminent).controlSize(.large)
            Button("选择已有的模型文件…") {
                let panel = NSOpenPanel()
                panel.message = "选择 ggml-large-v3-turbo.bin"
                if panel.runModal() == .OK, let url = panel.url { model.importModel(from: url) }
            }.controlSize(.large)
        }
    }
}

// MARK: - 主界面

struct ContentView: View {
    @ObservedObject private var t = Transcriber.shared
    @State private var targeted = false

    var body: some View {
        Group {
            if t.jobs.isEmpty {
                DropZone(targeted: targeted, pick: pick)
            } else {
                NavigationSplitView {
                    List(t.jobs, selection: $t.selected) { JobRow(job: $0).tag($0.id) }
                        .safeAreaInset(edge: .bottom) {
                            VStack(spacing: 6) {
                                Text(targeted ? "松手加入队列" : "继续拖入即可排队").font(.caption).foregroundStyle(.secondary)
                                Button("选择文件…", action: pick)
                            }.padding(10)
                        }
                        .navigationSplitViewColumnWidth(min: 200, ideal: 240)
                } detail: {
                    if let id = t.selected, let j = t.jobs.first(where: { $0.id == id }) { DetailView(job: j) }
                    else { Text("在左边选一个文件").foregroundStyle(.secondary) }
                }
            }
        }
        .toolbar {
            Picker("语言", selection: $t.lang) { ForEach(Lang.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
                .help("录音的语言（对之后加入的文件生效）。中日混杂请选「中文 / 中日混杂」")
        }
        .onDrop(of: [.fileURL, .audiovisualContent], isTargeted: $targeted) { providers in
            providers.forEach(receive)
            return true
        }
    }

    /// 访达拖来的是文件路径；语音备忘录拖来的是"文件承诺"，要让它先把音频导出来
    private func receive(_ p: NSItemProvider) {
        if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { t.add([url]) } }
            }
            return
        }
        guard let type = p.registeredTypeIdentifiers.compactMap({ UTType($0) })
            .first(where: { $0.conforms(to: .audiovisualContent) }) else { return }
        let suggested = p.suggestedName
        p.loadFileRepresentation(forTypeIdentifier: type.identifier) { tmp, _ in
            guard let tmp else { return }
            let dir = AppPaths.documents
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let base = ((suggested?.isEmpty == false) ? suggested! : tmp.deletingPathExtension().lastPathComponent)
                .replacingOccurrences(of: "/", with: "-")
            let ext = tmp.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? "m4a") : tmp.pathExtension
            var dest = dir.appendingPathComponent(base).appendingPathExtension(ext)
            var n = 2
            while FileManager.default.fileExists(atPath: dest.path) {
                dest = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext); n += 1
            }
            guard (try? FileManager.default.copyItem(at: tmp, to: dest)) != nil else { return }
            DispatchQueue.main.async { t.add([dest]) }
        }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .movie, .audiovisualContent]
        if panel.runModal() == .OK { t.add(panel.urls) }
    }
}

struct DropZone: View {
    var targeted: Bool
    var pick: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform.badge.plus").font(.system(size: 54))
                .foregroundStyle(targeted ? Color.accentColor : .secondary)
            Text("把录音拖到这里").font(.title2.weight(.medium))
            Text("可以直接从「语音备忘录」或访达拖进来，支持 m4a、mp3、wav、mp4 等，可一次拖多个")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("或者选择文件…", action: pick).padding(.top, 4)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8]))
            .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.4)))
        .padding(24)
    }
}

struct JobRow: View {
    @ObservedObject var job: Job
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(job.source.lastPathComponent).lineLimit(1).truncationMode(.middle)
            if job.done {
                Label(job.recordedAt, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
            } else if job.failed {
                Label(job.status, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
            } else {
                ProgressView(value: job.progress).controlSize(.small)
                Text(job.status).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }
}

struct DetailView: View {
    @ObservedObject var job: Job
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(job.source.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if job.done {
                    Button(copied ? "已复制" : "复制全部") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(job.text, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                    if let s = job.savedTo {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([s]) }
                    }
                }
            }
            if job.done {
                ScrollView {
                    Text(job.text).textSelection(.enabled).font(.system(size: 15)).lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                if let s = job.savedTo {
                    Text("已保存到：\(s.path)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } else {
                Spacer()
                HStack {
                    Spacer()
                    VStack(spacing: 12) {
                        if job.failed {
                            Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.red)
                        } else {
                            ProgressView(value: job.progress).frame(width: 260)
                        }
                        Text(job.status).foregroundStyle(.secondary)
                        if job.failed {
                            if !job.errorDetail.isEmpty {
                                ScrollView {
                                    Text(job.errorDetail).font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                }
                                .frame(maxWidth: 520, maxHeight: 140)
                                .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            HStack {
                                Button("重试") { Transcriber.shared.retry(job) }.buttonStyle(.borderedProminent)
                                Button("打开日志") { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) }
                            }
                        }
                    }
                    Spacer()
                }
                Spacer()
            }
        }
        .padding()
    }
}
