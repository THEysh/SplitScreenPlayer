# Changelog

## [1.0.0] - 2026-12-28

### Added
- **多路分屏引擎**：基于 `media_kit` (libmpv) + Riverpod 3 实现最多 16 路按需懒加载常驻槽位池，切布局/换位/全屏不中断播放。
- **内置分屏与自由网格设计器**：支持 2 窗分屏、3 窗等分、3 窗主从（可拖拽分割条调比例）及 `1×1 ~ 4×4` 自由网格设计器（支持跨行/跨列合并大窗与拆分还原）。
- **独立视频源与播放队列**：支持本地文件（多选与桌面拖放）、移动端相册、网络 URL（MP4/MKV/HLS）及常用视频源收藏夹；每窗独立播放队列与循环模式（顺序播完/单曲循环/列表循环）。
- **多路音频混音**：支持「全部出声 / 仅激活窗口出声」、一键静音其他（Solo）及每窗独立音量调节。
- **进阶播控**：倍速（`0.5x ~ 2.0x`）、画面比例（适应/裁剪/拉伸）、内嵌与外挂字幕、单窗截图保存、单独全屏、拖拽/菜单交换窗口位置。
- **沉浸与持久化**：顶部工具栏一键收起/展开（快捷键 `T`）、设置页、后台/切屏策略（`AppLifecycleListener`）、记住上次会话与屏幕常亮。
- **跨端打包与 CI**：完善 Windows / macOS / Android / iOS 权限与音频会话配置，提供 GitHub Actions（Unsigned IPA / TestFlight）与 Codemagic（iOS IPA / Android APK）云端打包配置。

### Performance & Polish
- iOS 启用 `VideoToolbox` 硬解、`profile=fast`、单路 8MB 缓存与 4 线程上限；Android 启用 `MediaCodec` 零拷贝硬解与 `largeHeap`；进度条采用 `RepaintBoundary` + 250ms 节流降载。
- 完成全量 iPhone 375×812 小屏 UI 审计并通过零溢出自动化测试。
