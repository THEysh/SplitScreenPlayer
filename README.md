<div align="center">

# SplitScreenPlayer

**跨平台多视频分屏与自由网格播放器**

基于 **Flutter 3 + `media_kit` (`libmpv`) + Riverpod 3** 构建，面向 **Windows / iOS / Android**（兼支持 macOS）的高性能多画面同播解决方案。

[![Release](https://img.shields.io/github/v/release/THEysh/SplitScreenPlayer?color=3b82f6&label=Release)](https://github.com/THEysh/SplitScreenPlayer/releases/latest)
[![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20iOS%20%7C%20Android-22c55e)](#-三端支持与安装说明)
[![Flutter](https://img.shields.io/badge/Flutter-3.x%20%2B%20libmpv-02569B?logo=flutter)](https://flutter.dev)
[![License](https://img.shields.io/badge/License-MIT-f59e0b)](LICENSE)

[核心特性](#-核心特性) · [界面预览](#-界面预览) · [三端安装](#-三端支持与安装说明) · [快速上手](#-使用指南) · [更新与镜像](#-更新与版本策略) · [本地开发](#-开发与构建) · [常见问题](#-常见问题-faq)

</div>

---

## 📖 项目简介

**SplitScreenPlayer** 是一款为「多画面同看」场景设计的跨端视频播放器——无论是同时观看多路体育赛事/电竞视角、同屏浏览局域网 NAS / Jellyfin 片库、对比本地视频素材，还是用自由网格铺满多路 IPTV 直播，都能在保持低卡顿、不重置进度的前提下完成独立控制。

### ✨ 核心特性

- **无损切布局 & 16 路常驻槽位池**：底层采用 `PlayerPoolService` 按需懒加载（最多支持 `4×4 = 16` 路），切换布局、拖拽交换窗口位置、进入/退出单独全屏时**不销毁纹理、不重置播放进度**。
- **内置分屏 + 可视化自由网格设计器**：
  - 快捷预设：`2窗分屏`、`3窗等分`、`3窗主从`（支持拖拽分割条调比例、双击重置）；
  - 独立全屏 **自由网格设计器**：支持 `1×1 ~ 4×4` 任意行列、快捷模板（`2×2`、`2×3`、`3×3`、`1大+5小`、`1大+7小`、`4×4`）、点击两格自由合并跨行/跨列大窗、一键拆分与**自定义模板收藏**。
- **丰富的视频源与开源解析生态**：
  - **本地 & 私有库**：本地视频（MP4/MKV/MOV/AVI/FLV/WebM 等，桌面端支持直接拖放多选）、Jellyfin / Emby / NAS 局域网直链（已针对 HTTP/1.0 MKV 做防断流重连优化）；
  - **IPTV / M3U 频道管理**：兼容标准 `#EXTM3U`（含分组、`#EXTVLCOPT` 请求头）与常见 TXT 频道表，支持本地导入、在线订阅、分组筛选、搜索与**勾选多路一键填满当前可见窗口**；
  - **网页视频直连 + 自动降级链**：内置 B站视频、B站直播、虎牙直播（纯 Dart `wsSecret` 动态重签）、Twitter/X（`FxTwitter`/`VxTwitter`）、YouTube（开源 `youtube_explode_dart`）及站内直出解析器；支持**桌面端本机 `yt-dlp`** 兜底（自动探测 WinGet/Scoop/Homebrew 路径）与**全端开源 `Cobalt` 远程解析网关**（iOS/Android 免重签同步更新）；
  - **跨平台 Cookie 凭证 & 清晰度上限 & 系统代理**：支持粘贴或导入 Netscape Cookie 跨端安全注入解析请求，可统一设置全局清晰度上限（最高 / 1080p / 720p / 480p）并自动跟随系统代理；设置页提供「支持的视频源」实时就绪状态总览卡片；
  - **剪贴板智能一键入窗**：从 Jellyfin / VLC / B站 / 虎牙 / X / YouTube 复制链接切回 App，顶部自动弹出轻提示条一键入窗或下载。
- **独立播放与多路音频混音**：
  - 每窗独立播放/暂停、250ms 局部节流进度条、倍速（`0.5x ~ 2.0x`）、画面比例（适应/裁剪/拉伸）、内嵌与外挂字幕（`.srt`/`.ass`/`.vtt`）、视频帧截图与后台流式离线下载；
  - 直播流自动展示红色 `● LIVE 直播中` 徽章与一键刷新重连，并拦截误下载；
  - 全局音频策略支持「**全部出声**」与「**仅激活窗口出声**」实时切换、一键静音其他窗口（Solo）与独立音量条。
- **分端深度体验优化**：
  - **Windows / 桌面端**：原生深色标题栏、完整键盘快捷键、文件拖放、自定义下载目录、下载完成与截图一键在文件管理器中定位选中；
  - **iOS / Android 移动端**：`VideoToolbox` / `MediaCodec` 硬解调优、可配置**最大并发播放路数保护**（默认 4 路自动暂停最早非激活窗防爆内存）、触控横滑快进 HUD、一键屏幕方向锁定（自动/横屏/竖屏）、iOS「文件」App 目录共享。
- **内置应用更新（直连 ↔ 镜像自动回退）**：设置页直接展示各端原生版本号，自动探测 GitHub 直连延迟并在网络受限时无缝切换镜像源，且支持双向失败回退与自定义镜像参数。

---

## 🖼️ 界面预览

> 截图均存放于 [`docs/screenshots/`](docs/screenshots/)，坚持**仅收录真实运行环境截图、不放占位图或虚构界面**。

### Windows 桌面端

| 主工作区（2窗分屏 + 顶部布局/混音栏 + B站剪贴板一键入窗） |
| :---: |
| ![Windows 主界面](docs/screenshots/win-main.png) |

> **说明**：以上为 Windows 10 实际运行截图。`v1.2.3` 新增的「自由网格设计页」「IPTV 多选填窗面板」「Cookie 凭证与清晰度上限」「支持的视频源状态总览与版本更新卡片」可在安装最新版后直接体验，后续将陆续补充更多桌面实机截图。

### iOS 与 Android 移动端截图说明

| 平台 | 当前截图状态 | 原因与替代说明 |
| :--- | :--- | :--- |
| **iOS (iPhone / iPad)** | 暂缺 `v1.2.3` 真机截图 | 本版本在 Windows 宿主机完成开发并通过云端 CI（GitHub Actions / Codemagic）打包，当前构建环境无已连接的物理 iPhone，按规范不伪造设备截图。安装 `v1.2.3` IPA 后欢迎补充至 `docs/screenshots/ios-main.png` 与 `docs/screenshots/ios-settings-update.png`。 |
| **Android** | 暂缺 `v1.2.3` 真机截图 | 当前宿主机未配置 Android 模拟器与连接真机，按规范不伪造截图。安装 `v1.2.3` APK 后欢迎补充至 `docs/screenshots/android-main.png` 与 `docs/screenshots/android-update.png`。 |

---

## 📦 三端支持与安装说明

所有版本均发布在 **[GitHub Releases](https://github.com/THEysh/SplitScreenPlayer/releases)**（最新稳定版：`v1.2.3`）。

| 平台 | 最低系统要求 | 安装包产物 | 获取与安装方式 |
| :--- | :--- | :--- | :--- |
| **Windows** | Windows 10 / 11 (x64) | `SplitScreenPlayer-v1.2.3-windows-x64.zip` | 在 [v1.2.3 Release](https://github.com/THEysh/SplitScreenPlayer/releases/tag/v1.2.3) 下载 ZIP，解压至任意无中文/只读权限限制目录，双击 `split_screen_player.exe` 即可运行。 |
| **iOS** | iOS 13.0+ (iPhone / iPad) | `SplitScreenPlayer-v1.2.3-ios-unsigned.ipa` | 1. 在 [v1.2.3 Release](https://github.com/THEysh/SplitScreenPlayer/releases/tag/v1.2.3)（或 Codemagic 构建产物）下载未签名 `.ipa`；<br>2. 使用 **Sideloadly / AltStore / SideStore** 登录免费 Apple ID 签名安装；<br>3. 首次打开前前往 iPhone `设置 → 通用 → VPN与设备管理` 信任开发者证书。详细图文见 [docs/ios_ci_guide.md](docs/ios_ci_guide.md)。 |
| **Android** | Android 7.0 (API 24)+ | `SplitScreenPlayer-v1.2.3-android-release.apk` | 在 [v1.2.3 Release](https://github.com/THEysh/SplitScreenPlayer/releases/tag/v1.2.3) 或 GitHub Actions `Build Android APK` 产物中下载 `.apk`，在手机端点击安装（首次需授予「允许安装未知来源应用」权限）。 |

---

## 🚀 使用指南

### 1. 快速上手（30 秒开播）
1. 启动应用后默认进入 **2窗分屏**，点击任意窗口的 **「本地文件」** 或 **「网络 URL / 收藏」**（Windows 可直接从资源管理器拖入多个视频文件到目标窗口）。
2. 如需切换更多画面，点击顶部 **「3窗等分」「3窗主从」**，或点击 **「自由网格」** 进入设计页，选预设模板（如 `2×2`、`1大+5小`）或点两格自由合并后点「应用并播放」。
3. 点击顶部 **「全部出声 / 仅激活窗口」** 或 **「静音其他」** 控制多路声音；点右上角 `^`（或按 `T`）收起顶部工具栏进入沉浸观影。

### 2. 主要功能操作说明

- **IPTV / M3U 多路填窗**：点击顶部电视图标（`IPTV / M3U 频道`）→ 导入本地 `.m3u/.txt` 或添加在线订阅 → 勾选多个频道 → 点击底部 **「一键填窗播放」**，自动按序填满当前所有可见窗口。
- **剪贴板智能入窗**：在 Jellyfin、VLC、B站、Twitter/X、YouTube 等软件复制视频链接后切回本应用，顶部自动弹出识别条，一键加入空窗/指定窗或后台下载。
- **下载与目录管理**：点播窗口底栏点击下载图标即可后台流式下载（可在顶部下载图标查看进度）；Windows 端在 **设置 → 默认下载路径** 可自由指定保存目录，iOS 下载文件自动保存在系统「文件」App → `我的 iPhone → SplitScreenPlayer`。
- **开启桌面 `yt-dlp` 与全端 `Cobalt`（进阶全网解析）**：
  - **Windows / macOS**：命令行安装 `winget install yt-dlp`（或 `brew install yt-dlp`），进入 **设置 → 开源视频源解析引擎** 点「重新检测」即可自动接管上千站点；
  - **iOS / Android / 全端**：在局域网主机或 NAS 运行开源 Cobalt 容器：
    ```bash
    docker run -d -p 9000:9000 -e API_URL=http://<主机IP>:9000 ghcr.io/imputnet/cobalt:11
    ```
    随后在 **设置 → Cobalt 远程解析网关** 填入地址并点击「测试连接」保存，手机端即可免重签获得全网解析能力。
- **移动端触控手势**：单击视频呼出/隐藏浮层（播放态 3.5 秒自动隐退）、双击播放/暂停、**左右横滑快退/快进**、顶部栏点击旋转图标切换屏幕方向锁定。

### 3. 桌面端快捷键（作用于当前激活窗口）

| 按键 | 功能 | 按键 | 功能 |
| :---: | :--- | :---: | :--- |
| `Space` | 播放 / 暂停 | `1` ~ `9` | 切换当前可见第 1~9 个激活窗口 |
| `M` | 静音 / 取消静音 | `←` / `→` | 快退 / 快进 5 秒 |
| `F` | 单独全屏 / 退出全屏 | `Esc` | 退出单独全屏 |
| `T` | 收起 / 展开顶部工具栏 | 拖拽窗口徽章 | 与另一窗口无损交换位置 |

---

## 🔄 更新与版本策略

### 版本号规范
本项目严格遵循 **[语义化版本（SemVer 2.0）](https://semver.org/lang/zh-CN/)**，统一以 `pubspec.yaml` 中的 `major.minor.patch+build` 为单一真相源，同步写入三端原生版本字段（Windows `Runner.rc`、Android `versionName/versionCode`、iOS `CFBundleShortVersionString/CFBundleVersion`）。

### 应用内自动更新与网络自适应机制
进入 **设置 → 版本与更新** 即可查看当前真实版本号并点击 **「检查更新」**：
1. **自动网络探测**：默认以 `HEAD`（`3500ms` 超时）探测 `api.github.com` 直连可用性与延迟；
2. **直连 ↔ 镜像双向回退**：
   - 直连正常 → 优先走 **GitHub 直连**；若拉取或下载中途失败，自动回退至 **镜像源**；
   - 直连超时/不通 → 自动切换 **镜像源**（默认 `https://ghfast.top`）；若镜像异常则自动回退直连；
3. **参数可配置**：点击卡片右上角 **「更新源设置」** 可自定义镜像地址（支持前缀代理或 `{url}` 模板）、探测超时与探测方式（`HEAD` / `GET`）；
4. **分端更新执行**：
   - **Windows**：自动下载安装包（`.exe`/`.msix` 拉起安装；`.zip` 自动打开目录高亮定位）；
   - **Android**：自动下载 `.apk` 并通过 `FileProvider` 调起系统安装器；
   - **iOS**：受系统沙盒约束不自安装，支持直接跳转 Release 页面或一键复制直连/镜像 `.ipa` 链接给 Sideloadly / AltStore 更新。

---

## 🛠️ 开发与构建

### 技术栈
- **框架与语言**：Flutter 3.x / Dart 3.x + `material_ui`
- **视频解码核心**：`media_kit` + `media_kit_video`（底层 `libmpv`，支持 `VideoToolbox` / `MediaCodec` / `auto-safe` 硬件解码）
- **状态管理与存储**：`flutter_riverpod` 3.x + `shared_preferences`
- **关键扩展**：`youtube_explode_dart`、`package_info_plus`、`file_picker`、`desktop_drop`、`wakelock_plus`

### 目录结构
```text
lib/
├── main.dart / app.dart                # 入口与全局深色主题
├── core/
│   ├── models/                         # 纯数据模型（布局、槽位、设置、IPTV、更新 SemVer）
│   ├── services/                       # 播放器池、下载、M3U解析、平台隔离、应用更新、存储
│   │   └── resolvers/                  # 插件化视频解析链（B站/B站直播/X/YouTube/yt-dlp/Cobalt）
│   └── utils/                          # 时间格式化、剪贴板链接检测
├── providers/                          # Riverpod 状态管理（slot/layout/settings/download/iptv/update）
└── features/
    ├── workspace/                      # 主工作区、顶栏、分屏容器、自由网格设计页
    ├── controls/                       # 单窗浮层、底栏、进度条（含 LIVE 态）、选源弹窗
    ├── playlist/                       # 单窗播放队列面板
    ├── iptv/                           # IPTV / M3U 频道管理与多选填窗面板
    ├── downloads/                      # 全局后台下载管理面板
    └── settings/                       # 设置页、开源解析引擎配置卡、版本与更新卡
```

### 本地运行与测试
```bash
# 1. 克隆仓库并安装依赖
git clone https://github.com/THEysh/SplitScreenPlayer.git
cd SplitScreenPlayer
flutter pub get

# 2. 静态分析与全量测试（单元测试 + 5 屏响应式矩阵 + 本地 HTTP 闭环 E2E + 更新回退测试）
flutter analyze
flutter test

# 3. 本地运行或打包
flutter run -d windows
flutter build windows --release
flutter build apk --release
flutter build ios --release --no-codesign
```

---

## 🤝 贡献与许可

欢迎提交 Issue 反馈问题、提出新特性建议或直接发起 Pull Request！

1. Fork 本仓库并创建特性分支（如 `feat/webdav-browser` 或 `fix/android-pip`）；
2. 遵循项目开发设计规范（详见 [docs/development_standards.md](docs/development_standards.md)）：`core/` 不依赖 `providers/` 或 `features/`，新增 `.dart` 文件 ≤ 300 行，单函数 ≤ 60 行，平台差异调用统一收口到 `core/services/`；
3. 提交前请确保 `flutter analyze` **0 issues** 且 `flutter test` 全部通过；
4. Commit 信息建议使用 Conventional Commits 风格（如 `feat: ...`、`fix: ...`、`docs: ...`），PR 描述中注明测试验证方式与影响范围。

本项目采用 **[MIT License](LICENSE)** 开源许可。

---

## ❓ 常见问题（FAQ）

<details>
<summary><strong>1. Windows 启动后视频黑屏、卡顿，或如何支持抖音/斗鱼/小红书？</strong></summary>

- 默认使用 `libmpv` `auto-safe` 硬解，请确保显卡驱动为较新版本。
- 如需支持斗鱼、虎牙、Twitch、抖音、小红书等上千站点，在命令行执行 `winget install yt-dlp` 安装后，在应用 **设置 → 开源视频源解析引擎** 中点击「重新检测」即可启用。
</details>

<details>
<summary><strong>2. iOS 用 Sideloadly 安装提示「不受信任的开发者」或 7 天到期怎么办？</strong></summary>

- 首次安装需在 iPhone 打开 `设置 → 通用 → VPN与设备管理`，点击你的 Apple ID 证书并选择「信任」。
- 免费 Apple ID 签名有效期为 7 天，到期后在 Sideloadly 覆盖重签即可，应用内已保存的布局偏好、收藏源和本地下载记录不会丢失。
</details>

<details>
<summary><strong>3. 点击「检查更新」失败或下载很慢怎么办？</strong></summary>

- 应用会先探测 GitHub 直连，超时（默认 3.5 秒）后自动切换至镜像源（默认 `https://ghfast.top`）。
- 若默认公益镜像临时波动，可进入 **设置 → 版本与更新 → 更新源设置**，将镜像地址替换为其他可用 GitHub 代理前缀，或适当调大/调小直连探测超时后重试。
</details>

<details>
<summary><strong>4. Android 点击「立即安装」无反应或被系统拦截？</strong></summary>

- Android 8.0+ 首次应用内安装 APK 需在系统弹窗中开启「允许来自此来源的应用」。如曾拒绝，请到手机 `设置 → 应用 → SplitScreenPlayer → 安装未知应用` 中打开权限后再次点击「立即安装」。
</details>

<details>
<summary><strong>5. 手机端多窗同时播放（如 3×3 网格）发烫或闪退怎么办？</strong></summary>

- 手机硬件解码器并发路数有限，进入 **设置 → 移动端最大并发播放路数**，建议保持默认 **4 路**（低配机型可调至 **2~3 路**），超限时应用会自动暂停最早的非激活窗口并保留进度，避免爆内存闪退。
</details>

<details>
<summary><strong>6. 为什么腾讯视频 / 爱奇艺 / 优酷网页链接无法直接播放？</strong></summary>

- 商业长视频平台正片普遍采用 Widevine / FairPlay 等商业 DRM 加密及动态账号签名，开源 `libmpv` 无法直接解密播放。建议使用 Jellyfin / Emby / NAS、IPTV / M3U、本地文件或公开无 DRM 平台链接。
</details>
