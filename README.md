<p align="center">
  <img src="docs/assets/Picktype-Icon-Preview.png" width="760" alt="Picktype Liquid Glass Icons" />
</p>

<h1 align="center">Picktype</h1>

<p align="center">
  <strong>macOS 原生全能截屏识别、翻译、批量 OCR / 漫画、视频字幕、会议录制与格式转换工作站</strong><br />
  Swift 6 · SwiftUI · AppKit · macOS 26 Liquid Glass · Apple Vision · MLX / CoreML / whisper.cpp
</p>

<p align="center">
  <a href="https://github.com/wenkaijie27-rgb/Picktype/releases/latest"><img src="https://img.shields.io/github/v/release/wenkaijie27-rgb/Picktype?label=Release" alt="Release" /></a>
  <img src="https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon%20%7C%20Intel-black?logo=apple" alt="macOS" />
  <img src="https://img.shields.io/badge/Swift-6.2%2B-F05138?logo=swift" alt="Swift 6.2+" />
  <img src="https://img.shields.io/badge/MLX-GPU%20%2B%20Neural%20Accelerator-blue" alt="MLX" />
</p>

---

## 下载与版本对比（`v2.9.1`）

前往 [**Releases 页面**](https://github.com/wenkaijie27-rgb/Picktype/releases/latest) 获取最新安装包及 `.sha256` 校验文件：

| 对比维度 | **Picktype（完整版）** | **Picktype Lite（Intel 版）** |
| :--- | :---: | :---: |
| **处理器架构** | Apple Silicon (`arm64`) | Intel (`x86_64`) |
| **最低系统版本** | macOS 26+ | macOS 26+ |
| **安装包** | `Picktype-AppleSilicon-v2.9.1-arm64.dmg/.zip` | `Picktype-Lite-v2.9.1-Intel-macOS26.dmg/.zip` |
| **T=0 冻屏截屏识别 & 即时翻译** | ✅ Apple Vision + MLX 精识别 + Google / Microsoft / Apple 离线 / BYOK | ✅ Apple Vision + Google / Microsoft / Apple 离线 / BYOK |
| **滚动长截屏 & 屏幕取色** | ✅ 多尺度防重影拼接、回滚续接、裁切导出、像素放大镜 | ✅ 100% 对等 |
| **会议录制（`⌥⇧R`）** | ✅ ScreenCaptureKit 系统音 + 麦克风（无插件注入）+ 纪要导出 | ✅ 纯录制工作台 100% 对等 |
| **文档 / EPUB 3 与音视频转码** | ✅ 全格式章节识别、PDF 书签、DOCX 模板、FFmpeg 多轨 matrix + MarkItDown/Docling | ✅ 核心转换 + 免 Homebrew 直装 FFmpeg / Pandoc / Typst |
| **6 态 Liquid Glass 图标** | ✅ 原生 `Assets.car`（Default / Dark / Clear / Tinted） | ✅ 100% 对等 |
| **撤销/重做 & AI 排障 / 只读 MCP** | ✅ 全 App `⌘Z`/`⇧⌘Z`、三模式排障提示词、异步只读 MCP、`--cli` | ✅ 100% 对等 |
| **本地 MLX 大模型 & 外置硬盘模型库** | ✅ 主模型库 + 多额外扫描根目录 + CoreML 实体化编译缓存 | —（零 Python / 零模型） |
| **批量 OCR & 漫画原位翻译** | ✅ 双层可搜索 PDF、CBZ 解包、LaMa 擦字补画、竖排排版 | — |
| **视频字幕 & 领域词库六层管道** | ✅ whisper.cpp / mlx-audio、说话人区分、校对重译、Token 配额可视化 | — |
| **局域网 Web 工作台** | ✅ 访问码保护、1 MB 流式上传、SSE 进度、HTTP 剪贴板兜底 | — |

> **从 LocalOCR 平滑升级**：保留原有的 Bundle ID、签名证书名称、设置项、模型目录与系统权限，升级后无需重新配置。

> **首次打开**：App 未附带付费 Apple 开发者签名；如提示“无法验证开发者”，前往 **系统设置 › 隐私与安全性** 点击 **仍要打开** 即可。移入「应用程序」后可在引导或设置中启用本机持久签名，应用内自动更新会严格校验 SHA-256 并在退出后原子替换、保留系统权限。

---

## 整体架构

```mermaid
flowchart TB
    subgraph UI["Picktype 原生界面 (macOS 26 Liquid Glass)"]
        Main["主窗口 (5 大工作台)\n截屏与工具 · 批量/漫画 · 视频字幕 · 会议录制 · 格式转换"]
        Popover["控制中心菜单栏弹窗\n自由拖拽网格 · 3D 视差 / 玻璃高亮"]
        Settings["独立设置窗口 (⌘,)\n双页模型管理 · 实时搜索 · 撤销/重做"]
        Strip["可交互实时流水线带\n120Hz Canvas · 240ms 交互浮窗 · 一键旁路"]
    end

    subgraph Core["LocalOCRCore · 核心调度与存储层"]
        Vault["ModelStorageVault\n书签化外置硬盘主库 + 多额外根目录"]
        Conv["文档 / 电子书 & 媒体转码引擎\n编码评分 · 全格式章节 · FFmpeg 防崩矩阵"]
        Lex["六层领域词库 & Token 配额\n会话词 · 纠错 · 开源词包"]
        Diag["排障与安全层\n异步只读 MCP · --cli · 自动更新 SHA-256 校验"]
    end

    subgraph Native["零依赖原生层 (Full & Lite 共享)"]
        SCK["ScreenCaptureKit\nT=0 冻屏 / 会议双轨录制"]
        Vision["Apple Vision OCR\n多语种内存直传"]
        Stitch["ScrollStitchEngine\n多尺度金字塔拼接 · 停滞防重影"]
        LAN["LANProxyServer\n访问码门禁 · 活跃保活代理"]
    end

    subgraph AI["本地 AI 引擎层 (Apple Silicon 完整版)"]
        Server["ocr_server.py\nMLX VLM/LLM · 预算防死锁 LRU · SSE"]
        Comic["comic_translator.py & translated-pdf\nONNX/CoreML LaMa · CoreText 竖排"]
        Speech["whisper-cli & speech_worker.py\nVAD · 说话人 · 显存定期清理"]
    end

    UI --> Core
    Core --> Native
    Core --> AI
    LAN -.-> Server
```

---

## 双轨核心流水线

```mermaid
flowchart LR
    subgraph TrackA["轨道 A：截屏 · 批量 · 漫画 · 字幕"]
        InA["屏幕 / PDF / CBZ / 视频"] --> Route["页面分流 & 音轨提取"]
        Route --> Rec["Apple Vision / MLX VLM\nwhisper.cpp / mlx-audio"]
        Rec --> Post["六层领域词库\n翻译 (本地 / 云端 / 在线)"]
        Post --> OutA["双层可搜索 PDF · 译制漫画\nSRT/ASS 字幕 · 会议纪要 MD"]
    end

    subgraph TrackB["轨道 B：文档 · 电子书 & 音视频转码"]
        InB["TXT / MD / DOCX / PDF\nMP4 / MKV / FLAC / GIF"] --> Probe["编码侦测 & 章节识别\nFFprobe 多轨 / 旋转 / 封面探针"]
        Probe --> Engine["Pandoc / Typst / WebKit\nFFmpeg 兼容矩阵 (硬件加速)"]
        Engine --> OutB["主题自适应 EPUB 3 · 书签 PDF\n定制 Word · 多轨音视频"]
    end
```

---

## `v2.9.1` 修复与增强：精准分段偏移 EPUB/PDF 目录、CoreML 文档转换接入与预览复制自动合段

- **精准 EPUB / PDF 目录锚定与引号修复（Full & Lite 对齐）**
  - 修复 [pdf_converter.py](pdf_converter.py) / [PDFDocumentInspector.swift](LocalOCR/Sources/LocalOCRCore/Tools/PDFDocumentInspector.swift) 中已有嵌入式目录时 `allow_heuristic` 反转导致对话/表格误判为章节的 bug；新增 `validate_pdf_toc` 自动识别偏移过期的旧目录并改用印刷目录重新锚定。
  - [toc_engine.py](toc_engine.py) 新增页眉剥离、单调非递减分段偏移锚定（兼容中段图版插页跳变）、多行标题合并后再平衡引号（修复 `5. “The Guy from Corporate America”` 与 `Laying Claim to “Share of Mind”`），并收紧 [searchable_pdf_builder.py](searchable_pdf_builder.py) 全宽正文行字号吸附及标题准入规则；两遍桥接完整识别 *Odyssey* 中段 16 页插图插页。
- **自研 `24 KB` CoreML 断行模型接入文档转换 & 预览复制自动合段（Full & Lite 共享）**
  - 新增 `ClipboardPDFReflowService.reflowDocumentMarkdown` 与 `pdf_converter.py --mark-ambiguous-breaks`，在 PDF 与 TXT 文档转换中真正调用 `LineBreakReflowClassifier.mlmodelc` 重组段落并接回断行连字符，结果写入质检报告与流水线遥测摘要。
  - 新增 `PDFCopyAutoReflowMonitor`（默认开启，仅在前台是预览/PDF 阅读器且非密码/非临时剪贴板时触发），设置页与 `2×2` 弹窗小组件提供开关及「还原原文」按钮，并接入备份与撤销/重做。
- **文档转换流水线透明化**
  - [PipelineBlueprintFactory.swift](LocalOCR/Sources/LocalOCRCore/Pipeline/PipelineBlueprintFactory.swift) 全面替换模糊文案，直接展示具体引擎（`PyMuPDF`/`PDFKit`、`自研 CoreML · 词典`、`印刷目录 · PDF 书签`、`Pandoc · EPUB 3` 与当前翻译引擎），并在 [InteractivePipelineView.swift](LocalOCR/Sources/LocalOCRCore/UI/InteractivePipelineView.swift) 节点卡片与悬停面板直出「本次结果」。

---

## `v2.9.0` 核心升级：Acrobat 级全宽选区与统一字号、工业级 EPUB/PDF 目录、CoreML 断行分类与剪贴板去断行

- **Acrobat 级双层 PDF 选区与字号统一**
  - [swift/vision_ocr.swift](swift/vision_ocr.swift) 提取 `VNRecognizedText.boundingBox(for:)` 词级坐标，并增加文档级主语种采样与拉丁主导页孤立装饰符汉字抑制（彻底消除 `可心`/`向心` 幻觉）；[searchable_pdf_builder.py](searchable_pdf_builder.py) 修复英文弯引号/破折号误判 `Heiti` 缺陷，采用零字节 WinAnsi `/PtHelv` 字体、页级统一字号 `sy`、ISO 32000-1 四旋转 `CropBox` 精确坐标与 `Tc → Tw → Tz` 安全补偿（实测 `Odyssey` p.15 选区中位覆盖 **`99.6%`**，`9.50pt` 单一字号覆盖 `99.5%` 字符，体积 `0.9834×`）。
- **工业级 EPUB / PDF 目录引擎（Full & Lite 对齐）**
  - 新增 [toc_engine.py](toc_engine.py) 并同步至 [PDFDocumentInspector.swift](LocalOCR/Sources/LocalOCRCore/Tools/PDFDocumentInspector.swift)：清理 VLM LaTeX 上标（`Paradigms(^{*})`）、严格门控小写句尾与轻微抖动正文（`my priority:`）、自动合并跨行章节号与标题（`8` + `A Company in Trouble` → `8. A Company in Trouble`）、自动解析印刷 `Contents`/`目录` 页并通过中位数偏移锚定到真实 PDF 页；修复照片图版漏检阻断杂志标题泄露；同步支持写入 PDF 书签（`doc.set_toc`）与可选 `Qwen3-0.6B/1.7B` / BYOK 单次 JSON 目录审校（`/api/review_toc`）。
- **零幻觉断行分类 + 自研 `24 KB` CoreML 模型 + 剪贴板 PDF 去断行（`⌥⇧J`，Full & Lite 共享）**
  - 新增 [text_reflow.py](text_reflow.py)（接入批量 `.md`/`.txt`/`.docx` 导出，自然段落并精准接回连字符，保留 `thirty-eight`/`full-year` 真复合词）与 `/api/classify_line_breaks`；原生 `CreateML` 训练 `LineBreakReflowClassifier.mlmodelc`（5,600 条样本、**`24 KB`**、验证准确率 **`97.86%`**）；新增 Full & Lite 共享 **剪贴板去断行** 工具（全局快捷键 `⌥⇧J`、控制中心小组件、顶部菜单与状态栏右键菜单、设置录制与备份撤销全支持）。

---

## `v2.8.0` 核心升级：OCR 可靠性重构、精准健康度评分与全链路排障日志

- **Apple Vision 引擎可靠性重构（Full & Lite 共享）**
  - 全线切回经典 `VNRecognizeTextRequest`（Revision 3，ANE/GPU），规避 macOS 26 新版 Swift Vision API 在密集扫描页静默丢字 30–45% 与整页 180° 倒置的缺陷；渲染统一对齐 `.cropBox` 与 0°/90°/180°/270° 页面旋转。
- **MLX 精识别保护与双层 PDF 防退化守卫**
  - 修复升级 MLX 后结果被 Vision 行覆盖的问题；[searchable_pdf_builder.py](searchable_pdf_builder.py) 新增逐页防退化保护（新层字数暴跌时保留旧层并告警）与 `Producer = Picktype Lossless OCR` 元数据更新。
- **精准 PDF 健康度评分与 7×–9× 体检加速**
  - 消除英文人名缩写与独立项目符号 `·` 误判，取消 `78` 硬封顶悬崖，改用连续评分公式；477 页体检从 `26.2s` 降至 `~3s`；批量 OCR 完成自动复检并展示 `健康度 X → Y` 前后对比；多页 PDF 拖入主窗自动转交批量 OCR。
- **全链路结构化 OCR 排障日志与测试隔离**
  - `server.log` 与 `app.jsonl` 完整记录批量/单图策略、页码规划、Vision/MLX 路由、防退化保护与前后健康度；单元测试自动隔离临时日志目录，不再污染用户日志；补全 AI 排障源码引用清单。

---

## 开发者从源码构建

```bash
git clone https://github.com/wenkaijie27-rgb/Picktype.git
cd Picktype

# 1. 代码规范与界面表面检查
python3 LocalOCR/scripts/ui_lint.py --check
python3 LocalOCR/scripts/surface_check.py --check

# 2. 运行 Python 与 Swift 全量测试（160 Python + 397 Swift）
.venv/bin/python -m unittest discover -s tests
swift test --package-path LocalOCR \
  -Xswiftc -plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

# 3. 打包安装 Apple Silicon 完整版（~/Applications/Picktype.app）
bash LocalOCR/build.sh --run

# 4. 生成双架构公开 Release 制品（DMG / ZIP / SHA256）
bash LocalOCR/build.sh --release-dir /tmp/picktype-release --version v2.8.0
bash LocalOCR/build.sh --lite-intel --release-dir /tmp/picktype-release --version v2.8.0
```
