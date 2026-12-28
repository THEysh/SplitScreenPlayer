import 'dart:convert';
import 'dart:io';

import 'cookie_store.dart';
import 'resolvers/porn91_resolver.dart';
import 'resolvers/video_source_resolver.dart';
import 'system_proxy_service.dart';

/// 动态探测目标发现器：
/// 为易下架/易下播的平台实时从公开列表获取在架样例，避免硬编码链接过期导致误报。
class SourceProbeDiscovery {
  const SourceProbeDiscovery({
    this.getJsonOverride,
    this.fetchHtmlOverride,
  });

  final Future<Map<String, dynamic>> Function(
    String url, {
    Map<String, String> headers,
  })? getJsonOverride;

  final Future<String> Function(
    String url, {
    String? proxy,
    bool followSystemProxy,
    CookieStore? cookies,
  })? fetchHtmlOverride;

  /// 官方历史常青推文候选（多条兜底，避免单条删推误报）
  static const List<String> twitterEvergreenUrls = [
    'https://x.com/SpaceX/status/1845442658397049011',
    'https://x.com/SpaceX/status/1768277001614143943',
    'https://x.com/NASA/status/1845873536120959326',
  ];

  /// YouTube 官方常青视频候选（高可用官方 4K MV + 史上首支视频）
  static const List<String> youtubeEvergreenUrls = [
    'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
    'https://www.youtube.com/watch?v=jNQXAC9IVRw',
  ];

  /// TikTok 官方常青视频候选
  static const List<String> tiktokEvergreenUrls = [
    'https://www.tiktok.com/@tiktok/video/7106594312292453675',
  ];

  /// B站热门接口失败时的常青 BV 兜底
  static const List<String> bilibiliFallbackUrls = [
    'https://www.bilibili.com/video/BV1GJ411x7h7',
  ];

  Future<Map<String, dynamic>> _getJson(
    String url, {
    Map<String, String> headers = const {},
  }) {
    final override = getJsonOverride;
    if (override != null) return override(url, headers: headers);
    return ResolverHttpHelper.getJson(url, headers: headers);
  }

  Future<String> _fetchHtml(
    String url, {
    String? proxy,
    bool followSystemProxy = true,
    CookieStore? cookies,
    String? userAgent,
  }) async {
    final override = fetchHtmlOverride;
    if (override != null) {
      return override(
        url,
        proxy: proxy,
        followSystemProxy: followSystemProxy,
        cookies: cookies,
      );
    }
    final effectiveProxy = await SystemProxyService.resolveEffective(
      manualProxy: proxy,
      followSystem: followSystemProxy,
    );
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    if (effectiveProxy != null && ResolverHttpHelper.isHttpProxy(effectiveProxy)) {
      final pUri = Uri.parse(effectiveProxy);
      client.findProxy = (_) => 'PROXY ${pUri.host}:${pUri.port}';
    }
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', userAgent ?? ResolverHttpHelper.defaultUserAgent);
      req.headers.set('Accept-Language', 'zh-CN,zh;q=0.9,en;q=0.8');
      final rawCookie = cookies?.headerForUrl(url);
      final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
      final cookieHeader = (host == '91porn.com' || host.endsWith('.91porn.com'))
          ? Porn91Resolver.stripBrowserBoundCookies(rawCookie)
          : rawCookie;
      if (cookieHeader != null && cookieHeader.isNotEmpty) {
        req.headers.set('Cookie', cookieHeader);
      }
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final body = await utf8.decoder.bind(resp).join();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('HTTP ${resp.statusCode}', uri: Uri.parse(url));
      }
      return body;
    } finally {
      client.close(force: true);
    }
  }

  /// 动态发现当前在架的 B站热门视频链接
  Future<List<String>> discoverBilibiliVideos() async {
    try {
      final json = await _getJson(
        'https://api.bilibili.com/x/web-interface/popular?ps=3&pn=1',
        headers: const {
          'User-Agent': ResolverHttpHelper.defaultUserAgent,
          'Referer': 'https://www.bilibili.com/',
        },
      );
      final urls = parseBilibiliPopularUrls(json);
      if (urls.isNotEmpty) return urls;
    } catch (_) {}
    return bilibiliFallbackUrls;
  }

  /// 动态发现当前正在开播的 B站直播间
  Future<List<String>> discoverBilibiliLiveRooms() async {
    final json = await _getJson(
      'https://api.live.bilibili.com/room/v1/room/get_user_recommend?page=1&page_size=5',
      headers: const {
        'User-Agent': ResolverHttpHelper.defaultUserAgent,
        'Referer': 'https://live.bilibili.com/',
      },
    );
    return parseBilibiliLiveRoomUrls(json);
  }

  /// 动态发现当前正在开播的虎牙直播间
  Future<List<String>> discoverHuyaLiveRooms() async {
    final json = await _getJson(
      'https://www.huya.com/cache.php?m=LiveList&do=getLiveListByPage&tagAll=0&page=1',
      headers: const {
        'User-Agent': ResolverHttpHelper.defaultUserAgent,
        'Referer': 'https://www.huya.com/',
      },
    );
    return parseHuyaLiveRoomUrls(json);
  }

  /// 动态发现当前正在开播的斗鱼直播间（公开列表 120 房实时取前 3 个）
  Future<List<String>> discoverDouyuLiveRooms() async {
    final json = await _getJson(
      'https://www.douyu.com/gapi/rkc/directory/mixList/0_0/1',
      headers: const {
        'User-Agent': ResolverHttpHelper.defaultUserAgent,
        'Referer': 'https://www.douyu.com/',
      },
    );
    return parseDouyuLiveRoomUrls(json);
  }

  /// 动态发现当前正在开播的抖音直播间（首页动态抓 web_rid，兜底 24h 官播间）
  Future<List<String>> discoverDouyinLiveRooms() async {
    try {
      final html = await _fetchHtml(
        'https://live.douyin.com/',
        followSystemProxy: false,
      );
      final found = parseDouyinLiveRoomUrls(html);
      if (found.isNotEmpty) return [...found, 'https://live.douyin.com/80017709309'];
    } catch (_) {}
    return const ['https://live.douyin.com/80017709309'];
  }

  /// 动态发现 Pornhub 首页在架视频链接
  Future<List<String>> discoverPornhubVideos({
    String? proxy,
    bool followSystemProxy = true,
    CookieStore? cookies,
  }) async {
    final html = await _fetchHtml(
      'https://www.pornhub.com/',
      proxy: proxy,
      followSystemProxy: followSystemProxy,
      cookies: cookies,
    );
    return parseViewKeyUrls(
      html,
      hostPrefix: 'https://www.pornhub.com/view_video.php?viewkey=',
    );
  }

  /// 动态发现 91porn 在架视频链接：
  /// 未登录时优先取「上月热门老视频」避免近期新视频登录墙误报；已配 Cookie 时优先测首页最新页。
  Future<List<String>> discoverPorn91Videos({
    String? proxy,
    bool followSystemProxy = true,
    CookieStore? cookies,
    bool preferClassic = true,
  }) async {
    final target = preferClassic
        ? 'https://91porn.com/v.php?category=top&m=-1&viewtype=basic&page=1'
        : 'https://91porn.com/index.php';
    final html = await _fetchHtml(
      target,
      proxy: proxy,
      followSystemProxy: followSystemProxy,
      cookies: cookies,
    );
    return parseViewKeyUrls(
      html,
      hostPrefix: 'https://91porn.com/view_video.php?viewkey=',
    );
  }

  /// 探测抖音移动分享页（iesdouyin）本机直连可达性（需移动端 UA）
  Future<bool> isDouyinShareReachable({CookieStore? cookies}) async {
    try {
      final html = await _fetchHtml(
        'https://www.iesdouyin.com/share/video/7159502929156705567/',
        followSystemProxy: false,
        cookies: cookies,
        userAgent:
            'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
            'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
      );
      return html.contains('_ROUTER_DATA') || html.contains('iesdouyin');
    } catch (_) {
      return false;
    }
  }

  /// 轻量验活真实视频流前 1KB 字节，拦截 HTTP 403 / 0 字节 / HTML 假绿（跳过 Cobalt 一次性 /tunnel）
  Future<void> verifyStreamReadable(
    ResolvedMedia media, {
    String? proxy,
    bool followSystemProxy = true,
  }) async {
    if (fetchHtmlOverride != null) return;
    final uri = Uri.tryParse(media.url);
    if (uri == null || uri.path.contains('/tunnel')) return;
    final effProxy = await SystemProxyService.resolveEffective(
      manualProxy: proxy,
      followSystem: followSystemProxy,
    );
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    if (effProxy != null && ResolverHttpHelper.isHttpProxy(effProxy)) {
      final p = Uri.parse(effProxy);
      client.findProxy = (_) => 'PROXY ${p.host}:${p.port}';
    }
    try {
      final req = await client.getUrl(uri);
      media.httpHeaders.forEach(req.headers.set);
      if (!media.isLive) req.headers.set('Range', 'bytes=0-2047');
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final buf = <int>[];
      await for (final chunk in resp) {
        buf.addAll(chunk);
        if (buf.length >= 1024) break;
      }
      final ct = resp.headers.contentType?.mimeType.toLowerCase() ?? '';
      final looksHtml = ct.contains('html') ||
          utf8.decode(buf.take(48).toList(), allowMalformed: true).trimLeft().startsWith('<');
      if ((resp.statusCode != 200 && resp.statusCode != 206) || buf.isEmpty || looksHtml) {
        throw FormatException('流地址不可播（HTTP ${resp.statusCode}，${buf.isEmpty ? '空响应' : (looksHtml ? '返回HTML拦截页' : ct)}）');
      }
    } finally {
      client.close(force: true);
    }
  }

  /// 探测 YouTube oEmbed 可达性，用于区分「网络被墙」与「出口 IP 触发防机器人验证」
  Future<bool> isYouTubeReachable() async {
    try {
      final json = await _getJson(
        'https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=jNQXAC9IVRw&format=json',
      );
      return (json['title'] as String?)?.isNotEmpty == true;
    } catch (_) {
      return false;
    }
  }

  static List<String> parseBilibiliPopularUrls(Map<String, dynamic> json) {
    final list = (json['data'] as Map?)?['list'];
    if (list is! List) return const [];
    return [
      for (final item in list)
        if (item is Map && (item['bvid'] as String?)?.trim().startsWith('BV') == true)
          'https://www.bilibili.com/video/${(item['bvid'] as String).trim()}',
    ].take(2).toList();
  }

  static List<String> parseBilibiliLiveRoomUrls(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map && item['roomid'] != null) 'https://live.bilibili.com/${item['roomid']}',
    ].take(3).toList();
  }

  static List<String> parseHuyaLiveRoomUrls(Map<String, dynamic> json) {
    final datas = (json['data'] as Map?)?['datas'];
    if (datas is! List) return const [];
    return [
      for (final item in datas)
        if (item is Map && item['profileRoom'] != null) 'https://www.huya.com/${item['profileRoom']}',
    ].take(3).toList();
  }

  static List<String> parseDouyuLiveRoomUrls(Map<String, dynamic> json) {
    final rl = (json['data'] as Map?)?['rl'];
    if (rl is! List) return const [];
    return [
      for (final item in rl)
        if (item is Map && item['rid'] != null) 'https://www.douyu.com/${item['rid']}',
    ].take(3).toList();
  }

  static List<String> parseDouyinLiveRoomUrls(String html) {
    final regex = RegExp(r'web_rid\\?":\\?"(\d{5,18})\\?"');
    return regex.allMatches(html).map((m) => 'https://live.douyin.com/${m.group(1)!}').toSet().take(2).toList();
  }

  static List<String> parseViewKeyUrls(String html, {required String hostPrefix}) {
    final regex = RegExp(r'view_video\.php\?viewkey=([0-9a-zA-Z_-]+)');
    return regex.allMatches(html).map((m) => '$hostPrefix${m.group(1)!}').toSet().take(2).toList();
  }
}
