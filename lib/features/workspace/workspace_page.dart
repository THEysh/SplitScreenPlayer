import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/layout_state.dart';
import '../../core/services/platform_actions_service.dart';
import '../../core/utils/video_url_detector.dart';
import '../../providers/clipboard_banner_provider.dart';
import '../../providers/download_provider.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';
import '../downloads/downloads_sheet.dart';
import '../settings/settings_page.dart';
import 'clipboard_quick_add_banner.dart';
import 'grid_designer_page.dart';
import 'split_layout_view.dart';
import 'top_toolbar.dart';

/// 主工作区页面：协调顶部工具栏、剪贴板自动检测、分屏容器、快捷键与后台生命周期
class WorkspacePage extends ConsumerStatefulWidget {
  const WorkspacePage({super.key});

  @override
  ConsumerState<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends ConsumerState<WorkspacePage> {
  late final AppLifecycleListener _lifecycleListener;
  OrientationLockMode _orientationLock = OrientationLockMode.auto;
  int? _keyboardBoostSlotId;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onPause: () => ref.read(slotsProvider.notifier).handleAppPaused(),
      onHide: () => ref.read(slotsProvider.notifier).handleAppPaused(),
      onResume: () {
        ref.read(slotsProvider.notifier).handleAppResumed();
        _checkClipboardForVideoUrl();
      },
    );

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await ref.read(slotsProvider.notifier).initializeFromStorage();
      if (mounted) {
        await _checkClipboardForVideoUrl();
      }
    });
  }

  @override
  void dispose() {
    if (_orientationLock != OrientationLockMode.auto) {
      PlatformActionsService.applyOrientationLock(OrientationLockMode.auto);
    }
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<void> _cycleOrientationLock() async {
    final next = _orientationLock.next;
    setState(() => _orientationLock = next);
    await PlatformActionsService.applyOrientationLock(next);
  }

  Future<void> _checkClipboardForVideoUrl({bool force = false}) async {
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST') && !force) {
      return;
    }
    // 非手动触发时：若当前有弹窗/二级页打开，或横幅已显示，跳过读剪贴板（防 iOS 反复弹系统粘贴框抢焦点）
    if (!force) {
      final isTopRoute = ModalRoute.of(context)?.isCurrent ?? true;
      if (!isTopRoute) return;
      if (ref.read(clipboardBannerProvider).detectedUrl != null) return;
    }
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final url = extractVideoUrlFromText(data?.text);
      if (!mounted) return;
      if (url == null) {
        if (force) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('剪贴板中未检测到视频链接'),
              duration: Duration(seconds: 2),
            ),
          );
        }
        return;
      }
      ref.read(clipboardBannerProvider.notifier).setDetected(url, force: force);
    } catch (_) {
      // 忽略系统剪贴板权限拒绝或平台限制
    }
  }

  Future<void> _openClipboardInSlot(int slotId) async {
    final url = ref.read(clipboardBannerProvider).detectedUrl;
    if (url == null) return;
    final item = ref.read(mediaPickerProvider).fromNetworkUrl(url);
    ref.read(clipboardBannerProvider.notifier).markHandled(url);
    await ref.read(slotsProvider.notifier).openMedia(slotId, item);
  }

  void _downloadClipboardUrl() {
    final url = ref.read(clipboardBannerProvider).detectedUrl;
    if (url == null) return;
    ref.read(clipboardBannerProvider.notifier).markHandled(url);
    ref.read(downloadsProvider.notifier).startDownload(
          sourceUrl: url,
          title: summarizeVideoUrl(url),
        );
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已加入下载队列，可点击顶部下载图标查看进度'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _dismissClipboardBanner() {
    ref.read(clipboardBannerProvider.notifier).dismiss();
  }

  int _resolveEmptyOrActiveSlot(LayoutState layout) {
    final slots = ref.read(slotsProvider);
    for (final slotId in layout.visibleSlotIds) {
      if (!slots[slotId].hasMedia) return slotId;
    }
    return layout.activeSlotId;
  }

  @override
  Widget build(BuildContext context) {
    // 精准订阅：排除分割条比例字段，避免拖拽分割条时 60fps 重建顶部工具栏与工作区框架
    final layoutSlice = ref.watch(
      layoutProvider.select(
        (s) => (
          layoutType: s.layoutType,
          slotOrder: s.slotOrder,
          activeSlotId: s.activeSlotId,
          fullscreenSlotId: s.fullscreenSlotId,
          gridRows: s.gridRows,
          gridColumns: s.gridColumns,
          gridCells: s.gridCells,
          isToolbarVisible: s.isToolbarVisible,
        ),
      ),
    );
    final layout = LayoutState(
      layoutType: layoutSlice.layoutType,
      slotOrder: layoutSlice.slotOrder,
      activeSlotId: layoutSlice.activeSlotId,
      fullscreenSlotId: layoutSlice.fullscreenSlotId,
      gridRows: layoutSlice.gridRows,
      gridColumns: layoutSlice.gridColumns,
      gridCells: layoutSlice.gridCells,
      isToolbarVisible: layoutSlice.isToolbarVisible,
    );
    final audioPolicy = ref.watch(audioPolicyProvider);
    final detectedClipboardUrl = ref.watch(
      clipboardBannerProvider.select((s) => s.detectedUrl),
    );
    final activeDownloadCount = ref.watch(
      downloadsProvider.select(
        (tasks) => tasks.where((t) => t.status.isActive).length,
      ),
    );
    final layoutNotifier = ref.read(layoutProvider.notifier);
    final audioNotifier = ref.read(audioPolicyProvider.notifier);
    final slotsNotifier = ref.read(slotsProvider.notifier);

    void activateVisibleIndex(int idx) {
      final visible = layout.visibleSlotIds;
      if (idx >= 0 && idx < visible.length) {
        layoutNotifier.setActiveSlot(visible[idx]);
      }
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () {
          slotsNotifier.playOrPause(layout.activeSlotId);
        },
        const SingleActivator(LogicalKeyboardKey.keyM): () {
          slotsNotifier.toggleMute(layout.activeSlotId);
        },
        const SingleActivator(LogicalKeyboardKey.keyF): () {
          layoutNotifier.toggleFullscreen(layout.activeSlotId);
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          layoutNotifier.exitFullscreen();
        },
        const SingleActivator(LogicalKeyboardKey.keyT): () {
          layoutNotifier.toggleToolbarVisible();
        },
        const SingleActivator(LogicalKeyboardKey.digit1): () =>
            activateVisibleIndex(0),
        const SingleActivator(LogicalKeyboardKey.digit2): () =>
            activateVisibleIndex(1),
        const SingleActivator(LogicalKeyboardKey.digit3): () =>
            activateVisibleIndex(2),
        const SingleActivator(LogicalKeyboardKey.digit4): () =>
            activateVisibleIndex(3),
        const SingleActivator(LogicalKeyboardKey.digit5): () =>
            activateVisibleIndex(4),
        const SingleActivator(LogicalKeyboardKey.digit6): () =>
            activateVisibleIndex(5),
        const SingleActivator(LogicalKeyboardKey.digit7): () =>
            activateVisibleIndex(6),
        const SingleActivator(LogicalKeyboardKey.digit8): () =>
            activateVisibleIndex(7),
        const SingleActivator(LogicalKeyboardKey.digit9): () =>
            activateVisibleIndex(8),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          slotsNotifier.seekRelative(
            layout.activeSlotId,
            const Duration(seconds: -10),
          );
        },
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event.logicalKey != LogicalKeyboardKey.arrowRight) {
            return KeyEventResult.ignored;
          }
          final slot = ref.read(slotsProvider)[layout.activeSlotId];
          if (!slot.hasMedia || (slot.currentMedia?.isLive ?? false)) {
            return KeyEventResult.ignored;
          }
          if (event is KeyRepeatEvent) {
            if (_keyboardBoostSlotId == null) {
              _keyboardBoostSlotId = layout.activeSlotId;
              slotsNotifier.setTemporaryRate(layout.activeSlotId, 2.0);
            }
            return KeyEventResult.handled;
          }
          if (event is KeyUpEvent) {
            final boosted = _keyboardBoostSlotId;
            if (boosted != null) {
              _keyboardBoostSlotId = null;
              slotsNotifier.setTemporaryRate(boosted, null);
            } else {
              slotsNotifier.seekRelative(
                layout.activeSlotId,
                const Duration(seconds: 10),
              );
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.handled;
        },
        child: Scaffold(
          body: SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      transitionBuilder: (child, animation) {
                        return SizeTransition(
                          sizeFactor: animation,
                          alignment: Alignment.topCenter,
                          child: child,
                        );
                      },
                      child: layout.isToolbarVisible
                          ? WorkspaceTopToolbar(
                              key: const ValueKey('top_toolbar_visible'),
                              layout: layout,
                              audioPolicy: audioPolicy,
                              onLayoutChanged: (type) {
                                final occupied = {
                                  for (final s in ref.read(slotsProvider))
                                    if (s.hasMedia) s.slotId,
                                };
                                layoutNotifier.setLayoutType(
                                  type,
                                  occupiedSlotIds: occupied,
                                );
                              },
                              onOpenGridDesigner: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const GridDesignerPage(),
                                  ),
                                );
                              },
                              onAudioPolicyChanged: audioNotifier.setPolicy,
                              onSoloActive: () =>
                                  slotsNotifier.soloSlot(layout.activeSlotId),
                              onUnmuteAll: slotsNotifier.unmuteAll,
                              onExitFullscreen: layoutNotifier.exitFullscreen,
                              onCheckClipboard: () =>
                                  _checkClipboardForVideoUrl(force: true),
                              onOpenDownloads: () =>
                                  showDownloadsSheet(context: context),
                              activeDownloadCount: activeDownloadCount,
                              orientationLock: _orientationLock,
                              onCycleOrientationLock: _cycleOrientationLock,
                              onCollapseToolbar:
                                  layoutNotifier.toggleToolbarVisible,
                              onOpenSettings: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const SettingsPage(),
                                  ),
                                );
                              },
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('top_toolbar_hidden'),
                            ),
                    ),
                    if (detectedClipboardUrl != null)
                      ClipboardQuickAddBanner(
                        url: detectedClipboardUrl,
                        visibleSlotIds: layout.visibleSlotIds,
                        emptyTargetSlotId: _resolveEmptyOrActiveSlot(layout),
                        onAddToSlot: _openClipboardInSlot,
                        onDownload: _downloadClipboardUrl,
                        onDismiss: _dismissClipboardBanner,
                      ),
                    const Expanded(child: SplitLayoutView()),
                  ],
                ),
                if (!layout.isToolbarVisible)
                  Positioned(
                    top: 6,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Material(
                        color: const Color(0xBB131720),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                          side: const BorderSide(color: Color(0xFF334155)),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: layoutNotifier.toggleToolbarVisible,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: Colors.white70,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  '展开工具栏',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
