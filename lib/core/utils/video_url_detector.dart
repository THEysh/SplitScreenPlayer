import '../services/web_video_resolver.dart';

final _sharedResolver = WebVideoResolver();

/// 从剪贴板文本中智能提取受支持的视频直链或网页视频链接（Jellyfin / VLC / B站 / Twitter(X) / HLS / MP4 / MKV）
String? extractVideoUrlFromText(String? rawText) {
  if (rawText == null || rawText.trim().isEmpty) return null;

  final cleaned = rawText.trim().replaceAll(RegExp(r'[\r\n]+'), ' ');
  final urlMatch = RegExp(
    r'https?://[^\s"“”' "'" r'<>，。！？；：）】》]+',
    caseSensitive: false,
  ).firstMatch(cleaned);
  if (urlMatch == null) return null;

  final candidate = urlMatch.group(0)!;
  final uri = Uri.tryParse(candidate);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;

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
  final hasStreamHint = lowerPath.endsWith('/stream') ||
      lowerPath.contains('/stream/') ||
      lowerPath.contains('/videos/') ||
      lowerPath.contains('/api/adult/') ||
      lowerPath.contains('/api/media/') ||
      lowerPath.contains('/api/jf/') ||
      lowerPath.contains('/jellyfin/') ||
      lowerPath.contains('/emby/') ||
      lowerPath.contains('/hls/') ||
      lowerPath.contains('/live/') ||
      lowerFull.contains('video.mkv') ||
      lowerFull.contains('video.mp4');

  // 常见主流视频/直播站点（可通过桌面 yt-dlp 或远程 Cobalt 网关解析）
  final host = uri.host.toLowerCase();
  const knownVideoHosts = <String>[
    'youtube.com',
    'youtu.be',
    'twitch.tv',
    'huya.com',
    'douyu.com',
    'douyin.com',
    'iesdouyin.com',
    'xiaohongshu.com',
    'xhslink.com',
    'tiktok.com',
    'vimeo.com',
    'pornhub.com',
    'pornhub.net',
    'pornhub.org',
    '91porn.com',
  ];
  final isKnownVideoSite = knownVideoHosts.any(
    (domain) => host == domain || host.endsWith('.$domain'),
  );

  final isBilibiliSpecialPlay =
      (host == 'bilibili.com' || host.endsWith('.bilibili.com')) &&
          (lowerPath.contains('/bangumi/play/') ||
              lowerPath.contains('/cheese/play/'));

  return (hasVideoExt ||
          hasStreamHint ||
          isKnownVideoSite ||
          isBilibiliSpecialPlay)
      ? candidate
      : null;
}

/// 从视频链接中提取简短展示名
String summarizeVideoUrl(String url) {
  final resolvedSummary = _sharedResolver.summarize(url);
  if (resolvedSummary != null) return resolvedSummary;

  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  final seg = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
  if (seg != null && seg.isNotEmpty) {
    return '${uri.host}/.../$seg';
  }
  return '${uri.host}${uri.path}';
}
