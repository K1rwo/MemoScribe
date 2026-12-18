# Third-party notices / 第三方组件

MemoScribe 本身采用 MIT 许可证。它使用了以下开源组件：

| 组件 | 用途 | 许可证 | 来源 |
|---|---|---|---|
| whisper.cpp | 语音识别引擎（`whisper-cli`，随 App 分发，从源码编译） | MIT | https://github.com/ggml-org/whisper.cpp |
| Whisper large-v3-turbo 模型 | 语音识别模型（首次启动时下载，不随 App 分发） | MIT | https://github.com/openai/whisper ・ https://huggingface.co/ggerganov/whisper.cpp |
| Silero VAD v5.1.2（ggml 格式） | 人声检测，跳过静音段（随 App 分发） | MIT | https://github.com/snakers4/silero-vad ・ https://huggingface.co/ggml-org/whisper-vad |

各组件的完整许可证文本见其项目仓库；whisper.cpp 的许可证随 App 一起放在 `MemoScribe.app/Contents/Resources/whisper.cpp-LICENSE`。

音频解码使用 macOS 自带的 AVFoundation，不包含 FFmpeg。
