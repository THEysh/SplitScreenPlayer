/// 从剪贴板文本中智能提取受支持的视频直链（兼容 Jellyfin / VLC / Emby / HLS / 常见视频后缀）
String? extractVideoUrlFromText(String? rawText) {
  if (rawText == null || rawText.trim().isEmpty) return null;

  // 清洗首尾引号与内部换行
  final cleaned = rawText
      .trim()
      .replaceAll(RegExp(r'[\r\n]+'), ' ');

  final urlMatch = RegExp(r'https?://[^\s"“”' "'" r'<>]+', caseSensitive: false)
      .firstMatch(cleaned);
  if (urlMatch == null) return null;

  final candidate = urlMatch.group(0)!;
  final uri = Uri.tryParse(candidate);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;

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
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  final seg = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
  if (seg != null && seg.isNotEmpty) {
    return '${uri.host}/.../$seg';
  }
  return '${uri.host}${uri.path}';
}
