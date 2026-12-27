# Picktype — macOS 上的截屏识别、翻译、批量 OCR 和字幕工具

[![macOS](https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon%20%7C%20Intel-black?logo=apple)](https://developer.apple.com)
[![Swift](https://img.shields.io/badge/Swift-6.2%2B%20SwiftUI-F05138?logo=swift)](https://swift.org)
[![MLX](https://img.shields.io/badge/MLX-GPU%20%2B%20Neural%20Accelerator-blue)](https://github.com/ml-explore/mlx)

**Picktype**（原名 LocalOCR）在本机识别屏幕、图片、PDF 和漫画里的文字，翻译它们，并给音视频生成字幕。完整版本用于 Apple Silicon Mac；**Picktype Lite** 用于 Intel macOS 26 Mac。

---

## 下载安装（`v2.4.0`）

在 [**GitHub Releases**](https://github.com/wenkaijie27-rgb/Picktype/releases) 下载适合这台 Mac 的安装包，打开 `.dmg`，把 App 拖进「应用程序」（同时提供 `.zip` 与 `.sha256` 校验文件）。

| 版本 | 适用的 Mac | 安装包 | 包含什么 |
| --- | --- | --- | --- |
| **Picktype `v2.4.0`** | Apple Silicon（M 系列），macOS 26 以上 | `Picktype-AppleSilicon-v2.4.0-arm64.dmg` | 全部功能，模型与工具按需下载 |
| **Picktype Lite `v2.4.0`** | Intel，macOS 26 | `Picktype-Lite-v2.4.0-Intel-macOS26.dmg` | 截屏识别、翻译、长截屏、取色、会议录制、音视频与文档格式转换（免 Homebrew 直接下载 FFmpeg / Pandoc）；不需要 Python 和模型 |

> **从 LocalOCR 平滑升级**：`v2.0.x` 已更名为 **Picktype / Picktype Lite** 并换装全新浅/深色自适应图标，同时保留原有的 Bundle ID、签名证书名称、设置项、模型目录与系统权限，升级后无需重新配置。

> **首次打开**：App 没有付费的 Apple 开发者签名，macOS 可能提示“无法验证开发者”。到 **系统设置 › 隐私与安全性** 点 **仍要打开** 即可。把 App 放进「应用程序」后，可以在引导或设置里启用本机签名，更新后尽量保留已经给过的系统权限。

---

## 功能亮点

### 两个版本都有
- **更利落的响应与全联动实时流水线**：移除侧栏与选项切换的拖沓滑动动画，改为原生级瞬切；各工作台顶部流水线支持**纯只读悬停速览**（鼠标移向参数卡片不消失）、**点击直达并高亮下方对应设置**，且缺失依赖或条件未满足时**不再静默无响应**（如点击不可用的「排版精修」会抖动并弹出原因与跳转按钮）。文档转换、音视频转码、批量 OCR、视频字幕均按流水线顺序重排，次要项默认折叠（标题旁保留参数摘要胶囊）并配备**带撤销提示的「恢复默认」**。
- **免 Homebrew 按需下载 FFmpeg / Pandoc / Typst（Full & Lite 共享）**：针对 Intel Mac 上 Homebrew 停止提供预编译 Bottle 导致 `brew install ffmpeg` 失败的问题，内置 `ToolBinaryInstaller`，自动按 `arm64` / `x86_64` 从官方静态源（Evermeet、Martin Riedl、vanloctech、jgm/pandoc、typst/typst）下载到 `~/Library/Application Support/Picktype/bin`，自动去隔离、签名校验并支持手动指定路径。
- **可交互实时流水线与统一物理动效引擎**：各工作台顶部内置可折叠实时流水线带，采用 120Hz `Canvas` 传送带光点脉冲与旁路弧线（空闲 0% CPU/GPU），悬停显示模块科普与当前配置、点击跳转对应设置、支持右上角开关或向下拖出轨道跳过可选模块（必选锁抖动提示，虚线 `+` 占位随时恢复）；保留 3D 视差 / 液态玻璃悬停与滚轮数字过渡（完整版额外包含 8 工位字幕/批量漫画流水线、SSE 实时进度流与领域词库六层管道）。
- **零抢焦弹窗与 T=0 冻屏截屏**：按下快捷键或点击菜单栏弹窗截屏瞬间定格所有屏幕，下拉菜单与悬停提示不会收回；支持内存直传 Apple Vision 识别。
- **截屏翻译**：识别后翻译成你选的语言，可用 Google、微软、Apple 离线翻译；完整版还支持本地模型或自定义 API Key。
- **滚动长截屏 & 屏幕取色**：滚动自动拼接成一张长图，支持裁切、阴影开关与多格式导出；像素放大镜取色并自动复制色号。
- **音视频与文档格式转换（出版级电子书、PDF 书签、Word 模板与 FFmpeg 多轨转码）**：单文件或批量拖入。文档端内置 `TextEncodingDetector`（UTF-8 / UTF-16 / GB18030 / Big5 / Shift-JIS）与 TXT 多级卷章识别预览，导出主题自适应 **EPUB 3**（保留阅读器深色/护眼主题、默认中文首行缩进 2 字、封面自动压缩 ≤1600px、真实书名与语言标签、独立分章 XHTML）、带页眉页码与侧边栏书签的矢量 PDF、三套中文字体 `reference.docx` Word 模板、EPUB/HTML 转 Markdown 噪声清理与网页正文提取；AI 排版精修独立走 `/api/polish_markdown` 并拦截专用翻译模型防洗稿。音视频端提供容器-编码兼容矩阵、多音轨/章节/专辑封面/兼容字幕映射、竖屏防放大缩放、旋转镜像、按目标体积（MB）反推码率、GIF/WebP 专属参数面板、人声降噪、双遍响度归一化与可选双并发（完整版额外支持内置视觉版面识别扫描件及按需安装 `MarkItDown` / `Docling` 解析 `PDF / PPTX / XLSX`）。
- **会议录制**：使用 ScreenCaptureKit 录系统声音和麦克风，不给会议软件注入插件。默认按 `⌥⇧R` 开始/停止，状态栏红点可按需关闭。
- **全 App 撤销/重做与缓冲恢复默认**：设置顶栏提供 `↶`/`↷`（`⌘Z`/`⇧⌘Z`，文本框编辑优先）与区分「当前页 / 全部」的可撤销恢复默认弹窗。
- **排障与 AI 辅助诊断**：脱敏日志与 `.zip` 诊断包导出、区分「对话式引导 / 任务式 Agent / GitHub 问题报告」的三套 AI 排障提示词、白名单 `picktype-fix.json` 差异预览导入、默认关闭的 `127.0.0.1` 只读 MCP 服务与 `--cli` 命令行。

### 完整版（Apple Silicon）专属
- **模型选择 / 模型下载双页拆分 + 第三方权威评分**：分开管理「当前激活项」与「下载筛选」，一级能力下按细分角色钻取，展示 `OmniDocBench`、`olmOCR-Bench`、`Open ASR Leaderboard`、`AISHELL-1`、`WMT24++ / FLORES`、`JMangaBench_Hard` 等评分与原榜直链。
- **高级设置（框架层 + 模型层）**：可视化调节 MLX 常驻显存预算/Wired Limit/缓存上限、CoreML/ONNX 计算单元与编译缓存、Apple Vision、语音 VAD/说话人合并阈值，以及 VLM / 翻译 / 检测 / 擦字单模型覆盖，配套实时硬件诊断卡片。
- **批量 OCR / 漫画与 PDF 原位翻译**：支持 PDF、漫画 CBZ、图片批量识别与排版保留翻译。
- **视频字幕、校对重译与会议纪要导出**：音视频转写、说话人区分、领域词库纠错、字幕校对后按修改原文重译双语/仅译文字幕，并支持导出按说话人分组的 Markdown 会议纪要（可选 AI 摘要）。
- **局域网服务**：同一 Wi-Fi 下手机或电脑通过浏览器上传文件识别（默认关闭，开启后需要访问码）。

---

## 开发者从源码构建（可选）

```bash
git clone https://github.com/wenkaijie27-rgb/Picktype.git
cd LocalOCR

# 运行单元测试
swift test --package-path LocalOCR \
  -Xswiftc -plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

# 打包 Apple Silicon 完整版并安装到 ~/Applications/Picktype.app
bash LocalOCR/build.sh --run

# 生成双架构 Release 制品（dmg + zip + sha256）
bash LocalOCR/build.sh --release-dir /tmp/picktype-release --version v2.2.0
bash LocalOCR/build.sh --lite-intel --release-dir /tmp/picktype-release --version v2.2.0
```
