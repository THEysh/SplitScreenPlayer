# 跨端分屏播放器（SplitScreenPlayer）完整开发方案

> **技术选型**：Flutter 3.x (Dart 3.x) + `media_kit` (libmpv 内核) + Riverpod  
> **目标平台**：Windows、macOS、Android

---

## 1. 架构总览与核心难点解法

分屏播放器最核心的工程挑战是：**多路高清并发解码**、**切换布局/交换窗口/全屏时不中断播放**、**多路音频灵活混音**。

### 1.1 播放器与 UI 解耦架构（不中断切布局的关键）

传统写法将播放器实例绑定在页面 Widget 的 `State` 中，一旦布局结构从「等分」切到「主从」或「交换窗口」，Widget 树发生变化就会导致播放器销毁重建。

本方案采用 **固定槽位池（Slot Pool）+ 纹理复用** 架构：

```mermaid
flowchart TD
    subgraph StateLayer["全局状态层 (Riverpod)"]
        Pool["PlayerPool (固定 3 个常驻槽位: Slot 0 / 1 / 2)"]
        P0["Slot 0: Player + VideoController + Playlist"]
        P1["Slot 1: Player + VideoController + Playlist"]
        P2["Slot 2: Player + VideoController + Playlist"]
        Layout["LayoutState (2/3窗、等分/主从、slotOrder、splitRatios、fullscreenSlot)"]
        Audio["AudioPolicy (全出声 / 仅激活窗口出声)"]
    end

    subgraph UILayer["视图排版层 (仅决定位置与尺寸)"]
        Grid["SplitLayoutContainer"]
        V0["VideoPane(slotId: order[0])"]
        V1["VideoPane(slotId: order[1])"]
        V2["VideoPane(slotId: order[2])"]
    end

    Pool --> P0 & P1 & P2
    P0 & P1 & P2 -->|GPU Texture 绑定| Grid
    Layout -->|控制排版/顺序/比例| Grid
    Audio -->|计算实际音量下发| P0 & P1 & P2
    Grid --> V0 & V1 & V2
```

* **常驻实例**：App 启动后按需初始化最多 3 个 `Player` 与 `VideoController` 实例并托管在 Riverpod 中，生命周期与页面布局完全解耦。
* **无损切布局**：切换「2窗 / 3窗」、「等分 / 主从」、「交换位置」或「单独全屏」时，只改变 `LayoutState` 中的排版参数和 `slotOrder`，`Video(controller: slot.controller)` 直接复用底层 GPU 纹理，**零黑屏、不重置进度**。
* **2 窗模式节能**：切到 2 窗口模式时，隐藏的第 3 槽位可自动暂停（保留播放进度），切回 3 窗口时可立即续播。

### 1.2 多路音频混音策略

每个窗口维护独立的「用户设定音量 `userVolume` (0~100)」和「独立静音状态 `isMuted`」，同时结合全局音频策略动态计算实际下发给 `Player.setVolume()` 的值：

* **策略 A：全部出声（`allActive`）**
  * 实际音量 = `isMuted ? 0 : userVolume`
* **策略 B：仅激活窗口出声（`activeOnly`）**
  * 若为当前 `activeSlotId`：实际音量 = `isMuted ? 0 : userVolume`
  * 其他窗口：实际音量 = `0`（但不覆盖用户原本的 `userVolume` 和 `isMuted` 状态，切换激活窗口后自动恢复）
* **快捷操作**：提供「一键静音其他窗口（Solo）」，将非当前激活窗口的 `isMuted` 设为 `true`。

---

## 2. 技术栈与依赖清单

| 模块 | 推荐库 | 用途说明 |
| :--- | :--- | :--- |
| **视频解码与渲染** | `media_kit`, `media_kit_video`, `media_kit_libs_video` | 基于 libmpv/FFmpeg，全平台硬解，支持 MP4/MKV/HLS/倍速/字幕/截图 |
| **状态管理** | `flutter_riverpod` | 管理槽位池、布局状态、音频策略与局部精准刷新 |
| **本地文件选择** | `file_picker` | Windows/macOS/Android/iOS 选取本地视频文件 |
| **相册视频选择** | `image_picker`（或 `wechat_assets_picker`） | iOS/Android 从系统相册选取视频 |
| **本地持久化** | `shared_preferences` | 保存布局偏好、默认音频策略、常用视频源、上次会话（JSON 序列化） |
| **桌面窗口控制** | `window_manager` | Windows/macOS 窗口最小尺寸、全屏、标题栏控制 |
| **桌面文件拖放** | `desktop_drop` | 支持从 Windows/macOS 资源管理器直接把视频拖入指定窗口播放 |
| **屏幕常亮** | `wakelock_plus` | 任意窗口正在播放时防止移动端自动息屏 |
| **权限管理** | `permission_handler` | Android/iOS 存储与媒体读取权限申请 |

---

## 3. 核心数据模型设计

```dart
/// 视频来源类型
enum MediaSourceType { localFile, gallery, networkUrl }

/// 单个媒体项
class MediaItem {
  final String id;
  final String title;
  final String uri; // 本地路径或网络 URL
  final MediaSourceType sourceType;
}

/// 播放列表循环模式
enum PlaylistLoopMode { none, single, sequentialLoop }

/// 画面比例适配模式
enum VideoAspectFit { contain, cover, fill } // 适应 / 裁剪 / 拉伸

/// 单个窗口槽位状态（不含高频 position，position 走独立 Stream 避免全树重绘）
class SlotState {
  final int slotId; // 0, 1, 2
  final List<MediaItem> playlist;
  final int currentIndex;
  final PlaylistLoopMode loopMode;
  final double userVolume; // 0.0 ~ 100.0
  final bool isMuted;
  final double playbackRate; // 0.5, 1.0, 1.25, 1.5, 2.0
  final VideoAspectFit fit;
  final bool isPlaying;
  final bool isBuffering;
}

/// 布局模式
enum SplitLayoutType {
  twoEqual,       // 2 窗口等分
  threeEqual,     // 3 窗口等分
  masterDetail,   // 主从布局（1 大窗 + 2 小窗）
}

/// 全局布局与窗口管理状态
class LayoutState {
  final SplitLayoutType layoutType;
  final List<int> slotOrder; // 例如 [0, 1, 2]，交换窗口只需交换此列表元素
  final int activeSlotId;    // 当前激活窗口（用于快捷键、仅激活出声）
  final int? fullscreenSlotId; // 非空时仅全屏展示该槽位
  final double primarySplitRatio;   // 主分割线比例（默认 0.5 或 0.65）
  final double secondarySplitRatio; // 次分割线比例（默认 0.5）
}

/// 全局设置
enum AudioPolicy { allActive, activeOnly }
enum BackgroundPolicy { pauseAll, keepPlaying }
```

---

## 4. 工程目录结构规划

采用清晰的功能分层（Feature-First）结构，便于后续迭代与维护：

```text
lib/
├── main.dart                         # MediaKit.ensureInitialized() 与 ProviderScope 入口
├── app.dart                          # MaterialApp 主题（深色播放器风格为主）
├── core/
│   ├── models/                       # MediaItem, SlotState, LayoutState, AppSettings
│   ├── services/
│   │   ├── player_pool_service.dart  # 管理 3 个 libmpv Player/VideoController 实例
│   │   ├── media_picker_service.dart # 封装本地文件 / 相册 / URL 输入
│   │   └── storage_service.dart      # SharedPreferences 持久化读写
│   └── utils/
│       └── time_formatter.dart       # 进度时间格式化等工具
├── providers/
│   ├── slot_providers.dart           # 每个槽位的播放控制、音频计算、队列调度
│   ├── layout_provider.dart          # 布局切换、窗口交换、比例拖拽、全屏控制
│   └── settings_provider.dart        # 音频策略、后台策略、常用源管理
└── features/
    ├── workspace/                    # 主分屏工作区
    │   ├── workspace_page.dart       # 顶部/侧边工具栏 + 分屏容器 + 快捷键绑定
    │   ├── split_layout_view.dart    # 响应横竖屏与 2/3 窗、主从布局、拖拽分割条
    │   └── video_pane.dart           # 单窗口容器（视频纹理 + 悬浮控制层 + 拖放接收）
    ├── controls/                     # 播放器浮层控件
    │   ├── pane_overlay.dart         # 播放/暂停、进度条(局部Stream)、音量、倍速、全屏
    │   └── media_source_dialog.dart  # 添加本地文件 / 相册 / 网络 URL 弹窗
    ├── playlist/                     # 单窗口播放列表抽屉/弹窗
    │   └── playlist_sheet.dart
    └── settings/                     # 设置页（默认布局、音频策略、常用视频源）
        └── settings_page.dart
```

---

## 5. 跨端适配与性能稳定性设计

### 5.1 布局自适应与交互一致
* **移动端（iOS / Android）**：
  * 竖屏时：2 窗口采用「上下等分」，3 窗口主从采用「上大 + 下二小」。
  * 横屏时：2 窗口采用「左右等分」，3 窗口主从采用「左大 + 右二小」。
  * 交互：单击窗口激活并显隐控制条，双击播放/暂停，长按或拖拽顶部手柄交换窗口位置。
* **桌面端（Windows / macOS）**：
  * 鼠标悬停窗口时自动浮现控制条，移出后自动隐藏，保持画面纯净。
  * 分割线支持鼠标拖拽实时调整窗口比例（限制最小比例 0.2，防止窗口被压没）。
  * 支持从系统资源管理器直接将本地视频文件拖放到对应窗口播放。
  * 快捷键绑定（作用于当前 `activeSlotId`）：`Space` 播放/暂停、`1`/`2`/`3` 切换激活窗口、`M` 静音、`F` 单窗全屏、`←`/`→` 快退/快进 5 秒。

### 5.2 性能与稳定性保障
1. **局部刷新进度条**：绝对不要把每秒高频变化的 `position` 放进顶层 `SlotState` 触发整个分屏页面重绘。进度条组件直接 `StreamBuilder` 监听 `player.stream.position`，保证 3 路同时播放时 UI 帧率稳定在 60fps。
2. **硬解优先 + 软解兜底**：`media_kit` 默认开启硬件解码（Windows D3D11、Android MediaCodec、iOS VideoToolbox），在遇到极端编码格式时自动回退软解。
3. **音频焦点防抢占**：
   * **iOS**：配置 `AVAudioSession` Category 为 `playback` 并开启 `mixWithOthers` 选项，防止多实例互相静音。
   * **Android**：确保多 `Player` 实例不互相触发 `AudioFocus` 暂停，由 App 层的 `AudioPolicy` 统一接管音量。
4. **后台策略监听**：通过 Flutter 原生 `AppLifecycleListener` 监听切后台事件，按用户设置执行「全部暂停」或「保持后台播放」。

---

## 6. 分阶段开发计划（里程碑）

### Phase 0：工程初始化与环境验证
* 确认 Flutter SDK 环境（Windows 桌面构建需安装 Visual Studio C++ 桌面开发组件；Android 需 Android SDK；iOS 后续在 macOS/Xcode 或云构建打包）。
* 初始化 Flutter 工程，集成 `media_kit` 与 `flutter_riverpod`。
* **验收标准**：在 Windows（或手机模拟器/真机）上能同时流畅播放 2 个测试视频，无崩溃、无音频抢占。

### Phase 1：MVP 最小可用版本（核心闭环）
* 实现 `PlayerPoolService`（3 路常驻播放器）与 `LayoutProvider`。
* 支持 **2 窗口等分 / 3 窗口等分 / 3 窗口主从布局** 切换，且**切换时不中断播放**。
* 每窗口独立选择视频源：**本地文件、系统相册（移动端）、网络 URL**。
* 每窗口独立控制：**播放/暂停、进度条拖动、独立音量与静音**。
* 顶部全局工具栏：**布局切换按钮 + 音频模式切换（全出声 / 仅激活窗口出声）+ 一键静音其他**。
* **验收标准**：完整跑通 MVP 所有需求，切布局、切音频策略丝滑无卡顿。

### Phase 2：窗口管理与增强播放能力
* **单独全屏 / 退出全屏**（同样不中断播放）。
* **窗口交换位置**（按钮交换 + 拖拽交换）与 **拖拽分割线调整窗口大小**。
* **播放列表/队列**：每个窗口独立维护播放队列，支持顺序播放、单曲循环、列表循环、切下一个、清空/替换当前源。
* **进阶播放控制**：倍速播放（0.5x ~ 2.0x）、画面比例适配（适应 / 裁剪 / 拉伸）、**字幕支持**（内嵌字幕轨切换 + 外挂 `.srt`/`.ass`/`.vtt` 字幕加载）。
* 桌面端 **文件拖入播放** 与 **基础快捷键**。

### Phase 3：持久化、专业功能与多端发布打磨
* **设置与持久化**：记住上次布局与播放源（可选开关）、保存常用视频源收藏夹、默认音频与后台策略。
* **可选增强项**：单窗口视频帧截图（`player.screenshot()` 直接保存图片）。
* **平台权限与打包**：补齐 Android `AndroidManifest.xml`、macOS Entitlements 配置，完成 Windows EXE / macOS App / Android APK 打包验证。

---

## 待确认事项

在正式开始 **Phase 0（初始化工程）** 之前，有 2 个小细节需要你确认一下：
1. **工程目录位置**：目前当前工作区路径在 `f:\ysh_loc_office\projects\practice\expo\SplitScreenPlayer`（路径里带 `expo`），我们是直接在这个目录下创建 Flutter 工程，还是你想换一个新目录（例如 `.../flutter/SplitScreenPlayer`）？
2. **本机开发环境**：你当前这台 Windows 电脑是否已经安装好了 **Flutter SDK** 和 **Visual Studio (C++ 桌面组件)** / **Android Studio**？（如果不确定，我下一轮可以直接帮你跑一条 `flutter doctor` 检查一下。）
