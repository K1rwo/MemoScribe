# MemoScribe · 录音转文字

**把「语音备忘录」里的录音直接拖进来，就变成文字。**

MemoScribe 是一个 macOS 小工具：打开它，从「语音备忘录」App 里拖一条录音到窗口里，几分钟后就能拿到带录音时间的文字稿。不用先导出文件，不用找文件夹，也不用注册账号。

[中文](#中文) ・ [日本語](#日本語) ・ [English](#english)

---

## 中文

### 为什么做这个

macOS 的语音备忘录把录音藏在系统保护的文件夹里，大多数转文字工具都要你先"导出 → 找文件 → 再选择"。MemoScribe 只要**拖一下**。

### 功能

- 🎙️ **从语音备忘录直接拖拽**：也支持从访达拖入 m4a、mp3、wav、mp4 等音视频文件，可一次拖多个，自动排队
- 🕒 **自动写上录音时间**：读取录音里记录的录制时间和时长，写在文字稿开头
- 🇨🇳🇯🇵 **中日混杂也能认**：「中文 / 中日混杂」模式会输出简体中文，日语部分保留日文原文；另有日语、英语、自动识别模式
- 🔒 **完全本地运行**：识别在你的 Mac 上完成，录音不会上传到任何服务器
- 🧹 **防"重复幻觉"**：内置人声检测，自动跳过长时间的静音和噪音，避免同一句话被重复输出几百遍
- 📄 **自动保存**：文字稿存成 `.txt`，放在音频旁边；从语音备忘录拖入的录音和文字稿存在「文稿 › MemoScribe」

文字稿示例：

```
录音时间：2026年3月5日 星期四 15:30
时长：6秒
文件：测试录音.m4a

你好，这是一段测试录音，今天天气不错，我们下午三点开会。
```

### 安装

1. 从 [Releases](https://github.com/K1rwo/MemoScribe/releases) 下载 `MemoScribe-macOS-arm64.zip`，解压后把 `MemoScribe.app` 拖进「应用程序」文件夹。
2. **第一次打开**：因为没有苹果开发者签名，系统会拦下。请在「应用程序」里**右键 MemoScribe → 打开 → 打开**。只需这一次。
   - 如果没有"打开"按钮：前往「系统设置 › 隐私与安全性」，在页面下方点「仍要打开」。
3. 第一次启动会下载语音识别模型（约 1.6 GB，只下载一次）。无法访问 Hugging Face 时会自动改用国内镜像 hf-mirror.com。
   - 如果你已经有 `ggml-large-v3-turbo.bin`，可以点「选择已有的模型文件」，不用重新下载。

**系统要求**：Apple 芯片（M1 及以后）的 Mac，macOS 14 Sonoma 或更新版本。

### 使用

1. 打开 MemoScribe 和「语音备忘录」。
2. 在语音备忘录里选中录音，**拖进 MemoScribe 窗口**。
3. 等进度条走完，右边就是文字稿。可以「复制全部」，或者「在访达中显示」。

也可以把音频文件拖到程序坞里的 MemoScribe 图标上，或者右键音频文件选「打开方式 › MemoScribe」。

**速度参考**：在 M 系列芯片上，30 分钟的录音大约需要几分钟。

### 常见问题

**识别结果里出现同一句话重复很多次？**
这是 Whisper 模型遇到长时间静音或噪音时的已知问题。MemoScribe 已经默认开启人声检测并做了去重。如果仍然出现，文字稿里会标注"这里可能是静音或听不清"。

**中文变成了繁体？**
请选「中文 / 中日混杂」模式，不要用「自动识别」。

**录音存在哪里？**
从语音备忘录拖入的录音会复制一份到「文稿 › MemoScribe」，文字稿也在那里。原录音不会被修改。

**模型存在哪里？想删掉怎么办？**
在 `~/Library/Application Support/MemoScribe/`，删除这个文件夹即可。

### 从源码构建

需要 Apple 芯片 Mac 和 Xcode 命令行工具（`xcode-select --install`）。

```bash
git clone https://github.com/K1rwo/MemoScribe.git
cd MemoScribe
./build.sh          # 生成 dist/MemoScribe.app
./build.sh --zip    # 同时生成发布用的 zip
```

`build.sh` 会从官方源码编译 whisper.cpp（如果没有 cmake，会临时安装到 `.build/` 里），再编译 App 并打包。

### 原理

```
语音备忘录 / 访达
   │ 拖拽
   ▼
AVFoundation 解码 → 16kHz 单声道 WAV（同时读出录制时间、时长）
   ▼
whisper.cpp（Metal 加速）+ Silero 人声检测 + large-v3-turbo 模型
   ▼
去重 → 加上录音时间 → 显示并保存 .txt
```

### 许可证

MIT。第三方组件见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

---

## 日本語

**「ボイスメモ」の録音をドラッグするだけで文字起こし。**

- ボイスメモ App から録音を直接ウインドウへドラッグ＆ドロップ（Finder からの m4a / mp3 / wav / mp4 も可、複数同時 OK）
- 録音日時と長さを自動で冒頭に記載
- 中国語・日本語・英語に対応。中国語と日本語が混ざった録音は「中文 / 中日混杂」モードがおすすめ
- すべて Mac 上で処理。音声はどこにもアップロードされません
- 無音区間を自動でスキップし、同じ文が何百回も繰り返される Whisper 特有の問題を防止

**インストール**：[Releases](https://github.com/K1rwo/MemoScribe/releases) から zip をダウンロードし、`MemoScribe.app` を「アプリケーション」へ。初回は **右クリック → 開く** で起動してください（Apple の開発者署名がないため）。初回起動時に音声認識モデル（約 1.6 GB）を一度だけダウンロードします。

**動作環境**：Apple シリコン搭載 Mac、macOS 14 以降。

---

## English

**Drag a recording out of Voice Memos, get text.**

- Drag recordings straight from the Voice Memos app (or audio/video files from Finder) into the window; multiple files are queued
- Recording date/time and duration are written at the top of every transcript
- Chinese, Japanese, English, or auto-detect. Mixed Chinese–Japanese speech works best in "中文 / 中日混杂" mode
- 100% on-device with whisper.cpp + Metal; nothing is uploaded
- Built-in voice activity detection prevents Whisper's "repeated line" hallucinations on silence

**Install**: download the zip from [Releases](https://github.com/K1rwo/MemoScribe/releases), move `MemoScribe.app` to Applications, then **right-click → Open** the first time (the app is not notarized). The speech model (~1.6 GB) is downloaded once on first launch.

**Requirements**: Apple silicon Mac, macOS 14 Sonoma or later.

**Build from source**: `./build.sh` (needs Xcode Command Line Tools).

License: MIT. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
