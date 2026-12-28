import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/models/media_quality_option.dart';
import '../../core/models/slot_state.dart';
import '../../providers/slot_providers.dart';

/// 播放器右下角清晰度切换 / 分辨率展示按钮：
/// 1. 解析器提供多清晰度列表（YouTube / B站 / 抖音 / 虎牙 / 斗鱼 / Pornhub / Cobalt）→ 弹出切换菜单
/// 2. 无解析列表但流本身含多条视频轨（HLS 主播放列表 / 多轨 MKV）→ 调用 libmpv 原生切轨
/// 3. 单轨或本地视频 → 展示真实解码分辨率（如 `1080p`），无冗余空菜单
class PaneQualityButton extends ConsumerWidget {
  const PaneQualityButton({
    super.key,
    required this.slot,
    required this.player,
  });

  final SlotState slot;
  final Player player;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (slot.qualityOptions.length > 1) {
      return _buildResolverQualityMenu(ref);
    }

    return StreamBuilder<int?>(
      stream: player.stream.height,
      initialData: player.state.height,
      builder: (context, heightSnap) {
        final decodedHeight = heightSnap.data ?? 0;
        final label = slot.activeQualityLabel ??
            (decodedHeight > 0 ? formatQualityLabel(decodedHeight) : null);

        return StreamBuilder<Tracks>(
          stream: player.stream.tracks,
          initialData: player.state.tracks,
          builder: (context, tracksSnap) {
            final videoTracks = _selectableVideoTracks(tracksSnap.data);
            if (videoTracks.length > 1) {
              return _buildNativeTrackMenu(videoTracks, label ?? '画质');
            }
            if (label == null || label.isEmpty) {
              return const SizedBox.shrink();
            }
            return Tooltip(
              message: '当前分辨率：$label',
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Colors.white60,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildResolverQualityMenu(WidgetRef ref) {
    final activeLabel =
        slot.activeQualityLabel ?? slot.qualityOptions.first.label;
    return PopupMenuButton<MediaQualityOption>(
      tooltip: '切换清晰度（当前 $activeLabel）',
      padding: EdgeInsets.zero,
      onSelected: (option) {
        if (option.label == slot.activeQualityLabel) return;
        ref.read(slotsProvider.notifier).switchQuality(slot.slotId, option);
      },
      itemBuilder: (_) => [
        for (final opt in slot.qualityOptions)
          PopupMenuItem<MediaQualityOption>(
            value: opt,
            child: Row(
              children: [
                if (opt.label == activeLabel)
                  const Icon(Icons.check, size: 16, color: Color(0xFF3B82F6))
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 8),
                Text(opt.label),
              ],
            ),
          ),
      ],
      child: _badgeChip(activeLabel, interactive: true),
    );
  }

  Widget _buildNativeTrackMenu(List<VideoTrack> tracks, String label) {
    final activeId = player.state.track.video.id;
    return PopupMenuButton<VideoTrack>(
      tooltip: '切换视频流轨（当前 $label）',
      padding: EdgeInsets.zero,
      onSelected: (track) => player.setVideoTrack(track),
      itemBuilder: (_) => [
        for (final track in tracks)
          PopupMenuItem<VideoTrack>(
            value: track,
            child: Row(
              children: [
                if (track.id == activeId)
                  const Icon(Icons.check, size: 16, color: Color(0xFF3B82F6))
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 8),
                Text(_trackLabel(track)),
              ],
            ),
          ),
      ],
      child: _badgeChip(label, interactive: true),
    );
  }

  Widget _badgeChip(String label, {required bool interactive}) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: interactive ? const Color(0x33FFFFFF) : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
  }

  List<VideoTrack> _selectableVideoTracks(Tracks? tracks) {
    if (tracks == null) return const [];
    return tracks.video
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList(growable: false);
  }

  String _trackLabel(VideoTrack track) {
    final h = track.h ?? 0;
    if (h > 0) return formatQualityLabel(h);
    final title = track.title?.trim();
    if (title != null && title.isNotEmpty) return title;
    return '视频轨 #${track.id}';
  }
}
