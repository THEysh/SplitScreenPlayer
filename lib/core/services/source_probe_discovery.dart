import 'dart:convert';
import 'dart:io';

import 'cookie_store.dart';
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

  /// YouTube 官方常青视频候选（史上首支视频 + Blender 开源演示片）
  static const List<String> youtubeEvergreenUrls = [
    'https://www.youtube.com/watch?v=jNQXAC9IVRw',
    'https://www.youtube.com/watch?v=aqz-KE-bpKQ',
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
      req.headers.set('User-Agent', ResolverHttpHelper.defaultUserAgent);
      req.headers.set('Accept-Language', 'zh-CN,zh;q=0.9,en;q=0.8');
      final cookieHeader = cookies?.headerForUrl(url);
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

  /// 动态发现 91porn 首页在架视频链接
  Future<List<String>> discoverPorn91Videos({
    String? proxy,
    bool followSystemProxy = true,
    CookieStore? cookies,
  }) async {
    final html = await _fetchHtml(
      'https://91porn.com/index.php',
      proxy: proxy,
      followSystemProxy: followSystemProxy,
      cookies: cookies,
    );
    return parseViewKeyUrls(
      html,
      hostPrefix: 'https://91porn.com/view_video.php?viewkey=',
    );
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
    final out = <String>[];
    for (final item in list) {
      if (item is! Map) continue;
      final bvid = (item['bvid'] as String?)?.trim();
      if (bvid != null && bvid.startsWith('BV')) {
        out.add('https://www.bilibili.com/video/$bvid');
        if (out.length >= 2) break;
      }
    }
    return out;
  }

  static List<String> parseBilibiliLiveRoomUrls(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is! List) return const [];
    final out = <String>[];
    for (final item in data) {
      if (item is! Map) continue;
      final roomId = item['roomid'];
      if (roomId != null) {
        out.add('https://live.bilibili.com/$roomId');
        if (out.length >= 3) break;
      }
    }
    return out;
  }

  static List<String> parseHuyaLiveRoomUrls(Map<String, dynamic> json) {
    final datas = (json['data'] as Map?)?['datas'];
    if (datas is! List) return const [];
    final out = <String>[];
    for (final item in datas) {
      if (item is! Map) continue;
      final room = item['profileRoom'];
      if (room != null) {
        out.add('https://www.huya.com/$room');
        if (out.length >= 3) break;
      }
    }
    return out;
  }

  static List<String> parseViewKeyUrls(
    String html, {
    required String hostPrefix,
  }) {
    final regex = RegExp(r'view_video\.php\?viewkey=([0-9a-zA-Z_-]+)');
    final seen = <String>{};
    final out = <String>[];
    for (final match in regex.allMatches(html)) {
      final vk = match.group(1)!;
      if (seen.add(vk)) {
        out.add('$hostPrefix$vk');
        if (out.length >= 2) break;
      }
    }
    return out;
  }
}
