import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/models/media_item.dart';
import '../../core/models/slot_state.dart';
import '../../core/services/platform_actions_service.dart';
import '../../providers/download_provider.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';
import 'pane_progress_bar.dart';
import 'pane_quality_button.dart';
import 'pane_speed_badge.dart';

/// 单窗口悬浮底栏：进度条、播放/切集、独立音量静音、倍速、画面比例、字幕、截图与单独全屏
class PaneBottomBar extends ConsumerWidget {
  const PaneBottomBar({
    super.key,
    required this.slot,
    required this.player,
    required this.effectivelyMuted,
    required this.suppressedByPolicy,
    required this.isFullscreen,
    this.controlsVisible = true,
    this.onScrubbingChanged,
  });

  final SlotState slot;
  final Player player;
  final bool effectivelyMuted;
  final bool suppressedByPolicy;
  final bool isFullscreen;
  final bool controlsVisible;
  final ValueChanged<bool>? onScrubbingChanged;

  static const _playbackRates = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
            child: PaneProgressBar(
              slotId: slot.slotId,
              player: player,
              isLive: slot.currentMedia?.isLive ?? false,
              onScrubbingChanged: onScrubbingChanged,
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              // 手机竖屏单窗宽约 360~400px，完整桌面按钮组需要 ~480px+；
              // 窄窗下将次要按钮交给右上角「⋮」PaneMoreMenu，避免 RenderFlex 溢出。
              final isCompact = constraints.maxWidth < 480;
              final isUltraCompact = constraints.maxWidth < 240;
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
                            onChangeStart: (_) =>
                                onScrubbingChanged?.call(true),
                            onChanged: (value) =>
                                slotsNotifier.setVolume(slot.slotId, value),
                            onChangeEnd: (_) =>
                                onScrubbingChanged?.call(false),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  if (!isCompact &&
                      slot.currentMedia?.sourceType ==
                          MediaSourceType.networkUrl)
                    PaneSpeedBadge(
                      player: player,
                      isNetwork: true,
                      enabled: controlsVisible,
                    ),
                  if (!isUltraCompact) ...[
                    PaneQualityButton(slot: slot, player: player),
                    _buildRotateButton(slotsNotifier),
                    _buildSpeedMenu(slotsNotifier),
                  ],
                  if (!isCompact) ...[
                    _buildAspectFitButton(slotsNotifier),
                    _buildSubtitleMenu(ref, slotsNotifier),
                    if (slot.currentMedia?.sourceType ==
                            MediaSourceType.networkUrl &&
                        !(slot.currentMedia?.isLive ?? false))
                      _buildDownloadButton(context, ref),
                    _buildScreenshotButton(context, slotsNotifier),
                  ],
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

  Widget _buildSpeedMenu(SlotsNotifier slotsNotifier) {
    return PopupMenuButton<double>(
      tooltip: '倍速播放',
      padding: EdgeInsets.zero,
      onSelected: (rate) => slotsNotifier.setPlaybackRate(slot.slotId, rate),
      itemBuilder: (_) => [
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
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: Text(
          '${slot.playbackRate}x',
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _buildRotateButton(SlotsNotifier slotsNotifier) {
    final deg = slot.rotationDegrees;
    return IconButton(
      key: Key('pane-rotate-${slot.slotId}'),
      tooltip: deg == 0 ? '顺时针旋转 90°' : '当前已旋转 $deg°（点击继续旋转 90°）',
      iconSize: 17,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
      visualDensity: VisualDensity.compact,
      onPressed: () => slotsNotifier.rotateClockwise(slot.slotId),
      icon: Icon(
        Icons.rotate_90_degrees_cw_rounded,
        color: deg != 0 ? const Color(0xFF3B82F6) : Colors.white70,
      ),
    );
  }

  Widget _buildAspectFitButton(SlotsNotifier slotsNotifier) {
    return Tooltip(
      message: '画面比例：${slot.fit.label}（点击切换）',
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () => slotsNotifier.cycleAspectFit(slot.slotId),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Text(
            slot.fit.label,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ),
      ),
    );
  }

  Widget _buildSubtitleMenu(WidgetRef ref, SlotsNotifier slotsNotifier) {
    return PopupMenuButton<String>(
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
          final picked = await ref.read(mediaPickerProvider).pickSubtitleFile();
          if (picked != null) {
            await slotsNotifier.loadExternalSubtitle(
              slot.slotId,
              picked.path,
              picked.name,
            );
          }
        } else if (value.startsWith('track:')) {
          final idx = int.tryParse(value.substring(6));
          if (idx != null && idx >= 0 && idx < slot.subtitleTracks.length) {
            await slotsNotifier.selectSubtitleTrack(
              slot.slotId,
              slot.subtitleTracks[idx],
            );
          }
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'off', child: Text('关闭字幕')),
        const PopupMenuItem(
          value: 'external',
          child: Text('加载外挂字幕 (.srt / .ass / .vtt)...'),
        ),
        if (slot.subtitleTracks.isNotEmpty) const PopupMenuDivider(),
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
    );
  }

  Widget _buildDownloadButton(BuildContext context, WidgetRef ref) {
    final media = slot.currentMedia;
    if (media == null) return const SizedBox.shrink();

    return IconButton(
      tooltip: '下载当前视频到本地',
      iconSize: 18,
      visualDensity: VisualDensity.compact,
      onPressed: () {
        ref.read(downloadsProvider.notifier).startDownload(
              sourceUrl: media.uri,
              title: media.title,
              httpHeaders: media.httpHeaders,
            );
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已开始下载「${media.title}」，点击顶部下载图标查看进度'),
            duration: const Duration(seconds: 2),
          ),
        );
      },
      icon: const Icon(Icons.download_rounded, color: Colors.white70),
    );
  }

  Widget _buildScreenshotButton(
    BuildContext context,
    SlotsNotifier slotsNotifier,
  ) {
    return IconButton(
      tooltip: '截图保存',
      iconSize: 17,
      visualDensity: VisualDensity.compact,
      onPressed: () async {
        final savedPath = await slotsNotifier.captureScreenshot(slot.slotId);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              savedPath != null ? '截图已保存：$savedPath' : '当前无法截取视频帧',
            ),
            action: (savedPath != null && PlatformActionsService.isDesktop)
                ? SnackBarAction(
                    label: '打开目录',
                    onPressed: () =>
                        PlatformActionsService.revealFileInFolder(savedPath),
                  )
                : null,
            duration: const Duration(seconds: 4),
          ),
        );
      },
      icon: const Icon(Icons.camera_alt_outlined, color: Colors.white70),
    );
  }
}
