import '../cookie_store.dart';
import '../../models/video_quality.dart';
import 'bilibili_dash_parser.dart';
import 'video_source_resolver.dart';

/// B站网页链接与 b23.tv 短链解析器
///
/// 带 Cookie（SESSDATA）时尝试更高清晰度（qn 80 → 64 → 32），不带头时保持 720P 公开直链。
class BilibiliResolver implements VideoSourceResolver {
  const BilibiliResolver({
    this.cookies,
    this.videoQuality = VideoQualityPreference.max,
  });

  final CookieStore? cookies;
  /// 视频清晰度上限（默认 max = 最高可用）
  final VideoQualityPreference videoQuality;

  static final RegExp _bvidRegex = RegExp(r'BV[0-9A-Za-z]{10}');
  static final RegExp _aidRegex = RegExp(r'/video/av(\d+)', caseSensitive: false);

  static const _headers = <String, String>{
    'User-Agent': ResolverHttpHelper.defaultUserAgent,
    'Referer': 'https://www.bilibili.com/',
  };

  /// 登录后的清晰度阶梯（B站单文件 durl 接口）。
  static const List<int> loggedInQualityLadder = [80, 64, 32, 16];
  static const List<int> guestQualityLadder = [64, 32, 16];

  /// qn 值对应的像素高度（用于按清晰度上限裁剪阶梯）
  static const Map<int, int> _qnHeights = {80: 1080, 64: 720, 32: 480, 16: 360};

  /// 按全局清晰度上限裁剪 B站清晰度阶梯；无匹配档位时退回最低档
  static List<int> qualityLadderFor(
    VideoQualityPreference pref, {
    required bool loggedIn,
  }) {
    final base = loggedIn ? loggedInQualityLadder : guestQualityLadder;
    final cap = pref.maxHeight;
    if (cap == null) return base;
    final filtered = base.where((qn) => (_qnHeights[qn] ?? 0) <= cap).toList();
    return filtered.isEmpty ? [base.last] : filtered;
  }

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

  /// 构造 playurl 地址（便于单测验证登录 / 游客差异）
  static String buildPlayUrlUrl({
    required String query,
    required int qn,
    required bool loggedIn,
  }) {
    final platform = loggedIn ? 'pc' : 'html5';
    return 'https://api.bilibili.com/x/player/playurl?$query&qn=$qn'
        '&fnval=1&platform=$platform&high_quality=1';
  }

  Map<String, String> _headersFor(String url) {
    final header = cookies?.headerForUrl(url);
    if (header == null || header.isEmpty) return _headers;
    return {..._headers, 'Cookie': header};
  }

  /// 探测当前 Cookie 的登录 / 大会员状态（用于设置页“验证 B站登录”）
  static Future<({bool loggedIn, bool vip, String? uname})> probeLogin(
    CookieStore? cookies,
  ) async {
    const url = 'https://api.bilibili.com/x/web-interface/nav';
    final header = cookies?.headerForUrl(url);
    final json = await ResolverHttpHelper.getJson(
      url,
      headers: {
        ..._headers,
        if (header != null && header.isNotEmpty) 'Cookie': header,
      },
    );
    final data = json['data'];
    if (data is! Map<String, dynamic>) {
      return (loggedIn: false, vip: false, uname: null);
    }
    final loggedIn =
        (json['code'] == 0) && (data['isLogin'] == true || data['isLogin'] == 1);
    final vip = loggedIn && ((data['vipStatus'] as num?)?.toInt() ?? 0) == 1;
    final uname = loggedIn ? (data['uname'] as String?) : null;
    return (loggedIn: loggedIn, vip: vip, uname: uname);
  }

  Future<String> _resolveTargetUrl(String rawUrl) async {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    final host = uri?.host.toLowerCase() ?? '';
    if (host == 'b23.tv' || host.endsWith('.b23.tv')) {
      return ResolverHttpHelper.followRedirect(trimmed);
    }
    return trimmed;
  }

  Future<({String title, String playQuery})> _fetchVideoInfo({
    required String? bvid,
    required String? aid,
    required int pageParam,
  }) async {
    final viewQuery = bvid != null ? 'bvid=$bvid' : 'aid=$aid';
    final viewUrl =
        'https://api.bilibili.com/x/web-interface/view?$viewQuery';
    final viewJson = await ResolverHttpHelper.getJson(
      viewUrl,
      headers: _headersFor(viewUrl),
    );
    if (viewJson['code'] != 0 || viewJson['data'] is! Map<String, dynamic>) {
      throw FormatException(
        'B站视频信息获取失败：${viewJson['message'] ?? viewJson['code']}',
      );
    }

    final data = viewJson['data'] as Map<String, dynamic>;
    final baseTitle =
        (data['title'] as String?)?.trim() ?? (bvid ?? 'B站视频');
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
    final playQuery =
        resolvedBvid != null ? 'bvid=$resolvedBvid&cid=$cid' : 'avid=$aid&cid=$cid';
    return (title: title, playQuery: playQuery);
  }

  Future<String?> _fetchPlayUrl({
    required String playQuery,
    required int qn,
    required bool loggedIn,
  }) async {
    final playUrl = buildPlayUrlUrl(
      query: playQuery,
      qn: qn,
      loggedIn: loggedIn,
    );
    final playJson = await ResolverHttpHelper.getJson(
      playUrl,
      headers: _headersFor(playUrl),
    );
    if (playJson['code'] != 0 || playJson['data'] is! Map<String, dynamic>) {
      throw FormatException(
        'B站播放地址解析失败：${playJson['message'] ?? playJson['code']}',
      );
    }
    final durl = (playJson['data'] as Map<String, dynamic>)['durl'];
    if (durl is! List || durl.isEmpty || durl.first is! Map<String, dynamic>) {
      return null;
    }
    final url = (durl.first as Map<String, dynamic>)['url'] as String?;
    return (url == null || url.isEmpty) ? null : url;
  }

  Future<String> _resolveStreamUrl({
    required String playQuery,
    required bool loggedIn,
  }) async {
    final ladder = qualityLadderFor(videoQuality, loggedIn: loggedIn);
    Object? lastError;
    for (final qn in ladder) {
      try {
        final url = await _fetchPlayUrl(
          playQuery: playQuery,
          qn: qn,
          loggedIn: loggedIn,
        );
        if (url != null) return url;
        lastError = const FormatException(
          '该 B站视频暂未返回公开直链（可能是大会员/版权受限视频，或清晰度需要 DASH 音视频合并）',
        );
      } on FormatException catch (e) {
        lastError = e;
      }
    }
    if (lastError is FormatException) throw lastError;
    throw FormatException('B站播放地址解析失败：${lastError ?? '未知错误'}');
  }

  /// 从 B站 `fnval=16` DASH 响应解析全部清晰度档位（委托至 [BilibiliDashParser]）
  static ({
    List<MediaQualityOption> qualities,
    MediaQualityOption? selected,
  }) parseDashQualities(
    Map<String, dynamic> data, {
    VideoQualityPreference videoQuality = VideoQualityPreference.max,
  }) =>
      BilibiliDashParser.parseDashQualities(data, videoQuality: videoQuality);

  Future<({List<MediaQualityOption> qualities, MediaQualityOption? selected})>
      _tryFetchDash({required String playQuery}) async {
    try {
      final dashUrl =
          'https://api.bilibili.com/x/player/playurl?$playQuery&qn=120'
          '&fnval=16&fnver=0&fourk=1&platform=pc';
      final json = await ResolverHttpHelper.getJson(
        dashUrl,
        headers: _headersFor(dashUrl),
      );
      if (json['code'] == 0 && json['data'] is Map<String, dynamic>) {
        return parseDashQualities(
          json['data'] as Map<String, dynamic>,
          videoQuality: videoQuality,
        );
      }
    } catch (_) {}
    return (qualities: const <MediaQualityOption>[], selected: null);
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final targetUrl = await _resolveTargetUrl(rawUrl);
    final parsed = Uri.tryParse(targetUrl);
    final bvid = _bvidRegex.firstMatch(targetUrl)?.group(0);
    final aid = _aidRegex.firstMatch(targetUrl)?.group(1);
    if (bvid == null && aid == null) {
      throw const FormatException('未能从 B站链接中识别出 BV/AV 号');
    }
    final pageParam = int.tryParse(parsed?.queryParameters['p'] ?? '1') ?? 1;
    final info = await _fetchVideoInfo(
      bvid: bvid,
      aid: aid,
      pageParam: pageParam,
    );
    final hasLoginCookie = cookies?.hasCookiesFor('bilibili.com') ?? false;
    final dash = await _tryFetchDash(playQuery: info.playQuery);
    // 已登录或 DASH 已提供 ≥720p 时直接启用 DASH 多清晰度；游客态若 DASH 仅 480p 则优先回退 html5 720p 直链
    if (dash.selected?.videoUrl != null &&
        (hasLoginCookie || dash.selected!.height >= 720)) {
      return ResolvedMedia(
        url: dash.selected!.videoUrl!,
        title: info.title,
        httpHeaders: _headersFor(dash.selected!.videoUrl!),
        audioUrl: dash.selected!.audioUrl,
        qualities: dash.qualities,
        activeQualityLabel: dash.selected!.label,
      );
    }
    final streamUrl = await _resolveStreamUrl(
      playQuery: info.playQuery,
      loggedIn: hasLoginCookie,
    );
    return ResolvedMedia(
      url: streamUrl,
      title: info.title,
      httpHeaders: _headersFor(streamUrl),
    );
  }
}
