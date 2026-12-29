import 'video_source_resolver.dart';

/// Twitter / X 公开推文视频解析器（主用 fxtwitter，失败自动回退 vxtwitter）
class TwitterResolver implements VideoSourceResolver {
  const TwitterResolver();

  static final RegExp _statusRegex = RegExp(
    r'^https?://(?:(?:www|mobile)\.)?(?:x\.com|twitter\.com|fxtwitter\.com|vxtwitter\.com)/[^/]+/status/(\d+)',
    caseSensitive: false,
  );
  static final RegExp _shortStatusRegex = RegExp(
    r'^https?://(?:(?:www|mobile)\.)?(?:x\.com|twitter\.com)/i/status/(\d+)',
    caseSensitive: false,
  );

  @override
  String get name => 'Twitter/X';

  String? extractStatusId(String url) {
    final trimmed = url.trim();
    return _statusRegex.firstMatch(trimmed)?.group(1) ??
        _shortStatusRegex.firstMatch(trimmed)?.group(1);
  }

  @override
  bool canResolve(String url) => extractStatusId(url) != null;

  @override
  String? summarize(String url) {
    final id = extractStatusId(url);
    return id != null ? 'X/Twitter · #$id' : null;
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final tweetId = extractStatusId(rawUrl);
    if (tweetId == null) {
      throw const FormatException('未能从 X/Twitter 链接中识别推文 ID');
    }

    var fxConfirmedNoVideo = false;
    try {
      final fxJson = await ResolverHttpHelper.getJson(
        'https://api.fxtwitter.com/status/$tweetId',
        headers: const {'User-Agent': 'SplitScreenPlayer/1.0'},
      );
      final resolved = _parseFxTwitter(fxJson, tweetId);
      if (resolved != null) return resolved;
      // fxtwitter 已成功返回合法推文对象但无视频：说明该推文本身不含可播视频
      if (fxJson['tweet'] is Map<String, dynamic>) {
        fxConfirmedNoVideo = true;
      }
    } catch (_) {
      // 回退到 vxtwitter
    }

    if (fxConfirmedNoVideo) {
      throw const FormatException('该推文中未找到可播放的公开视频（可能是纯图文、私密账号或受限内容）');
    }

    final vxJson = await ResolverHttpHelper.getJson(
      'https://api.vxtwitter.com/Twitter/status/$tweetId',
      headers: const {'User-Agent': 'SplitScreenPlayer/1.0'},
    );
    final resolved = _parseVxTwitter(vxJson, tweetId);
    if (resolved != null) return resolved;

    throw const FormatException('该推文中未找到可播放的公开视频（可能是纯图文、私密账号或受限内容）');
  }

  static final RegExp _sizeInUrlRegex = RegExp(r'/(\d{2,4})x(\d{2,4})/');

  ResolvedMedia? _parseFxTwitter(Map<String, dynamic> json, String tweetId) {
    final tweet = json['tweet'];
    if (tweet is! Map<String, dynamic>) return null;

    Map<String, dynamic>? extractVideo(Map<String, dynamic> node) {
      final media = node['media'];
      if (media is Map<String, dynamic>) {
        final videos = media['videos'];
        if (videos is List && videos.isNotEmpty && videos.first is Map) {
          return videos.first as Map<String, dynamic>;
        }
      }
      return null;
    }

    var video = extractVideo(tweet);
    if (video == null && tweet['quote'] is Map<String, dynamic>) {
      video = extractVideo(tweet['quote'] as Map<String, dynamic>);
    }
    final streamUrl = video?['url'] as String?;
    if (streamUrl == null || streamUrl.isEmpty) return null;

    final qualities = _extractMp4Qualities(video!);
    final selected = qualities.isNotEmpty ? qualities.first : null;
    final author = (tweet['author'] is Map<String, dynamic>)
        ? ((tweet['author'] as Map<String, dynamic>)['name'] as String?) ?? ''
        : '';
    return ResolvedMedia(
      url: selected?.videoUrl ?? streamUrl,
      title: _formatTitle(author, (tweet['text'] as String?) ?? '', tweetId),
      httpHeaders: const {'User-Agent': ResolverHttpHelper.defaultUserAgent},
      qualities: qualities,
      activeQualityLabel: selected?.label,
    );
  }

  static List<MediaQualityOption> _extractMp4Qualities(
    Map<String, dynamic> video,
  ) {
    final rawList = (video['formats'] as List?) ?? (video['variants'] as List?);
    if (rawList == null || rawList.isEmpty) return const [];
    final byHeight = <int, MediaQualityOption>{};
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final url = (entry['url'] as String?)?.trim() ?? '';
      if (url.isEmpty) continue;
      final container = ((entry['container'] as String?) ?? '').toLowerCase();
      final ct = ((entry['content_type'] as String?) ?? '').toLowerCase();
      final isMp4 = container == 'mp4' ||
          ct.contains('mp4') ||
          url.toLowerCase().contains('.mp4');
      if (!isMp4) continue;
      final m = _sizeInUrlRegex.firstMatch(url);
      final w = int.tryParse(m?.group(1) ?? '') ?? 0;
      final h = int.tryParse(m?.group(2) ?? '') ?? 0;
      final shortSide = (w > 0 && h > 0) ? (w < h ? w : h) : h;
      if (shortSide <= 0) continue;
      final bitrate = (entry['bitrate'] as num?)?.round() ?? 0;
      final existing = byHeight[shortSide];
      if (existing == null || bitrate > existing.bitrate) {
        byHeight[shortSide] = MediaQualityOption(
          label: formatQualityLabel(shortSide),
          height: shortSide,
          videoUrl: url,
          bitrate: bitrate,
        );
      }
    }
    if (byHeight.isEmpty) return const [];
    final heights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
    return List.unmodifiable([for (final h in heights) byHeight[h]!]);
  }

  ResolvedMedia? _parseVxTwitter(Map<String, dynamic> json, String tweetId) {
    final mediaList = json['media_extended'];
    if (mediaList is! List) return null;

    for (final entry in mediaList) {
      if (entry is! Map<String, dynamic>) continue;
      final type = (entry['type'] as String?)?.toLowerCase();
      final url = entry['url'] as String?;
      if ((type == 'video' || type == 'gif') &&
          url != null &&
          url.isNotEmpty) {
        return ResolvedMedia(
          url: url,
          title: _formatTitle(
            (json['user_name'] as String?) ?? '',
            (json['text'] as String?) ?? '',
            tweetId,
          ),
          httpHeaders: const {
            'User-Agent': ResolverHttpHelper.defaultUserAgent,
          },
        );
      }
    }
    return null;
  }

  String _formatTitle(String author, String rawText, String tweetId) {
    final text = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
    final shortText = text.length > 36 ? '${text.substring(0, 36)}...' : text;
    final parts = [
      if (author.isNotEmpty) author,
      if (shortText.isNotEmpty) shortText,
    ];
    return parts.isNotEmpty ? parts.join(': ') : 'X 视频 #$tweetId';
  }
}
