import '../../models/media_quality_option.dart';
import '../../models/video_quality.dart';

/// 从 yt-dlp `-J` 输出的 `formats` 列表中提取全清晰度档位（支持 DASH 音画分离 + 渐进单文件）：
/// 优先硬件解码友好的编码（H.264/avc1 > VP9 > AV1），保证 Win/iOS/Android 高清流畅播放。
abstract final class YtDlpQualityParser {
  /// 返回按分辨率从高到低排好序的全部清晰度选项与默认选中项
  static ({
    List<MediaQualityOption> qualities,
    MediaQualityOption? selected,
  }) extract(
    Map<String, dynamic> json, {
    VideoQualityPreference videoQuality = VideoQualityPreference.max,
  }) {
    final formats = json['formats'];
    if (formats is! List || formats.isEmpty) {
      return (qualities: const [], selected: null);
    }

    final bestAudioUrl = _pickBestAudioUrl(formats);
    final byHeight = <int, ({MediaQualityOption opt, int score})>{};

    for (final raw in formats) {
      if (raw is! Map<String, dynamic>) continue;
      final url = (raw['url'] as String?)?.trim() ?? '';
      if (url.isEmpty) continue;
      final proto = ((raw['protocol'] as String?) ??
              (url.startsWith('http') ? 'https' : ''))
          .toLowerCase();
      if (proto == 'mhtml' || proto.contains('storyboard')) continue;
      if (!proto.startsWith('http') && !proto.contains('m3u8')) continue;

      final vcodec = ((raw['vcodec'] as String?) ?? 'none').toLowerCase();
      final acodec = ((raw['acodec'] as String?) ?? 'none').toLowerCase();
      final height = (raw['height'] as num?)?.toInt() ?? 0;
      if (height <= 0) continue;

      final hasVideo = vcodec != 'none';
      final hasAudio = acodec != 'none';
      // 既没有视频也没有音频的格式（如 Pornhub 无编码标记直链 MP4）跳过 DASH 逻辑交由主 URL 处理
      if (!hasVideo) continue;
      if (!hasAudio && bestAudioUrl == null) continue;

      final fps = (raw['fps'] as num?)?.round();
      final tbr = ((raw['tbr'] as num?)?.toDouble() ?? 0) * 1000;
      final score = _codecScore(vcodec, hasAudio: hasAudio, proto: proto, fps: fps);
      final opt = MediaQualityOption(
        label: formatQualityLabel(height, fps: fps),
        height: height,
        videoUrl: url,
        audioUrl: hasAudio ? null : bestAudioUrl,
        bitrate: tbr.round(),
      );

      final existing = byHeight[height];
      if (existing == null ||
          score > existing.score ||
          (score == existing.score && opt.bitrate > existing.opt.bitrate)) {
        byHeight[height] = (opt: opt, score: score);
      }
    }

    if (byHeight.isEmpty) return (qualities: const [], selected: null);

    final sortedHeights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
    final qualities = [
      for (final h in sortedHeights) byHeight[h]!.opt,
    ];
    final selected = pickPreferred(qualities, videoQuality);
    return (qualities: List.unmodifiable(qualities), selected: selected);
  }

  static MediaQualityOption pickPreferred(
    List<MediaQualityOption> qualities,
    VideoQualityPreference pref,
  ) {
    final cap = pref.maxHeight;
    if (cap == null) {
      // 默认不限制上限时：优先 1080p/2K/4K 中 ≤ 2160p 的最高档（避免 8K 软解卡顿，8K 仍可在菜单手动选）
      return qualities.firstWhere(
        (q) => q.height <= 2160,
        orElse: () => qualities.first,
      );
    }
    return qualities.firstWhere(
      (q) => q.height > 0 && q.height <= cap,
      orElse: () => qualities.last,
    );
  }

  static String? _pickBestAudioUrl(List<dynamic> formats) {
    String? bestUrl;
    var bestScore = -1;
    for (final raw in formats) {
      if (raw is! Map<String, dynamic>) continue;
      final url = (raw['url'] as String?)?.trim() ?? '';
      if (url.isEmpty) continue;
      final proto = ((raw['protocol'] as String?) ??
              (url.startsWith('http') ? 'https' : ''))
          .toLowerCase();
      if (!proto.startsWith('http')) continue;
      final vcodec = ((raw['vcodec'] as String?) ?? 'none').toLowerCase();
      final acodec = ((raw['acodec'] as String?) ?? 'none').toLowerCase();
      if (vcodec != 'none' || acodec == 'none') continue;

      final ext = ((raw['ext'] as String?) ?? '').toLowerCase();
      final abr = (raw['abr'] as num?)?.round() ?? (raw['tbr'] as num?)?.round() ?? 0;
      // 优先 m4a/aac（全平台硬解与 libmpv 兼容性最佳），其次 opus
      final codecBonus = (ext == 'm4a' || acodec.contains('mp4a')) ? 1000 : 500;
      final score = codecBonus + abr;
      if (score > bestScore) {
        bestScore = score;
        bestUrl = url;
      }
    }
    return bestUrl;
  }

  static int _codecScore(
    String vcodec, {
    required bool hasAudio,
    required String proto,
    int? fps,
  }) {
    var score = 0;
    // H.264 硬解兼容性最高，其次 VP9，最后 AV1
    if (vcodec.contains('avc') || vcodec.contains('h264')) {
      score += 300;
    } else if (vcodec.contains('vp9') || vcodec.contains('vp09')) {
      score += 200;
    } else if (vcodec.contains('hev') || vcodec.contains('hvc')) {
      score += 180;
    } else {
      score += 100;
    }
    if (proto.startsWith('http') && !proto.contains('m3u8')) score += 50;
    if (hasAudio) score += 20;
    if (fps != null && fps >= 50) score += 10;
    return score;
  }
}
