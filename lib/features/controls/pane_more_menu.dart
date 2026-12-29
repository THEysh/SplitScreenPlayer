import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/media_item.dart';
import '../../core/models/media_quality_option.dart';
import '../../core/models/slot_state.dart';
import '../../core/services/platform_actions_service.dart';
import '../../providers/download_provider.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';

/// 单窗口右上角「⋮」更多菜单：
/// 始终在所有分屏尺寸下收纳完整播放控制（画面比例、旋转、清晰度、倍速、字幕、下载、截图、队列/换源/换位），
/// 彻底解决多屏小窗时底栏按钮因宽度不足不可见的问题。
class PaneMoreMenu extends ConsumerWidget {
  const PaneMoreMenu({
    super.key,
    required this.slot,
    required this.visibleOthers,
    required this.isNarrow,
    required this.onPickSource,
    required this.onOpenPlaylist,
    required this.onClearSource,
  });

  final SlotState slot;
  final List<int> visibleOthers;
  final bool isNarrow;
  final VoidCallback onPickSource;
  final VoidCallback onOpenPlaylist;
  final VoidCallback onClearSource;

  static const _playbackRates = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canDownload =
        slot.currentMedia?.sourceType == MediaSourceType.networkUrl &&
            !(slot.currentMedia?.isLive ?? false);
    final deg = slot.rotationDegrees;

    return PopupMenuButton<String>(
      key: Key('pane-more-${slot.slotId}'),
      tooltip: '更多操作',
      padding: EdgeInsets.zero,
      iconSize: 18,
      icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
      onSelected: (value) => _handleAction(context, ref, value),
      itemBuilder: (_) => [
        if (isNarrow) ...[
          _item('playlist', Icons.queue_music_rounded, '播放列表 (${slot.playlist.length})'),
          _item('source', Icons.folder_open_rounded, '更换视频源'),
          for (final other in visibleOthers)
            _item('swap:$other', Icons.swap_horiz_rounded, '与窗口 ${other + 1} 交换位置'),
          const PopupMenuDivider(),
        ],
        _item('reconnect', Icons.refresh_rounded, '重新连接'),
        if (slot.playlist.length > 1) ...[
          _item('prev', Icons.skip_previous_rounded, '上一个视频', enabled: slot.hasPrevious),
          _item('next', Icons.skip_next_rounded, '下一个视频', enabled: slot.hasNext),
        ],
        _item('fit', Icons.aspect_ratio_rounded, '画面比例：${slot.fit.label}'),
        _item(
          'rotate',
          Icons.rotate_90_degrees_cw_rounded,
          deg == 0 ? '顺时针旋转 90°' : '顺时针旋转 90°（当前 $deg°）',
        ),
        if (slot.qualityOptions.length > 1)
          _item(
            'quality',
            Icons.high_quality_rounded,
            '切换清晰度（${slot.activeQualityLabel ?? '默认'}）',
          ),
        _item('rate', Icons.speed_rounded, '倍速播放（${slot.playbackRate}x）'),
        _item(
          'subtitle',
          Icons.subtitles_outlined,
          slot.externalSubtitleName != null ? '字幕：${slot.externalSubtitleName}' : '字幕设置',
        ),
        if (canDownload) _item('download', Icons.download_rounded, '下载当前视频'),
        _item('screenshot', Icons.camera_alt_outlined, '截图保存'),
        if (isNarrow) ...[
          const PopupMenuDivider(),
          _item('clear', Icons.close_rounded, '关闭当前视频'),
        ],
      ],
    );
  }

  PopupMenuItem<String> _item(
    String value,
    IconData icon,
    String label, {
    bool enabled = true,
  }) {
    return PopupMenuItem<String>(
      value: value,
      enabled: enabled,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: enabled ? Colors.white70 : Colors.white24),
          const SizedBox(width: 10),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    String value,
  ) async {
    final slotsNotifier = ref.read(slotsProvider.notifier);
    if (value == 'playlist') return onOpenPlaylist();
    if (value == 'source') return onPickSource();
    if (value == 'clear') return onClearSource();
    if (value.startsWith('swap:')) {
      final target = int.tryParse(value.substring(5));
      if (target != null) {
        ref.read(layoutProvider.notifier).swapSlots(slot.slotId, target);
      }
      return;
    }
    switch (value) {
      case 'reconnect':
        await slotsNotifier.reloadCurrent(slot.slotId);
      case 'prev':
        await slotsNotifier.playPrevious(slot.slotId);
      case 'next':
        await slotsNotifier.playNext(slot.slotId);
      case 'fit':
        slotsNotifier.cycleAspectFit(slot.slotId);
      case 'rotate':
        slotsNotifier.rotateClockwise(slot.slotId);
      case 'quality':
        await _pickQuality(context, slotsNotifier);
      case 'rate':
        await _pickRate(context, slotsNotifier);
      case 'subtitle':
        await _pickSubtitle(context, ref, slotsNotifier);
      case 'download':
        final media = slot.currentMedia;
        if (media == null) return;
        ref.read(downloadsProvider.notifier).startDownload(
              sourceUrl: media.uri,
              title: media.title,
              httpHeaders: media.httpHeaders,
            );
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已开始下载「${media.title}」'),
            duration: const Duration(seconds: 2),
          ),
        );
      case 'screenshot':
        final saved = await slotsNotifier.captureScreenshot(slot.slotId);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(saved != null ? '截图已保存：$saved' : '当前无法截取视频帧'),
            action: (saved != null && PlatformActionsService.isDesktop)
                ? SnackBarAction(
                    label: '打开目录',
                    onPressed: () =>
                        PlatformActionsService.revealFileInFolder(saved),
                  )
                : null,
            duration: const Duration(seconds: 3),
          ),
        );
    }
  }

  Future<void> _pickQuality(BuildContext context, SlotsNotifier notifier) async {
    final chosen = await showDialog<MediaQualityOption>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('选择清晰度'),
        children: [
          for (final opt in slot.qualityOptions)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(opt),
              child: Row(
                children: [
                  Icon(
                    opt.label == slot.activeQualityLabel
                        ? Icons.check_rounded
                        : Icons.circle_outlined,
                    size: 16,
                    color: opt.label == slot.activeQualityLabel
                        ? const Color(0xFF3B82F6)
                        : Colors.white38,
                  ),
                  const SizedBox(width: 10),
                  Text(opt.label),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen != null && chosen.label != slot.activeQualityLabel) {
      await notifier.switchQuality(slot.slotId, chosen);
    }
  }

  Future<void> _pickRate(BuildContext context, SlotsNotifier notifier) async {
    final rate = await showDialog<double>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('倍速播放'),
        children: [
          for (final r in _playbackRates)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(r),
              child: Row(
                children: [
                  Icon(
                    (slot.playbackRate - r).abs() < 0.01
                        ? Icons.check_rounded
                        : Icons.circle_outlined,
                    size: 16,
                    color: (slot.playbackRate - r).abs() < 0.01
                        ? const Color(0xFF3B82F6)
                        : Colors.white38,
                  ),
                  const SizedBox(width: 10),
                  Text('${r}x'),
                ],
              ),
            ),
        ],
      ),
    );
    if (rate != null) await notifier.setPlaybackRate(slot.slotId, rate);
  }

  Future<void> _pickSubtitle(
    BuildContext context,
    WidgetRef ref,
    SlotsNotifier notifier,
  ) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('字幕设置'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('off'),
            child: const Text('关闭字幕'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('external'),
            child: const Text('加载外挂字幕 (.srt / .ass / .vtt)...'),
          ),
          for (var i = 0; i < slot.subtitleTracks.length; i++)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop('track:$i'),
              child: Text(
                slot.subtitleTracks[i].title ??
                    slot.subtitleTracks[i].language ??
                    '内嵌字幕 #${i + 1}',
              ),
            ),
        ],
      ),
    );
    if (choice == 'off') {
      await notifier.disableSubtitle(slot.slotId);
    } else if (choice == 'external') {
      final picked = await ref.read(mediaPickerProvider).pickSubtitleFile();
      if (picked != null) {
        await notifier.loadExternalSubtitle(slot.slotId, picked.path, picked.name);
      }
    } else if (choice != null && choice.startsWith('track:')) {
      final idx = int.tryParse(choice.substring(6));
      if (idx != null && idx >= 0 && idx < slot.subtitleTracks.length) {
        await notifier.selectSubtitleTrack(slot.slotId, slot.subtitleTracks[idx]);
      }
    }
  }
}
