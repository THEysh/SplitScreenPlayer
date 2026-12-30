import '../../models/media_quality_option.dart';
import '../../models/video_quality.dart';

/// 从 yt-dlp `-J` 输出的 `formats` 列表中提取全清晰度档位（支持 DASH 音画分离 + 渐进单文件）：
/// 优先硬件解码友好的编码（H.264/avc1 > VP9 > AV1），保证 Win/iOS/Android 高清流畅播放。
abstract final class YtDlpQualityParser {
  /// 返回按分辨率从高到低排好序的全部清晰度选项与默认选中项
  /// [preferHls] 为 true 时优先 `m3u8_native`（用于 YouTube HTTPS DASH 触发 403 时的无缝回退）；
  /// 默认 false 优先 HTTPS 长连接流（高吞吐、拖动秒开）。
  static ({
    List<MediaQualityOption> qualities,
    MediaQualityOption? selected,
  }) extract(
    Map<String, dynamic> json, {
    VideoQualityPreference videoQuality = VideoQualityPreference.max,
    bool preferHls = false,
  }) {
    final formats = json['formats'];
    if (formats is! List || formats.isEmpty) {
      return (qualities: const [], selected: null);
    }

    final bestAudioUrl = _pickBestAudioUrl(formats, preferHls: preferHls);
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
      final score = _codecScore(
        vcodec,
        hasAudio: hasAudio,
        proto: proto,
        fps: fps,
        preferHls: preferHls,
      );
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

  static String? _pickBestAudioUrl(
    List<dynamic> formats, {
    required bool preferHls,
  }) {
    String? bestUrl;
    var bestScore = -100000;
    for (final raw in formats) {
      if (raw is! Map<String, dynamic>) continue;
      final url = (raw['url'] as String?)?.trim() ?? '';
      if (url.isEmpty) continue;
      final proto = ((raw['protocol'] as String?) ??
              (url.startsWith('http') ? 'https' : ''))
          .toLowerCase();
      final isM3u8 = proto.contains('m3u8');
      final isHttp = proto.startsWith('http') && !isM3u8;
      if (!isHttp && !isM3u8) continue;

      final vcodec = ((raw['vcodec'] as String?) ?? 'none').toLowerCase();
      final acodec = ((raw['acodec'] as String?) ?? '').toLowerCase();
      final audioExt = ((raw['audio_ext'] as String?) ?? '').toLowerCase();
      final hasAudio = (acodec.isNotEmpty && acodec != 'none') ||
          (audioExt.isNotEmpty && audioExt != 'none');
      if (vcodec != 'none' || !hasAudio) continue;

      final ext = ((raw['ext'] as String?) ?? '').toLowerCase();
      final formatId = ((raw['format_id'] as String?) ?? '').toLowerCase();
      final note = ((raw['format_note'] as String?) ?? '').toLowerCase();
      final langPref = (raw['language_preference'] as num?)?.toInt() ?? 0;
      final abr =
          (raw['abr'] as num?)?.round() ?? (raw['tbr'] as num?)?.round() ?? 0;

      // YouTube 优先 m3u8_native 音轨（避开 googlevideo https PO-Token 403）；
      // 其余站点保持直连 HTTP 优先，无 HTTP 音轨时再由 HLS 兜底。
      final protoScore = preferHls
          ? (isM3u8 ? 4000 : 1000)
          : (isHttp ? 4000 : 1000);
      final langScore = langPref * 100 +
          ((note.contains('original') || note.contains('default')) ? 600 : 0) -
          (note.contains('dubbed') ? 800 : 0);
      final tierScore =
          (note.contains('high') || formatId == '234' || formatId.startsWith('234-'))
              ? 300
              : ((note.contains('low') ||
                      formatId == '233' ||
                      formatId.startsWith('233-'))
                  ? -100
                  : 0);
      // 优先 m4a/aac/mp4（全平台硬解与 libmpv 兼容性最佳），其次 opus
      final codecBonus =
          (ext == 'm4a' || acodec.contains('mp4a') || audioExt == 'mp4')
              ? 200
              : 100;
      final score = protoScore + langScore + tierScore + codecBonus + abr;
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
    required bool preferHls,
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
    final isM3u8 = proto.contains('m3u8');
    if (preferHls) {
      // YouTube 同分辨率优先 m3u8_native（绕过部分视频 https DASH 403 风控）
      if (isM3u8) score += 500;
    } else if (proto.startsWith('http') && !isM3u8) {
      score += 50;
    }
    if (hasAudio) score += 20;
    if (fps != null && fps >= 50) score += 10;
    return score;
  }
}
