import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/models/layout_state.dart';
import '../../core/models/slot_state.dart';
import '../../core/utils/time_formatter.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';

/// 单窗口播放器悬浮控制层：进度条与高级控制全部独立隔离，避免高帧率播放卡顿
class PaneOverlay extends ConsumerWidget {
  const PaneOverlay({
    super.key,
    required this.slot,
    required this.player,
    required this.visible,
    required this.isActive,
    required this.onPickSource,
    required this.onOpenPlaylist,
    required this.onClearSource,
  });

  final SlotState slot;
  final Player player;
  final bool visible;
  final bool isActive;
  final VoidCallback onPickSource;
  final VoidCallback onOpenPlaylist;
  final VoidCallback onClearSource;

  static const _playbackRates = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audioPolicy = ref.watch(audioPolicyProvider);
    final layout = ref.watch(layoutProvider);
    final suppressedByPolicy = audioPolicy == AudioPolicy.activeOnly &&
        slot.slotId != layout.activeSlotId;
    final effectivelyMuted = slot.isMuted || suppressedByPolicy;
    final isFullscreen = layout.fullscreenSlotId == slot.slotId;

    final showControls = visible || !slot.isPlaying || slot.errorMessage != null;

    return Stack(
      children: [
        if (slot.isBuffering && slot.errorMessage == null)
          const Center(
            child: SizedBox(
              width: 34,
              height: 34,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
          ),
        if (slot.errorMessage != null)
          Center(
            child: Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.redAccent),
              ),
              child: Text(
                '播放失败：${slot.errorMessage}',
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 140),
          opacity: showControls ? 1.0 : 0.0,
          child: IgnorePointer(
            ignoring: !showControls,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _buildTopBar(
                  context: context,
                  ref: ref,
                  layout: layout,
                  suppressedByPolicy: suppressedByPolicy,
                ),
                _buildBottomBar(
                  context: context,
                  ref: ref,
                  effectivelyMuted: effectivelyMuted,
                  suppressedByPolicy: suppressedByPolicy,
                  isFullscreen: isFullscreen,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTopBar({
    required BuildContext context,
    required WidgetRef ref,
    required LayoutState layout,
    required bool suppressedByPolicy,
  }) {
    final visibleOthers = layout.visibleSlotIds
        .where((id) => id != slot.slotId)
        .toList(growable: false);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xCC000000), Color(0x00000000)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 290;

          return Row(
            children: [
              // 可拖拽交换手柄
              Tooltip(
                message: '按住拖到其他窗口可交换位置',
                child: Draggable<int>(
                  data: slot.slotId,
                  feedback: Material(
                    color: Colors.transparent,
                    child: Chip(
                      backgroundColor: const Color(0xFF3B82F6),
                      avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                      label: Text('交换窗口 ${slot.slotId + 1}'),
                    ),
                  ),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color:
                          isActive ? const Color(0xFF3B82F6) : Colors.white24,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.drag_indicator,
                          size: 11,
                          color: Colors.white70,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          isNarrow
                              ? '#${slot.slotId + 1}'
                              : '窗口 ${slot.slotId + 1}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  slot.playlist.length > 1
                      ? '[${slot.currentIndex + 1}/${slot.playlist.length}] ${slot.currentMedia?.title ?? ''}'
                      : (slot.currentMedia?.title ?? ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (suppressedByPolicy)
                const Padding(
                  padding: EdgeInsets.only(right: 2),
                  child: Tooltip(
                    message: '当前为「仅激活窗口出声」模式，点击此窗口即可恢复出声',
                    child: Icon(
                      Icons.hearing_disabled_rounded,
                      size: 15,
                      color: Colors.amberAccent,
                    ),
                  ),
                ),
              if (isNarrow)
                PopupMenuButton<String>(
                  tooltip: '窗口操作',
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                  onSelected: (value) {
                    final layoutNotifier = ref.read(layoutProvider.notifier);
                    if (value == 'playlist') {
                      onOpenPlaylist();
                    } else if (value == 'source') {
                      onPickSource();
                    } else if (value == 'clear') {
                      onClearSource();
                    } else if (value == 'master') {
                      layoutNotifier.makeMasterSlot(slot.slotId);
                    } else if (value.startsWith('swap:')) {
                      final target = int.tryParse(value.substring(5));
                      if (target != null) {
                        layoutNotifier.swapSlots(slot.slotId, target);
                      }
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'playlist',
                      child: Text('播放列表 (${slot.playlist.length})'),
                    ),
                    const PopupMenuItem(
                      value: 'source',
                      child: Text('更换视频源'),
                    ),
                    if (layout.layoutType == SplitLayoutType.masterDetail &&
                        layout.slotOrder.first != slot.slotId)
                      const PopupMenuItem(
                        value: 'master',
                        child: Text('设为主窗口（大窗）'),
                      ),
                    for (final other in visibleOthers)
                      PopupMenuItem(
                        value: 'swap:$other',
                        child: Text('与窗口 ${other + 1} 交换位置'),
                      ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'clear',
                      child: Text('关闭当前视频'),
                    ),
                  ],
                )
              else ...[
                IconButton(
                  tooltip: '播放列表 (${slot.playlist.length})',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onOpenPlaylist,
                  icon: const Icon(
                    Icons.queue_music_rounded,
                    color: Colors.white,
                  ),
                ),
                if (visibleOthers.isNotEmpty)
                  PopupMenuButton<String>(
                    tooltip: '交换窗口位置',
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    icon: const Icon(
                      Icons.swap_horiz_rounded,
                      color: Colors.white,
                    ),
                    onSelected: (value) {
                      final layoutNotifier = ref.read(layoutProvider.notifier);
                      if (value == 'master') {
                        layoutNotifier.makeMasterSlot(slot.slotId);
                      } else if (value.startsWith('swap:')) {
                        final target = int.tryParse(value.substring(5));
                        if (target != null) {
                          layoutNotifier.swapSlots(slot.slotId, target);
                        }
                      }
                    },
                    itemBuilder: (context) => [
                      if (layout.layoutType == SplitLayoutType.masterDetail &&
                          layout.slotOrder.first != slot.slotId)
                        const PopupMenuItem(
                          value: 'master',
                          child: Text('设为主窗口（大窗）'),
                        ),
                      for (final other in visibleOthers)
                        PopupMenuItem(
                          value: 'swap:$other',
                          child: Text('与窗口 ${other + 1} 交换位置'),
                        ),
                    ],
                  ),
                IconButton(
                  tooltip: '更换视频源',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onPickSource,
                  icon: const Icon(
                    Icons.folder_open_rounded,
                    color: Colors.white,
                  ),
                ),
                IconButton(
                  tooltip: '关闭当前视频',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onClearSource,
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildBottomBar({
    required BuildContext context,
    required WidgetRef ref,
    required bool effectivelyMuted,
    required bool suppressedByPolicy,
    required bool isFullscreen,
  }) {
    final slotsNotifier = ref.read(slotsProvider.notifier);
    final layoutNotifier = ref.read(layoutProvider.notifier);

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xDD000000), Color(0x00000000)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RepaintBoundary(
            child: _PaneProgressBar(
              slotId: slot.slotId,
              player: player,
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxWidth < 340;
              return Row(
                children: [
                  if (slot.playlist.length > 1 && !isCompact)
                    IconButton(
                      tooltip: '上一个',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      onPressed: slot.hasPrevious
                          ? () => slotsNotifier.playPrevious(slot.slotId)
                          : null,
                      icon: const Icon(Icons.skip_previous_rounded),
                      color: Colors.white,
                    ),
                  IconButton(
                    tooltip: slot.isPlaying ? '暂停 (Space)' : '播放 (Space)',
                    iconSize: 22,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => slotsNotifier.playOrPause(slot.slotId),
                    icon: Icon(
                      slot.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                    ),
                  ),
                  if (slot.playlist.length > 1 && !isCompact)
                    IconButton(
                      tooltip: '下一个',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      onPressed: slot.hasNext
                          ? () => slotsNotifier.playNext(slot.slotId)
                          : null,
                      icon: const Icon(Icons.skip_next_rounded),
                      color: Colors.white,
                    ),
                  IconButton(
                    tooltip: slot.isMuted ? '取消静音 (M)' : '静音此窗口 (M)',
                    iconSize: 19,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => slotsNotifier.toggleMute(slot.slotId),
                    icon: Icon(
                      effectivelyMuted
                          ? Icons.volume_off_rounded
                          : (slot.userVolume < 50
                              ? Icons.volume_down_rounded
                              : Icons.volume_up_rounded),
                      color: suppressedByPolicy && !slot.isMuted
                          ? Colors.amberAccent
                          : (slot.isMuted ? Colors.redAccent : Colors.white),
                    ),
                  ),
                  if (!isCompact)
                    Flexible(
                      child: ConstrainedBox(
                        constraints:
                            const BoxConstraints(maxWidth: 88, minWidth: 40),
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 2.5,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 10,
                            ),
                          ),
                          child: Slider(
                            value: slot.isMuted ? 0.0 : slot.userVolume,
                            min: 0,
                            max: 100,
                            onChanged: (value) =>
                                slotsNotifier.setVolume(slot.slotId, value),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  // 倍速选择
                  PopupMenuButton<double>(
                    tooltip: '倍速播放',
                    padding: EdgeInsets.zero,
                    onSelected: (rate) =>
                        slotsNotifier.setPlaybackRate(slot.slotId, rate),
                    itemBuilder: (context) => [
                      for (final rate in _playbackRates)
                        PopupMenuItem(
                          value: rate,
                          child: Row(
                            children: [
                              if ((slot.playbackRate - rate).abs() < 0.01)
                                const Icon(Icons.check, size: 16)
                              else
                                const SizedBox(width: 16),
                              const SizedBox(width: 8),
                              Text('${rate}x'),
                            ],
                          ),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 4,
                      ),
                      child: Text(
                        '${slot.playbackRate}x',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  if (!isCompact) ...[
                    // 画面比例切换
                    Tooltip(
                      message: '画面比例：${slot.fit.label}（点击切换）',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: () => slotsNotifier.cycleAspectFit(slot.slotId),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 4,
                          ),
                          child: Text(
                            slot.fit.label,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white70,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // 字幕选择（内嵌轨 + 外挂字幕）
                    PopupMenuButton<String>(
                      tooltip: slot.externalSubtitleName != null
                          ? '外挂字幕：${slot.externalSubtitleName}'
                          : '字幕设置',
                      padding: EdgeInsets.zero,
                      iconSize: 18,
                      icon: Icon(
                        Icons.subtitles_outlined,
                        color: (slot.activeSubtitleTrack != null ||
                                slot.externalSubtitleName != null)
                            ? const Color(0xFF3B82F6)
                            : Colors.white70,
                      ),
                      onSelected: (value) async {
                        if (value == 'off') {
                          await slotsNotifier.disableSubtitle(slot.slotId);
                        } else if (value == 'external') {
                          final picked = await ref
                              .read(mediaPickerProvider)
                              .pickSubtitleFile();
                          if (picked != null) {
                            await slotsNotifier.loadExternalSubtitle(
                              slot.slotId,
                              picked.path,
                              picked.name,
                            );
                          }
                        } else if (value.startsWith('track:')) {
                          final idx = int.tryParse(value.substring(6));
                          if (idx != null &&
                              idx >= 0 &&
                              idx < slot.subtitleTracks.length) {
                            await slotsNotifier.selectSubtitleTrack(
                              slot.slotId,
                              slot.subtitleTracks[idx],
                            );
                          }
                        }
                      },
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'off',
                          child: Text('关闭字幕'),
                        ),
                        const PopupMenuItem(
                          value: 'external',
                          child: Text('加载外挂字幕 (.srt / .ass / .vtt)...'),
                        ),
                        if (slot.subtitleTracks.isNotEmpty)
                          const PopupMenuDivider(),
                        for (var i = 0; i < slot.subtitleTracks.length; i++)
                          PopupMenuItem(
                            value: 'track:$i',
                            child: Text(
                              slot.subtitleTracks[i].title ??
                                  slot.subtitleTracks[i].language ??
                                  '内嵌字幕 #${i + 1}',
                            ),
                          ),
                      ],
                    ),
                    // 单窗截图
                    IconButton(
                      tooltip: '截图保存',
                      iconSize: 17,
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        final savedPath =
                            await slotsNotifier.captureScreenshot(slot.slotId);
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              savedPath != null
                                  ? '截图已保存：$savedPath'
                                  : '当前无法截取视频帧',
                            ),
                            duration: const Duration(seconds: 3),
                          ),
                        );
                      },
                      icon: const Icon(
                        Icons.camera_alt_outlined,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                  // 单独全屏 / 退出全屏
                  IconButton(
                    tooltip: isFullscreen ? '退出单独全屏 (F / Esc)' : '单独全屏 (F)',
                    iconSize: 20,
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        layoutNotifier.toggleFullscreen(slot.slotId),
                    icon: Icon(
                      isFullscreen
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                      color: Colors.white,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 独立抽离的进度条组件，仅监听单路 duration / position，防止触发外层重绘
class _PaneProgressBar extends ConsumerStatefulWidget {
  const _PaneProgressBar({
    required this.slotId,
    required this.player,
  });

  final int slotId;
  final Player player;

  @override
  ConsumerState<_PaneProgressBar> createState() => _PaneProgressBarState();
}

class _PaneProgressBarState extends ConsumerState<_PaneProgressBar> {
  double? _draggingSeconds;
  late Stream<Duration> _throttledPositionStream;

  @override
  void initState() {
    super.initState();
    _throttledPositionStream = _buildThrottledStream(widget.player);
  }

  @override
  void didUpdateWidget(covariant _PaneProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      _throttledPositionStream = _buildThrottledStream(widget.player);
    }
  }

  /// 将高频 position 流按 250ms 粒度节流，大幅降低多路并发时 iOS/移动端 UI 线程开销
  Stream<Duration> _buildThrottledStream(Player player) {
    return player.stream.position.distinct(
      (prev, next) => (prev.inMilliseconds ~/ 250) == (next.inMilliseconds ~/ 250),
    );
  }

  @override
  Widget build(BuildContext context) {
    final slotsNotifier = ref.read(slotsProvider.notifier);

    return StreamBuilder<Duration>(
      stream: widget.player.stream.duration,
      initialData: widget.player.state.duration,
      builder: (context, durationSnap) {
        final duration = durationSnap.data ?? Duration.zero;
        final maxSeconds = duration.inMilliseconds > 0
            ? duration.inMilliseconds / 1000.0
            : 0.0;

        return StreamBuilder<Duration>(
          stream: _throttledPositionStream,
          initialData: widget.player.state.position,
          builder: (context, positionSnap) {
            final rawPosition = positionSnap.data ?? Duration.zero;
            final currentSeconds = _draggingSeconds ??
                (rawPosition.inMilliseconds / 1000.0)
                    .clamp(0.0, maxSeconds > 0 ? maxSeconds : 0.0);
            final displayPosition = Duration(
              milliseconds: (currentSeconds * 1000).round(),
            );

            return Row(
              children: [
                Text(
                  formatDuration(displayPosition),
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white70,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 12,
                      ),
                    ),
                    child: Slider(
                      value: maxSeconds > 0
                          ? currentSeconds.clamp(0.0, maxSeconds)
                          : 0.0,
                      max: maxSeconds > 0 ? maxSeconds : 1.0,
                      onChangeStart: maxSeconds > 0
                          ? (value) => setState(() => _draggingSeconds = value)
                          : null,
                      onChanged: maxSeconds > 0
                          ? (value) => setState(() => _draggingSeconds = value)
                          : null,
                      onChangeEnd: maxSeconds > 0
                          ? (value) {
                              setState(() => _draggingSeconds = null);
                              slotsNotifier.seek(
                                widget.slotId,
                                Duration(
                                  milliseconds: (value * 1000).round(),
                                ),
                              );
                            }
                          : null,
                    ),
                  ),
                ),
                Text(
                  formatDuration(duration),
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white70,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
