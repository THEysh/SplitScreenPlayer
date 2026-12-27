import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/models/media_item.dart';
import '../../core/models/slot_state.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';
import '../controls/media_source_dialog.dart';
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
  bool _isHovered = false;
  bool _isFileDraggingOver = false;
  bool _touchOverlayVisible = true;
  Timer? _autoHideTimer;

  bool get _isTouchDevice => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  @override
  void dispose() {
    _autoHideTimer?.cancel();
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

  Future<void> _pickGalleryDirectly() async {
    ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
    final item = await ref.read(mediaPickerProvider).pickGalleryVideo();
    if (item != null && mounted) {
      await ref.read(slotsProvider.notifier).openMedia(widget.slotId, item);
    }
  }

  void _openPlaylistSheet() {
    ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
    showPlaylistSheet(context: context, slotId: widget.slotId);
  }

  @override
  Widget build(BuildContext context) {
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
              : (isActive ? const Color(0xFF3B82F6) : const Color(0xFF232936)));

      return MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
            if (slot.hasMedia) {
              setState(() => _touchOverlayVisible = !_touchOverlayVisible);
              if (_touchOverlayVisible) {
                _scheduleAutoHideIfMobile();
              } else {
                _autoHideTimer?.cancel();
              }
            }
          },
          onDoubleTap: () {
            ref.read(layoutProvider.notifier).setActiveSlot(widget.slotId);
            if (slot.hasMedia) {
              ref.read(slotsProvider.notifier).playOrPause(widget.slotId);
            }
          },
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF0A0D12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: borderColor,
                width: (isActive || _isFileDraggingOver || isSwapHovering)
                    ? 2.0
                    : 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (slot.hasMedia && instance != null) ...[
                  // 用 RepaintBoundary 隔离底层 GPU 视频纹理与上层 UI 重绘
                  RepaintBoundary(
                    child: Video(
                      controller: instance.controller,
                      controls: NoVideoControls,
                      fit: slot.fit.boxFit,
                    ),
                  ),
                  PaneOverlay(
                    slot: slot,
                    player: instance.player,
                    visible: _isHovered || _touchOverlayVisible,
                    isActive: isActive,
                    onPickSource: () => _openSourceDialog(),
                    onOpenPlaylist: _openPlaylistSheet,
                    onClearSource: () => ref
                        .read(slotsProvider.notifier)
                        .clearSlot(widget.slotId),
                  ),
                ] else
                  _buildEmptyState(slot: slot, isActive: isActive),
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

    final enableDesktopDrop = !kIsWeb &&
        (Platform.isWindows || Platform.isMacOS || Platform.isLinux) &&
        !Platform.environment.containsKey('FLUTTER_TEST');

    if (!enableDesktopDrop) {
      return swapTarget;
    }

    return DropTarget(
      acceptedKinds: const {DropItemKind.file},
      onEnter: (_) => setState(() => _isFileDraggingOver = true),
      onLeave: () => setState(() => _isFileDraggingOver = false),
      onDrop: (details) async {
        setState(() => _isFileDraggingOver = false);
        final picker = ref.read(mediaPickerProvider);
        final droppedItems = <MediaItem>[];
        for (final dropItem in details.items) {
          if (dropItem is DropFileItem) {
            final path = dropItem.localPath;
            if (path == null || path.isEmpty) continue;
            droppedItems.add(
              picker.fromLocalPath(path, title: dropItem.name),
            );
          }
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
    final supportsGallery = ref.read(mediaPickerProvider).supportsGallery;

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
                          : '选择视频源或直接拖入本地视频（支持多选加入队列）',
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
                      if (supportsGallery)
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.symmetric(
                              horizontal: isCompact ? 10 : 14,
                              vertical: isCompact ? 6 : 10,
                            ),
                            textStyle: TextStyle(fontSize: isCompact ? 11 : 13),
                          ),
                          onPressed: _pickGalleryDirectly,
                          icon: Icon(
                            Icons.photo_library_outlined,
                            size: isCompact ? 15 : 18,
                          ),
                          label: Text(isCompact ? '相册' : '相册视频'),
                        ),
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
