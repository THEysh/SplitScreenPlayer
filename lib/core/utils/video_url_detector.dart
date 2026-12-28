import '../services/web_video_resolver.dart';

final _sharedResolver = WebVideoResolver();

/// 从剪贴板文本中智能提取受支持的视频直链或网页视频链接（Jellyfin / VLC / B站 / Twitter(X) / HLS / MP4 / MKV）
String? extractVideoUrlFromText(String? rawText) {
  if (rawText == null || rawText.trim().isEmpty) return null;

  // 清洗首尾引号与内部换行
  final cleaned = rawText.trim().replaceAll(RegExp(r'[\r\n]+'), ' ');

  final urlMatch = RegExp(r'https?://[^\s"“”' "'" r'<>]+', caseSensitive: false)
      .firstMatch(cleaned);
  if (urlMatch == null) return null;

  final candidate = urlMatch.group(0)!;
  final uri = Uri.tryParse(candidate);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;

  // 支持 B站 & Twitter/X 网页链接直接识别
  if (_sharedResolver.canResolve(candidate)) {
    return candidate;
  }

  final lowerPath = uri.path.toLowerCase();
  final lowerFull = candidate.toLowerCase();

  const videoExtensions = <String>[
    '.mp4',
    '.mkv',
    '.m3u8',
    '.mov',
    '.webm',
    '.flv',
    '.ts',
    '.avi',
    '.m4v',
    '.mpd',
    '.wmv',
    '.rmvb',
  ];

  final hasVideoExt = videoExtensions.any(lowerPath.endsWith);
  final hasStreamHint = lowerPath.contains('/stream/') ||
      lowerPath.contains('/videos/') ||
      lowerPath.contains('/api/jf/') ||
      lowerPath.contains('/jellyfin/') ||
      lowerPath.contains('/emby/') ||
      lowerPath.contains('/hls/') ||
      lowerPath.contains('/live/') ||
      lowerFull.contains('video.mkv') ||
      lowerFull.contains('video.mp4');

  if (hasVideoExt || hasStreamHint) {
    return candidate;
  }
  return null;
}

/// 从视频链接中提取简短展示名
String summarizeVideoUrl(String url) {
  if (_sharedResolver.isBilibiliUrl(url)) {
    final bv = RegExp(r'BV[0-9A-Za-z]{10}').firstMatch(url)?.group(0);
    return bv != null ? 'B站 · $bv' : 'B站视频链接';
  }
  final tweetId = _sharedResolver.extractTwitterStatusId(url);
  if (tweetId != null) {
    return 'X/Twitter · #$tweetId';
  }

  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  final seg = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
  if (seg != null && seg.isNotEmpty) {
    return '${uri.host}/.../$seg';
  }
  return '${uri.host}${uri.path}';
}
