import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/models/media_item.dart';
import '../../core/models/slot_state.dart';
import '../../core/services/platform_actions_service.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';
import '../controls/media_source_dialog.dart';
import '../controls/pane_gesture_feedback.dart';
import '../controls/pane_overlay.dart';
import '../playlist/playlist_sheet.dart';

/// 单个分屏视频窗口：绑定常驻 PlayerPool 纹理，支持文件拖放、拖拽交换窗口与独立控制
class VideoPane extends ConsumerStatefulWidget {
  const VideoPane({
    super.key,
    required this.slotId,
  });

  final int slotId;

  @override
  ConsumerState<VideoPane> createState() => _VideoPaneState();
}

class _VideoPaneState extends ConsumerState<VideoPane> {
  static const int _doubleTapStepSeconds = 10;
  static const double _longPressBoostRate = 2.0;

  bool _isHovered = false;
  bool _isScrubbing = false;
  bool _isLongPressBoosting = false;
  bool _isFileDraggingOver = false;
  bool _touchOverlayVisible = true;
  Timer? _autoHideTimer;
  Timer? _doubleTapClearTimer;
  double _dragAccumulatedDx = 0;
  int? _seekGestureDeltaSeconds;
  int? _doubleTapDeltaSeconds;
  Offset? _lastDoubleTapLocalPos;

  bool get _isTouchDevice => PlatformActionsService.isMobile;

  void _startLongPressBoost() {
    if (_isLongPressBoosting) return;
    ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
    setState(() => _isLongPressBoosting = true);
    ref
        .read(slotsProvider.notifier)
        .setTemporaryRate(widget.slotId, _longPressBoostRate);
  }

  void _endLongPressBoost() {
    if (!_isLongPressBoosting) return;
    setState(() => _isLongPressBoosting = false);
    ref.read(slotsProvider.notifier).setTemporaryRate(widget.slotId, null);
  }

  void _handleDoubleTapInPane(double paneWidth, {required bool isLive}) {
    ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
    final dx = _lastDoubleTapLocalPos?.dx;
    if (isLive || dx == null || paneWidth <= 0) {
      ref.read(slotsProvider.notifier).playOrPause(widget.slotId);
      return;
    }
    final third = paneWidth / 3.0;
    if (dx < third) {
      _applyDoubleTapSeek(-_doubleTapStepSeconds);
    } else if (dx > third * 2) {
      _applyDoubleTapSeek(_doubleTapStepSeconds);
    } else {
      ref.read(slotsProvider.notifier).playOrPause(widget.slotId);
    }
  }

  void _applyDoubleTapSeek(int step) {
    _doubleTapClearTimer?.cancel();
    final sameDir = _doubleTapDeltaSeconds != null &&
        (_doubleTapDeltaSeconds!.sign == step.sign);
    final next = sameDir ? (_doubleTapDeltaSeconds! + step) : step;
    setState(() => _doubleTapDeltaSeconds = next);
    ref
        .read(slotsProvider.notifier)
        .seekRelative(widget.slotId, Duration(seconds: step));
    _doubleTapClearTimer = Timer(const Duration(milliseconds: 850), () {
      if (mounted) setState(() => _doubleTapDeltaSeconds = null);
    });
  }

  void _handleScrubbingChanged(bool scrubbing) {
    if (_isScrubbing == scrubbing) return;
    setState(() => _isScrubbing = scrubbing);
    if (scrubbing) {
      // 拖曳进度/音量时立即激活当前窗口并暂停自动隐藏定时器，防止中途失焦断触
      ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
      _autoHideTimer?.cancel();
    } else if (_touchOverlayVisible) {
      _scheduleAutoHideIfMobile();
    }
  }

  @override
  void dispose() {
    _autoHideTimer?.cancel();
    _doubleTapClearTimer?.cancel();
    if (_isLongPressBoosting) {
      ref.read(slotsProvider.notifier).setTemporaryRate(widget.slotId, null);
    }
    super.dispose();
  }

  void _scheduleAutoHideIfMobile() {
    if (!_isTouchDevice) return;
    _autoHideTimer?.cancel();
    _autoHideTimer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted && _touchOverlayVisible) {
        setState(() => _touchOverlayVisible = false);
      }
    });
  }

  Future<void> _openSourceDialog({
    bool focusUrl = false,
    bool appendToPlaylist = false,
  }) async {
    ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
    final item = await showMediaSourceDialog(
      context: context,
      ref: ref,
      slotId: widget.slotId,
      focusUrl: focusUrl,
      appendMode: appendToPlaylist,
    );
    if (item != null && mounted) {
      if (appendToPlaylist) {
        await ref.read(slotsProvider.notifier).enqueueMedia(
          widget.slotId,
          [item],
        );
      } else {
        await ref.read(slotsProvider.notifier).openMedia(widget.slotId, item);
      }
    }
  }

  Future<void> _pickLocalDirectly() async {
    ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
    final items = await ref.read(mediaPickerProvider).pickLocalVideos();
    if (items.isEmpty || !mounted) return;
    if (items.length == 1) {
      await ref.read(slotsProvider.notifier).openMedia(
            widget.slotId,
            items.first,
          );
    } else {
      final notifier = ref.read(slotsProvider.notifier);
      await notifier.openMedia(widget.slotId, items.first);
      await notifier.enqueueMedia(
        widget.slotId,
        items.sublist(1),
        playIfEmpty: false,
      );
    }
  }

  void _openPlaylistSheet() {
    ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
    showPlaylistSheet(context: context, slotId: widget.slotId);
  }

  @override
  Widget build(BuildContext context) {
    // 移动端视频从暂停变为播放时，自动在 3.5 秒后隐退浮层
    ref.listen<bool>(
      slotsProvider.select((slots) => slots[widget.slotId].isPlaying),
      (previous, next) {
        if (next && previous != true && _touchOverlayVisible) {
          _scheduleAutoHideIfMobile();
        }
      },
    );

    final slot = ref.watch(
      slotsProvider.select((slots) => slots[widget.slotId]),
    );
    final isActive = ref.watch(
      layoutProvider.select((layout) => layout.activeSlotId == widget.slotId),
    );
    final instance = ref.read(playerPoolProvider).getSlotOrNull(widget.slotId);

    Widget buildPaneBody({required bool isSwapHovering}) {
      final borderColor = _isFileDraggingOver
          ? const Color(0xFF22C55E)
          : (isSwapHovering
              ? const Color(0xFFF59E0B)
              : (isActive ? const Color(0xFF3B82F6) : const Color(0xFF1E2532)));

      return MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0E131D),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: borderColor,
              width: (isActive || _isFileDraggingOver || isSwapHovering)
                  ? 1.5
                  : 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (slot.hasMedia && instance != null) ...[
                // 将视频区的点击/三分区双击/长按2x/横滑手势放在视频层（PaneOverlay 的同级下层），
                // 彻底隔离 iOS/Android 进度条 Slider 与外层手势竞争，且直播流自动屏蔽 seek 与倍速。
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isLive = slot.currentMedia?.isLive ?? false;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        ref
                            .read(layoutProvider.notifier)
                            .setActiveSlot(widget.slotId);
                        setState(
                          () => _touchOverlayVisible = !_touchOverlayVisible,
                        );
                        if (_touchOverlayVisible) {
                          _scheduleAutoHideIfMobile();
                        } else {
                          _autoHideTimer?.cancel();
                        }
                      },
                      onDoubleTapDown: (details) =>
                          _lastDoubleTapLocalPos = details.localPosition,
                      onDoubleTap: () => _handleDoubleTapInPane(
                        constraints.maxWidth,
                        isLive: isLive,
                      ),
                      onLongPressStart: isLive ? null : (_) => _startLongPressBoost(),
                      onLongPressEnd: isLive ? null : (_) => _endLongPressBoost(),
                      onLongPressCancel: isLive ? null : _endLongPressBoost,
                      onHorizontalDragStart:
                          (_isTouchDevice && !isLive && !_isScrubbing)
                              ? (_) {
                                  _dragAccumulatedDx = 0;
                                  setState(() => _seekGestureDeltaSeconds = 0);
                                }
                              : null,
                      onHorizontalDragUpdate:
                          (_isTouchDevice && !isLive && !_isScrubbing)
                              ? (details) {
                                  _dragAccumulatedDx += details.delta.dx;
                                  final secs = (_dragAccumulatedDx / 6.0)
                                      .round()
                                      .clamp(-300, 300);
                                  if (secs != _seekGestureDeltaSeconds) {
                                    setState(
                                      () => _seekGestureDeltaSeconds = secs,
                                    );
                                  }
                                }
                              : null,
                      onHorizontalDragEnd:
                          (_isTouchDevice && !isLive && !_isScrubbing)
                              ? (_) {
                                  final delta = _seekGestureDeltaSeconds;
                                  _dragAccumulatedDx = 0;
                                  setState(
                                    () => _seekGestureDeltaSeconds = null,
                                  );
                                  if (delta != null && delta != 0) {
                                    ref
                                        .read(slotsProvider.notifier)
                                        .seekRelative(
                                          widget.slotId,
                                          Duration(seconds: delta),
                                        );
                                  }
                                }
                              : null,
                      onHorizontalDragCancel:
                          (_isTouchDevice && !isLive && !_isScrubbing)
                              ? () {
                                  _dragAccumulatedDx = 0;
                                  setState(
                                    () => _seekGestureDeltaSeconds = null,
                                  );
                                }
                              : null,
                      // 用 RepaintBoundary 隔离底层 GPU 视频纹理与上层 UI 重绘；RotatedBox 支持全端 90° 旋转
                      child: RepaintBoundary(
                        child: RotatedBox(
                          quarterTurns: slot.rotationQuarterTurns,
                          child: Video(
                            controller: instance.controller,
                            controls: NoVideoControls,
                            fit: slot.fit.boxFit,
                            // 后台播放/暂停策略由 SlotsNotifier.handleAppPaused() 统一接管，
                            // 禁用 media_kit_video 默认在 AppLifecycleState.paused 时强制暂停的行为
                            pauseUponEnteringBackgroundMode: false,
                          ),
                        ),
                      ),
                    );
                  },
                ),
                PaneOverlay(
                  slot: slot,
                  player: instance.player,
                  visible: _isHovered || _touchOverlayVisible || _isScrubbing,
                  isActive: isActive,
                  onPickSource: () => _openSourceDialog(),
                  onOpenPlaylist: _openPlaylistSheet,
                  onClearSource: () => ref
                      .read(slotsProvider.notifier)
                      .clearSlot(widget.slotId),
                  onScrubbingChanged: _handleScrubbingChanged,
                ),
              ] else
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => ref
                      .read(layoutProvider.notifier)
                      .setActiveSlot(widget.slotId),
                  child: _buildEmptyState(slot: slot, isActive: isActive),
                ),
                if (_isLongPressBoosting ||
                    _doubleTapDeltaSeconds != null ||
                    _seekGestureDeltaSeconds != null)
                  PaneGestureFeedback(
                    isLongPressBoosting: _isLongPressBoosting,
                    boostRate: _longPressBoostRate,
                    doubleTapDeltaSeconds: _doubleTapDeltaSeconds,
                    dragSeekDeltaSeconds: _seekGestureDeltaSeconds,
                  ),
                if (isSwapHovering)
                  IgnorePointer(
                    child: Container(
                      color: const Color(0x55F59E0B),
                      child: const Center(
                        child: Chip(
                          avatar: Icon(Icons.swap_horiz_rounded, size: 18),
                          label: Text('松开以交换窗口位置'),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      );
    }

    final swapTarget = DragTarget<int>(
      onWillAcceptWithDetails: (details) => details.data != widget.slotId,
      onAcceptWithDetails: (details) {
        ref.read(layoutProvider.notifier).swapSlots(
              details.data,
              widget.slotId,
            );
      },
      builder: (context, candidateData, _) {
        return buildPaneBody(isSwapHovering: candidateData.isNotEmpty);
      },
    );

    final enableDesktopDrop = PlatformActionsService.isDesktop &&
        !Platform.environment.containsKey('FLUTTER_TEST');

    if (!enableDesktopDrop) {
      return swapTarget;
    }

    return DropTarget(
      onDragEntered: (_) => setState(() => _isFileDraggingOver = true),
      onDragExited: (_) => setState(() => _isFileDraggingOver = false),
      onDragDone: (details) async {
        setState(() => _isFileDraggingOver = false);
        final picker = ref.read(mediaPickerProvider);
        final droppedItems = <MediaItem>[];
        for (final file in details.files) {
          final path = file.path;
          if (path.isEmpty) continue;
          droppedItems.add(
            picker.fromLocalPath(path, title: file.name),
          );
        }
        if (droppedItems.isEmpty) return;
        final notifier = ref.read(slotsProvider.notifier);
        if (!slot.hasMedia) {
          await notifier.openMedia(widget.slotId, droppedItems.first);
          if (droppedItems.length > 1) {
            await notifier.enqueueMedia(
              widget.slotId,
              droppedItems.sublist(1),
              playIfEmpty: false,
            );
          }
        } else if (droppedItems.length == 1) {
          await notifier.openMedia(widget.slotId, droppedItems.first);
        } else {
          await notifier.enqueueMedia(widget.slotId, droppedItems);
        }
      },
      child: swapTarget,
    );
  }

  Widget _buildEmptyState({
    required SlotState slot,
    required bool isActive,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact =
            constraints.maxWidth < 230 || constraints.maxHeight < 170;

        return Container(
          padding: EdgeInsets.all(isCompact ? 8 : 16),
          color: _isFileDraggingOver
              ? const Color(0xFF102A1E)
              : const Color(0xFF11161F),
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Draggable<int>(
                    data: slot.slotId,
                    feedback: Material(
                      color: Colors.transparent,
                      child: Chip(
                        backgroundColor: const Color(0xFF3B82F6),
                        avatar: const Icon(Icons.drag_indicator, size: 16),
                        label: Text('拖拽交换：窗口 ${slot.slotId + 1}'),
                      ),
                    ),
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isCompact ? 8 : 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color:
                            isActive ? const Color(0xFF3B82F6) : Colors.white12,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.drag_indicator,
                            size: 13,
                            color: Colors.white70,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            isCompact
                                ? '窗口 ${slot.slotId + 1}'
                                : '窗口 ${slot.slotId + 1}${isActive ? ' · 已激活' : ''}',
                            style: TextStyle(
                              fontSize: isCompact ? 11 : 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!isCompact) ...[
                    const SizedBox(height: 12),
                    Icon(
                      _isFileDraggingOver
                          ? Icons.file_download_outlined
                          : Icons.video_library_outlined,
                      size: 36,
                      color: _isFileDraggingOver
                          ? const Color(0xFF22C55E)
                          : Colors.white38,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _isFileDraggingOver
                          ? '松开鼠标即可在此窗口播放'
                          : (_isTouchDevice
                              ? '选择本地视频或粘贴网络链接（支持多选加入队列）'
                              : '选择视频源或直接拖入本地视频（支持多选加入队列）'),
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(fontSize: 12, color: Colors.white60),
                    ),
                  ],
                  SizedBox(height: isCompact ? 10 : 14),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 10 : 14,
                            vertical: isCompact ? 6 : 10,
                          ),
                          textStyle: TextStyle(fontSize: isCompact ? 11 : 13),
                        ),
                        onPressed: _pickLocalDirectly,
                        icon: Icon(
                          Icons.folder_open_rounded,
                          size: isCompact ? 15 : 18,
                        ),
                        label: Text(isCompact ? '文件' : '本地文件'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 10 : 14,
                            vertical: isCompact ? 6 : 10,
                          ),
                          textStyle: TextStyle(fontSize: isCompact ? 11 : 13),
                        ),
                        onPressed: () => _openSourceDialog(focusUrl: true),
                        icon: Icon(
                          Icons.link_rounded,
                          size: isCompact ? 15 : 18,
                        ),
                        label: Text(isCompact ? 'URL' : '网络 URL / 收藏'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
