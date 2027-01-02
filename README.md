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

## 下载与版本对比（`v2.7.0`）

前往 [**Releases 页面**](https://github.com/wenkaijie27-rgb/Picktype/releases/latest) 获取最新安装包及 `.sha256` 校验文件：

| 对比维度 | **Picktype（完整版）** | **Picktype Lite（Intel 版）** |
| :--- | :---: | :---: |
| **处理器架构** | Apple Silicon (`arm64`) | Intel (`x86_64`) |
| **最低系统版本** | macOS 26+ | macOS 26+ |
| **安装包** | `Picktype-AppleSilicon-v2.7.0-arm64.dmg/.zip` | `Picktype-Lite-v2.7.0-Intel-macOS26.dmg/.zip` |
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

## `v2.7.0` 核心升级：无损双层可搜索 PDF 引擎、增量补跑与长截屏提示优化

- **对象级无损双层可搜索 PDF 引擎（`searchable_pdf_builder.py`）**
  - 基于 PyMuPDF `get_texttrace()` 精准区分原生矢量文字与旧 `3 Tr` 隐藏 OCR 层；剥离旧 OCR 层后再写入新层，彻底杜绝复制双倍行与旧层错字叠加。
  - 字节级保留原图流、书签/TOC 与超链接，采用零字节内置字体（`helv` / `china-s` / `japan` / `korea`）与 `garbage=4 / deflate / use_objstms` 压缩（477 页扫描书 `Odyssey` 实测 `102.17 MB → 101.71 MB`，`0.9956×`，杜绝旧版 Quartz 重绘导致的体积暴涨）。
- **批量 OCR 已有文字层三态策略与增量补跑**
  - 新增 `bin/vision-ocr --pages` 按页识别；默认「增量补跑」（跳过原生矢量页与干净 OCR 页，仅识别缺字页并替换脏旧 OCR 层），支持切为「全本替换旧 OCR」或「仅补跑缺字页」。
  - 拖入 PDF 自动体检并在完成后展示体积变化与处理页数统计；支持从「文档转换」带着体检结果转入批量 OCR。
- **文档转换异常页修复侧边保存无损 `_ocr.pdf`**
  - Full 版在「补跑异常页 OCR」时可选勾选「同时保存修复后的无损双层 PDF」，在输出目录旁生成 `<原名>_ocr.pdf`（永不覆盖源文件）并在质检报告中展示路径。
- **滚动长截屏「滚太快」状态锁存与顶置悬浮提示**
  - 新增 `ScrollWarningLatch` 状态机（最短滞留 1.8s + 丢轨期间常驻 + 回滚续接成功后 1.5s 绿色确认），在录屏选框顶部绘制不进入捕获画面的高对比度橙/绿状态浮条，收紧丢轨恢复阈值，不再一闪而过。

---

## 开发者从源码构建

```bash
git clone https://github.com/wenkaijie27-rgb/Picktype.git
cd Picktype

# 1. 代码规范与界面表面检查
python3 LocalOCR/scripts/ui_lint.py --check
python3 LocalOCR/scripts/surface_check.py --check

# 2. 运行 Python 与 Swift 全量测试（155 Python + 389 Swift）
.venv/bin/python -m unittest discover -s tests
swift test --package-path LocalOCR \
  -Xswiftc -plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

# 3. 打包安装 Apple Silicon 完整版（~/Applications/Picktype.app）
bash LocalOCR/build.sh --run

# 4. 生成双架构公开 Release 制品（DMG / ZIP / SHA256）
bash LocalOCR/build.sh --release-dir /tmp/picktype-release --version v2.7.0
bash LocalOCR/build.sh --lite-intel --release-dir /tmp/picktype-release --version v2.7.0
```
