import '../../models/media_quality_option.dart';
import '../../models/video_quality.dart';

/// B站 `fnval=16` DASH 响应纯解析器（无网络 I/O，便于离线单元测试）
abstract final class BilibiliDashParser {
  /// 从 B站 playurl 的 `data` 对象提取全部清晰度档位（H.264 硬解优先 + 最高码率独立音轨）
  static ({
    List<MediaQualityOption> qualities,
    MediaQualityOption? selected,
  }) parseDashQualities(
    Map<String, dynamic> data, {
    VideoQualityPreference videoQuality = VideoQualityPreference.max,
  }) {
    final dash = data['dash'];
    if (dash is! Map<String, dynamic>) {
      return (qualities: const [], selected: null);
    }
    final audios = dash['audio'];
    String? bestAudio;
    if (audios is List && audios.isNotEmpty) {
      final sortedAudios = audios.whereType<Map<String, dynamic>>().toList()
        ..sort((a, b) => ((b['bandwidth'] as num?) ?? 0)
            .compareTo((a['bandwidth'] as num?) ?? 0));
      bestAudio = (sortedAudios.first['baseUrl'] ??
          sortedAudios.first['base_url']) as String?;
    }
    final videos = dash['video'];
    if (videos is! List || videos.isEmpty || bestAudio == null) {
      return (qualities: const [], selected: null);
    }

    final byHeight = <int, ({MediaQualityOption opt, int codecScore})>{};
    for (final v in videos.whereType<Map<String, dynamic>>()) {
      final url = ((v['baseUrl'] ?? v['base_url']) as String?)?.trim() ?? '';
      final h = (v['height'] as num?)?.toInt() ?? 0;
      if (url.isEmpty || h <= 0) continue;
      final codecid = (v['codecid'] as num?)?.toInt() ?? 0;
      // 7 = AVC/H.264（硬解最稳）, 12 = HEVC, 13 = AV1
      final codecScore = codecid == 7 ? 300 : (codecid == 12 ? 200 : 100);
      final bw = (v['bandwidth'] as num?)?.toInt() ?? 0;
      final opt = MediaQualityOption(
        label: formatQualityLabel(h),
        height: h,
        videoUrl: url,
        audioUrl: bestAudio,
        bitrate: bw,
      );
      final prev = byHeight[h];
      if (prev == null ||
          codecScore > prev.codecScore ||
          (codecScore == prev.codecScore && bw > prev.opt.bitrate)) {
        byHeight[h] = (opt: opt, codecScore: codecScore);
      }
    }
    if (byHeight.isEmpty) return (qualities: const [], selected: null);
    final heights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
    final qualities = [for (final h in heights) byHeight[h]!.opt];
    final cap = videoQuality.maxHeight;
    final selected = cap == null
        ? qualities.first
        : qualities.firstWhere(
            (q) => q.height <= cap,
            orElse: () => qualities.last,
          );
    return (qualities: List.unmodifiable(qualities), selected: selected);
  }
}
