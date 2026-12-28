import 'dart:convert';
import 'dart:io';

/// 解析后的真实可播放视频流信息
class ResolvedMedia {
  const ResolvedMedia({
    required this.url,
    required this.title,
    this.httpHeaders = const {},
  });

  final String url;
  final String title;
  final Map<String, String> httpHeaders;
}

/// 纯 Dart 内置网页视频解析器（零外部依赖，全端原生支持 B站 & Twitter/X）
class WebVideoResolver {
  static const String defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static final RegExp _bvidRegex = RegExp(r'BV[0-9A-Za-z]{10}');
  static final RegExp _aidRegex = RegExp(r'/video/av(\d+)', caseSensitive: false);
  static final RegExp _twitterStatusRegex = RegExp(
    r'^https?://(?:(?:www|mobile)\.)?(?:x\.com|twitter\.com|fxtwitter\.com|vxtwitter\.com)/[^/]+/status/(\d+)',
    caseSensitive: false,
  );
  static final RegExp _twitterShortStatusRegex = RegExp(
    r'^https?://(?:(?:www|mobile)\.)?(?:x\.com|twitter\.com)/i/status/(\d+)',
    caseSensitive: false,
  );

  bool isBilibiliUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return false;
    final host = uri.host.toLowerCase();
    if (host == 'b23.tv' || host.endsWith('.b23.tv')) return true;
    if (host == 'bilibili.com' || host.endsWith('.bilibili.com')) {
      return _bvidRegex.hasMatch(url) || _aidRegex.hasMatch(url);
    }
    return false;
  }

  String? extractTwitterStatusId(String url) {
    final trimmed = url.trim();
    return _twitterStatusRegex.firstMatch(trimmed)?.group(1) ??
        _twitterShortStatusRegex.firstMatch(trimmed)?.group(1);
  }

  bool isTwitterUrl(String url) => extractTwitterStatusId(url) != null;

  bool canResolve(String url) => isBilibiliUrl(url) || isTwitterUrl(url);

  Future<ResolvedMedia> resolve(String rawUrl) async {
    final url = rawUrl.trim();
    if (isBilibiliUrl(url)) {
      return _resolveBilibili(url);
    }
    if (isTwitterUrl(url)) {
      return _resolveTwitter(url);
    }
    return ResolvedMedia(url: url, title: url);
  }

  Future<ResolvedMedia> _resolveBilibili(String rawUrl) async {
    var targetUrl = rawUrl;
    final uri = Uri.tryParse(rawUrl);
    if (uri != null &&
        (uri.host.toLowerCase() == 'b23.tv' ||
            uri.host.toLowerCase().endsWith('.b23.tv'))) {
      targetUrl = await _followRedirect(rawUrl);
    }

    final parsed = Uri.tryParse(targetUrl);
    final bvid = _bvidRegex.firstMatch(targetUrl)?.group(0);
    final aid = _aidRegex.firstMatch(targetUrl)?.group(1);
    if (bvid == null && aid == null) {
      throw const FormatException('未能从 B站链接中识别出 BV/AV 号');
    }

    final pageParam = int.tryParse(parsed?.queryParameters['p'] ?? '1') ?? 1;
    final viewQuery = bvid != null ? 'bvid=$bvid' : 'aid=$aid';

    final viewJson = await _getJson(
      'https://api.bilibili.com/x/web-interface/view?$viewQuery',
      headers: const {
        'User-Agent': defaultUserAgent,
        'Referer': 'https://www.bilibili.com/',
      },
    );

    if (viewJson['code'] != 0 || viewJson['data'] is! Map<String, dynamic>) {
      throw FormatException(
        'B站视频信息获取失败：${viewJson['message'] ?? viewJson['code']}',
      );
    }

    final data = viewJson['data'] as Map<String, dynamic>;
    final baseTitle = (data['title'] as String?)?.trim() ?? (bvid ?? 'B站视频');
    final resolvedBvid = (data['bvid'] as String?) ?? bvid;

    int? cid = (data['cid'] as num?)?.toInt();
    String title = baseTitle;

    final pages = data['pages'];
    if (pages is List && pages.isNotEmpty) {
      final pageIdx = (pageParam - 1).clamp(0, pages.length - 1);
      final pageObj = pages[pageIdx];
      if (pageObj is Map<String, dynamic>) {
        cid = (pageObj['cid'] as num?)?.toInt() ?? cid;
        final part = (pageObj['part'] as String?)?.trim();
        if (pages.length > 1 && part != null && part.isNotEmpty) {
          title = '$baseTitle - P${pageIdx + 1} $part';
        }
      }
    }

    if (cid == null) {
      throw const FormatException('未能获取 B站视频分 P CID');
    }

    final playQuery = resolvedBvid != null
        ? 'bvid=$resolvedBvid&cid=$cid'
        : 'avid=$aid&cid=$cid';
    final playJson = await _getJson(
      'https://api.bilibili.com/x/player/playurl?$playQuery&qn=64&fnval=1&platform=html5&high_quality=1',
      headers: const {
        'User-Agent': defaultUserAgent,
        'Referer': 'https://www.bilibili.com/',
      },
    );

    if (playJson['code'] != 0 || playJson['data'] is! Map<String, dynamic>) {
      throw FormatException(
        'B站播放地址解析失败：${playJson['message'] ?? playJson['code']}',
      );
    }

    final playData = playJson['data'] as Map<String, dynamic>;
    final durl = playData['durl'];
    if (durl is! List || durl.isEmpty || durl.first is! Map<String, dynamic>) {
      throw const FormatException('该 B站视频暂未返回公开直链（可能是大会员/版权受限视频）');
    }

    final streamUrl = (durl.first as Map<String, dynamic>)['url'] as String?;
    if (streamUrl == null || streamUrl.isEmpty) {
      throw const FormatException('B站直链为空');
    }

    return ResolvedMedia(
      url: streamUrl,
      title: title,
      httpHeaders: const {
        'Referer': 'https://www.bilibili.com/',
        'User-Agent': defaultUserAgent,
      },
    );
  }

  Future<ResolvedMedia> _resolveTwitter(String rawUrl) async {
    final tweetId = extractTwitterStatusId(rawUrl);
    if (tweetId == null) {
      throw const FormatException('未能从 X/Twitter 链接中识别推文 ID');
    }

    // 优先使用 api.fxtwitter.com
    try {
      final fxJson = await _getJson(
        'https://api.fxtwitter.com/status/$tweetId',
        headers: const {'User-Agent': 'SplitScreenPlayer/1.0'},
      );
      final resolved = _parseFxTwitter(fxJson, tweetId);
      if (resolved != null) return resolved;
    } catch (_) {
      // 回退到 vxtwitter
    }

    // 兜底使用 api.vxtwitter.com
    final vxJson = await _getJson(
      'https://api.vxtwitter.com/Twitter/status/$tweetId',
      headers: const {'User-Agent': 'SplitScreenPlayer/1.0'},
    );
    final resolved = _parseVxTwitter(vxJson, tweetId);
    if (resolved != null) return resolved;

    throw const FormatException('该推文中未找到可播放的公开视频（可能是纯图文、私密账号或受限内容）');
  }

  ResolvedMedia? _parseFxTwitter(Map<String, dynamic> json, String tweetId) {
    final tweet = json['tweet'];
    if (tweet is! Map<String, dynamic>) return null;

    Map<String, dynamic>? extractVideoFrom(Map<String, dynamic> node) {
      final media = node['media'];
      if (media is Map<String, dynamic>) {
        final videos = media['videos'];
        if (videos is List && videos.isNotEmpty) {
          final first = videos.first;
          if (first is Map<String, dynamic>) return first;
        }
      }
      return null;
    }

    var video = extractVideoFrom(tweet);
    if (video == null && tweet['quote'] is Map<String, dynamic>) {
      video = extractVideoFrom(tweet['quote'] as Map<String, dynamic>);
    }
    if (video == null) return null;

    final streamUrl = video['url'] as String?;
    if (streamUrl == null || streamUrl.isEmpty) return null;

    final author = (tweet['author'] is Map<String, dynamic>)
        ? ((tweet['author'] as Map<String, dynamic>)['name'] as String?) ?? ''
        : '';
    final text = ((tweet['text'] as String?) ?? '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final shortText = text.length > 36 ? '${text.substring(0, 36)}...' : text;
    final title = [
      if (author.isNotEmpty) author,
      if (shortText.isNotEmpty) shortText,
    ].join(': ');

    return ResolvedMedia(
      url: streamUrl,
      title: title.isNotEmpty ? title : 'X 视频 #$tweetId',
      httpHeaders: const {'User-Agent': defaultUserAgent},
    );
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
        final author = (json['user_name'] as String?) ?? '';
        final text = ((json['text'] as String?) ?? '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        final shortText =
            text.length > 36 ? '${text.substring(0, 36)}...' : text;
        final title = [
          if (author.isNotEmpty) author,
          if (shortText.isNotEmpty) shortText,
        ].join(': ');

        return ResolvedMedia(
          url: url,
          title: title.isNotEmpty ? title : 'X 视频 #$tweetId',
          httpHeaders: const {'User-Agent': defaultUserAgent},
        );
      }
    }
    return null;
  }

  Future<String> _followRedirect(String url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', defaultUserAgent);
      request.followRedirects = true;
      request.maxRedirects = 5;
      final response = await request.close();
      await response.drain<void>();
      if (response.redirects.isNotEmpty) {
        return response.redirects.last.location.toString();
      }
      return url;
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getJson(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(url));
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(
            const Duration(seconds: 12),
          );
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'HTTP ${response.statusCode}',
          uri: Uri.parse(url),
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      throw const FormatException('返回内容不是有效 JSON');
    } finally {
      client.close(force: true);
    }
  }
}
