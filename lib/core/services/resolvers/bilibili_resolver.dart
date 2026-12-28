import 'video_source_resolver.dart';

/// B站网页链接与 b23.tv 短链解析器
class BilibiliResolver implements VideoSourceResolver {
  const BilibiliResolver();

  static final RegExp _bvidRegex = RegExp(r'BV[0-9A-Za-z]{10}');
  static final RegExp _aidRegex = RegExp(r'/video/av(\d+)', caseSensitive: false);

  static const _headers = <String, String>{
    'User-Agent': ResolverHttpHelper.defaultUserAgent,
    'Referer': 'https://www.bilibili.com/',
  };

  @override
  String get name => 'Bilibili';

  @override
  bool canResolve(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return false;
    final host = uri.host.toLowerCase();
    if (host == 'b23.tv' || host.endsWith('.b23.tv')) return true;
    if (host == 'bilibili.com' || host.endsWith('.bilibili.com')) {
      return _bvidRegex.hasMatch(url) || _aidRegex.hasMatch(url);
    }
    return false;
  }

  @override
  String? summarize(String url) {
    if (!canResolve(url)) return null;
    final bv = _bvidRegex.firstMatch(url)?.group(0);
    return bv != null ? 'B站 · $bv' : 'B站视频链接';
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    var targetUrl = rawUrl.trim();
    final uri = Uri.tryParse(targetUrl);
    if (uri != null &&
        (uri.host.toLowerCase() == 'b23.tv' ||
            uri.host.toLowerCase().endsWith('.b23.tv'))) {
      targetUrl = await ResolverHttpHelper.followRedirect(targetUrl);
    }

    final parsed = Uri.tryParse(targetUrl);
    final bvid = _bvidRegex.firstMatch(targetUrl)?.group(0);
    final aid = _aidRegex.firstMatch(targetUrl)?.group(1);
    if (bvid == null && aid == null) {
      throw const FormatException('未能从 B站链接中识别出 BV/AV 号');
    }

    final pageParam = int.tryParse(parsed?.queryParameters['p'] ?? '1') ?? 1;
    final viewQuery = bvid != null ? 'bvid=$bvid' : 'aid=$aid';
    final viewJson = await ResolverHttpHelper.getJson(
      'https://api.bilibili.com/x/web-interface/view?$viewQuery',
      headers: _headers,
    );

    if (viewJson['code'] != 0 || viewJson['data'] is! Map<String, dynamic>) {
      throw FormatException(
        'B站视频信息获取失败：${viewJson['message'] ?? viewJson['code']}',
      );
    }

    final data = viewJson['data'] as Map<String, dynamic>;
    final baseTitle = (data['title'] as String?)?.trim() ?? (bvid ?? 'B站视频');
    final resolvedBvid = (data['bvid'] as String?) ?? bvid;

    var cid = (data['cid'] as num?)?.toInt();
    var title = baseTitle;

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
    final playJson = await ResolverHttpHelper.getJson(
      'https://api.bilibili.com/x/player/playurl?$playQuery&qn=64&fnval=1&platform=html5&high_quality=1',
      headers: _headers,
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
      httpHeaders: _headers,
    );
  }
}
