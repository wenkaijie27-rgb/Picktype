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

## 下载与版本对比（`v2.5.0`）

前往 [**Releases 页面**](https://github.com/wenkaijie27-rgb/Picktype/releases/latest) 获取最新安装包及 `.sha256` 校验文件：

| 对比维度 | **Picktype（完整版）** | **Picktype Lite（Intel 版）** |
| :--- | :---: | :---: |
| **处理器架构** | Apple Silicon (`arm64`) | Intel (`x86_64`) |
| **最低系统版本** | macOS 26+ | macOS 26+ |
| **安装包** | `Picktype-AppleSilicon-v2.5.0-arm64.dmg/.zip` | `Picktype-Lite-v2.5.0-Intel-macOS26.dmg/.zip` |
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

## `v2.5.0` 核心可靠性与稳定性加固

- **长截屏重写与零重影体验**：全新 `ScrollStitchEngine` 采用多候选条带匹配与回滚无缝续接；滚动过快丢失重叠时**宁可暂停并高亮提示「滚太快，请稍微回滚一点」**，杜绝错位重复块与撕裂；修复截图、取色与会议录制在 Full & Lite 的 HUD 状态同步。
- **外置硬盘多根目录模型库 & CoreML 防崩**：新增 `ModelStorageVault`（书签化主仓库 + 多个可选额外扫描根目录），自动合并内置与外置盘模型；`CoreMLPackageMaterializer` 自动解引用 Hugging Face 三级相对软链并按内容指纹缓存编译后的 `.mlmodelc`，彻底根除移动模型后 `weight.bin` 不存在的报错。
- **全格式 EPUB 章节引擎 & 媒体转码防崩矩阵**：`TextEncodingDetector` 准确区分无 BOM UTF-16LE / GB18030 / Big5 / Shift-JIS；TXT / MD / DOCX / RTF / HTML / PDF 全格式统一支持多级章节识别、独立 `epubExcludedChapterLinesByPath` 勾选与 `page-progression-direction=rtl` 竖排 EPUB 3；修复 FFmpeg `loudnorm` 192 kHz 崩溃、`libopus` 采样率、奇数尺寸 `scale`、旋转后等比缩放、纯文本字幕流索引映射与封面图提取等全部 7 项 P0 问题。
- **可交互流水线 & 快捷键 / 弹窗打磨**：补齐全部 6 条流水线 34 个节点的准确动作提示与只读/可切换标记；AppKit `.applicationDefined` 悬停桥接（240ms 宽限期）确保鼠标移入浮窗不消失；修复取消/报错/回退时遥测卡在 `.running` 的问题；录制快捷键期间暂停全部 Carbon 热键并保留冲突检测。
- **后端并发、管道死锁、隐私与更新器全量加固**：
  - 修复 `PicktypeLocalMCPServer` 在后台队列调用 `MainActor.assumeIsolated` 引发的必现 `SIGTRAP`（Full & Lite 均改为 `async` + `await MainActor.run`）。
  - 彻底移除本地 MLX 提示词泄漏时静默回退 Google 的隐私泄漏路径；修复微软回退 Google 时的缓存键污染与 `httpx.Client` 并发关闭竞态。
  - 修复 `comic_translator.py` 必现 `TypeError`、`mlx_memory.py` 锁内卸载 ABBA 死锁、`onnx_inpaint.py` CoreML 缓存与 `[-1, 1]` 反归一化、`speech_worker.py` 长录音显存增长、`translated_pdf.swift` `SIGPIPE` 与 `ocr_server.py` 任务表无限膨胀。
  - 消除 `subtitle_worker.py`、`ocr_server.py`、`pdf_translator.py`、`SubtitleManager`、`ModelRuntimeAdapters` 与 `AppUpdateManager` 的 64 KB 管道死锁（统一 `SIGKILL` 升级与孤儿孙进程防阻塞）。
  - `MLXServerManager` 改用带鉴权的 `/api/runtime/diagnostics` 探活；`BatchOCRManager` 遇 `404`/`401`/`403` 即时终止；`AppUpdateManager` 支持 `Range: bytes=0-0` 兜底与退出后安全原子替换；`web_ui.html` 补齐非 HTTPS 剪贴板回退、`subTrModel` 模型选择器与 `401` 刷新 / `404` 止损。

---

## 开发者从源码构建

```bash
git clone https://github.com/wenkaijie27-rgb/Picktype.git
cd Picktype

# 1. 代码规范与界面表面检查
python3 LocalOCR/scripts/ui_lint.py --check
python3 LocalOCR/scripts/surface_check.py --check

# 2. 运行 Python 与 Swift 全量测试（140 Python + 358 Swift）
.venv/bin/python -m unittest discover -s tests
swift test --package-path LocalOCR \
  -Xswiftc -plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

# 3. 打包安装 Apple Silicon 完整版（~/Applications/Picktype.app）
bash LocalOCR/build.sh --run

# 4. 生成双架构公开 Release 制品（DMG / ZIP / SHA256）
bash LocalOCR/build.sh --release-dir /tmp/picktype-release --version v2.5.0
bash LocalOCR/build.sh --lite-intel --release-dir /tmp/picktype-release --version v2.5.0
```
