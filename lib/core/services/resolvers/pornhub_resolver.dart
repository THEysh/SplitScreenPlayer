import 'dart:convert';
import 'dart:io';

import '../../models/video_quality.dart';
import '../cookie_store.dart';
import '../system_proxy_service.dart';
import 'video_source_resolver.dart';

/// Pornhub 站内直出解析器（不依赖 yt-dlp / Cobalt，全端可用）。
///
/// 页面结构（2026-12 实测）：
/// - 视频页 `view_video.php?viewkey=<id>` 的 `flashvars_<数字>` JSON 内含
///   `mediaDefinitions`：若干 HLS 清晰度（1080/720/480/240）+ 一条 `remote` 的
///   `/video/get_media?s=...` 入口。
/// - 带页面下发的会话 Cookie 请求 get_media，返回各清晰度直连 MP4（支持 Range 206）；
///   `HttpClient` 不会自动持久化 Cookie，需要手动收集 Set-Cookie。
/// - 直链播放需带浏览器 UA 与视频页 Referer；get_media 不可用时回退 HLS master。
class PornhubResolver implements VideoSourceResolver {
  const PornhubResolver({
    this.proxy,
    this.followSystemProxy = true,
    this.cookies,
    this.videoQuality = VideoQualityPreference.max,
  });

  /// 手动代理（与 App 设置一致，仅 http 代理可被 Dart HttpClient 使用）
  final String? proxy;
  final bool followSystemProxy;

  /// 跨端登录凭证（pornhub.com 的 Cookie 会附加到视频页与 get_media 请求）
  final CookieStore? cookies;

  /// 清晰度上限（默认 max = 最高可用）
  final VideoQualityPreference videoQuality;

  static final RegExp _flashvarsPattern = RegExp(
    r'flashvars_\d+\s*=\s*(\{.*?\});',
    dotAll: true,
  );
  static final RegExp _ogTitlePattern = RegExp(
    r'''<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _titleTagPattern = RegExp(
    r'<title[^>]*>(.*?)</title>',
    dotAll: true,
    caseSensitive: false,
  );
  static final RegExp _embedPathPattern = RegExp(r'/embed/([0-9a-zA-Z]+)');

  @override
  String get name => 'Pornhub';

  @override
  bool canResolve(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return false;
    final host = uri.host.toLowerCase();
    if (host != 'pornhub.com' && !host.endsWith('.pornhub.com')) return false;
    return extractViewKey(url) != null;
  }

  @override
  String? summarize(String url) {
    if (!canResolve(url)) return null;
    final viewkey = extractViewKey(url);
    if (viewkey == null) return 'Pornhub 视频';
    return 'Pornhub · ${viewkey.length > 10 ? viewkey.substring(0, 10) : viewkey}';
  }

  static String? extractViewKey(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    final vk = uri.queryParameters['viewkey']?.trim();
    if (vk != null && vk.isNotEmpty) return vk;
    final match = _embedPathPattern.firstMatch(uri.path);
    return match?.group(1);
  }

  /// 提取 flashvars 里的 mediaDefinitions 列表（纯函数便于单测）
  static List<Map<String, dynamic>> parseMediaDefinitions(String html) {
    for (final match in _flashvarsPattern.allMatches(html)) {
      try {
        final decoded = jsonDecode(match.group(1)!);
        if (decoded is! Map<String, dynamic>) continue;
        final defs = decoded['mediaDefinitions'];
        if (defs is! List) continue;
        final result = <Map<String, dynamic>>[];
        for (final item in defs) {
          if (item is! Map<String, dynamic>) continue;
          final url = (item['videoUrl'] as String?)?.trim();
          if (url != null && url.isNotEmpty) result.add(item);
        }
        if (result.isNotEmpty) return result;
      } catch (_) {
        // 继续尝试下一个 flashvars 块
      }
    }
    return const [];
  }

  static bool _isRemoteMp4(Map<String, dynamic> item) {
    final remote = item['remote'];
    final isRemote = remote == true || remote == 'True' || remote == 'true';
    final format = (item['format'] as String?)?.toLowerCase();
    final url = item['videoUrl'] as String? ?? '';
    return (isRemote || format == 'mp4') && url.contains('get_media');
  }

  /// 找到 /video/get_media 远程入口
  static String? parseRemoteMediaUrl(List<Map<String, dynamic>> defs) {
    for (final item in defs) {
      if (_isRemoteMp4(item)) return item['videoUrl'] as String;
    }
    return null;
  }

  static int _heightOf(Map<String, dynamic> item) {
    final h = item['height'];
    if (h is num) return h.toInt();
    if (h is String) return int.tryParse(h) ?? 0;
    final q = item['quality'];
    if (q is num) return q.toInt();
    if (q is String) return int.tryParse(q) ?? 0;
    return 0;
  }

  /// 在 (height, url) 候选中按清晰度上限选最高可用；无匹配档位时回退最低档
  static String? pickBestUrl(
    List<(int, String)> candidates,
    VideoQualityPreference pref,
  ) {
    if (candidates.isEmpty) return null;
    final cap = pref.maxHeight;
    if (cap == null) {
      final sorted = [...candidates]..sort((a, b) => b.$1.compareTo(a.$1));
      return sorted.first.$2;
    }
    final allowed = candidates.where((c) => c.$1 > 0 && c.$1 <= cap).toList();
    if (allowed.isNotEmpty) {
      final sorted = [...allowed]..sort((a, b) => b.$1.compareTo(a.$1));
      return sorted.first.$2;
    }
    // 站点所有档位都高于上限：选最低档
    final sorted = [...candidates]..sort((a, b) => a.$1.compareTo(b.$1));
    return sorted.first.$2;
  }

  /// 从 get_media 返回的 MP4 列表里按上限选最高可用
  static String? pickBestMp4Url(
    List<dynamic> items,
    VideoQualityPreference pref,
  ) {
    final candidates = <(int, String)>[];
    for (final item in items) {
      if (item is! Map<String, dynamic>) continue;
      final format = (item['format'] as String?)?.toLowerCase();
      if (format != null && format != 'mp4') continue;
      final url = (item['videoUrl'] as String?)?.trim();
      if (url == null || url.isEmpty) continue;
      candidates.add((_heightOf(item), url));
    }
    return pickBestUrl(candidates, pref);
  }

  /// 从页面 mediaDefinitions 的 HLS 项里按上限选最高可用（get_media 失败时兜底）
  static String? pickBestHlsUrl(
    List<Map<String, dynamic>> defs,
    VideoQualityPreference pref,
  ) {
    final candidates = <(int, String)>[];
    for (final item in defs) {
      final format = (item['format'] as String?)?.toLowerCase();
      if (format != null && format != 'hls') continue;
      final url = (item['videoUrl'] as String?)?.trim();
      if (url == null || url.isEmpty) continue;
      candidates.add((_heightOf(item), url));
    }
    return pickBestUrl(candidates, pref);
  }

  /// 取 og:title 或 <title> 作为视频标题（纯函数便于单测）
  static String? parseTitle(String html) {
    String? raw;
    final og = _ogTitlePattern.firstMatch(html);
    if (og != null) raw = og.group(1);
    if (raw == null || raw.trim().isEmpty) {
      final tag = _titleTagPattern.firstMatch(html);
      if (tag != null) {
        raw = tag.group(1)!.replaceFirst(
              RegExp(r'\s*[-|]\s*Pornhub\.com\s*$', caseSensitive: false),
              '',
            );
      }
    }
    if (raw == null) return null;
    final title = _decodeEntities(raw).replaceAll(RegExp(r'\s+'), ' ').trim();
    return title.isEmpty ? null : title;
  }

  static String _decodeEntities(String raw) => raw
      .replaceAll('&amp;', '&')
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  /// 解析 Set-Cookie 头为 name=value 对（只取首段）
  static Map<String, String> parseSetCookiePairs(List<String> headers) {
    final pairs = <String, String>{};
    for (final raw in headers) {
      final first = raw.split(';').first.trim();
      final idx = first.indexOf('=');
      if (idx <= 0) continue;
      pairs[first.substring(0, idx).trim()] = first.substring(idx + 1).trim();
    }
    return pairs;
  }

  /// 合并用户 Cookie 与页面会话 Cookie（会话 Cookie 覆盖同名项）
  static String? mergeCookieHeader(
    String? storedHeader,
    Map<String, String> sessionCookies,
  ) {
    final pairs = <String, String>{};
    if (storedHeader != null && storedHeader.trim().isNotEmpty) {
      for (final part in storedHeader.split(';')) {
        final idx = part.indexOf('=');
        if (idx <= 0) continue;
        pairs[part.substring(0, idx).trim()] = part.substring(idx + 1).trim();
      }
    }
    pairs.addAll(sessionCookies);
    if (pairs.isEmpty) return null;
    return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final url = rawUrl.trim();
    final viewkey = extractViewKey(url);
    if (viewkey == null) {
      throw const FormatException('不是 Pornhub 视频页链接（缺少 viewkey）');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 10);
    await _applyProxy(client);
    try {
      var pageUrl = url;
      final page = await _fetchPage(client, pageUrl);
      var html = page.body;
      final sessionCookies = Map<String, String>.from(page.cookies);
      if (page.statusCode != 200 || parseMediaDefinitions(html).isEmpty) {
        // 回退 embed 页：限制更少，页面同样内嵌 flashvars/mediaDefinitions
        final embedUrl = 'https://www.pornhub.com/embed/$viewkey';
        final embed = await _fetchPage(client, embedUrl);
        if (embed.statusCode == 200 &&
            parseMediaDefinitions(embed.body).isNotEmpty) {
          pageUrl = embedUrl;
          html = embed.body;
          sessionCookies.addAll(embed.cookies);
        } else if (page.statusCode != 200) {
          throw FormatException(
            'Pornhub 视频页请求失败（HTTP ${page.statusCode}），可能被地区/网络限制或风控拦截',
          );
        } else {
          throw const FormatException(
            'Pornhub 页面未找到播放信息（可能需要登录/年龄验证，或页面已改版；可在设置中粘贴 Pornhub Cookie 后重试）',
          );
        }
      }

      final defs = parseMediaDefinitions(html);
      final title = parseTitle(html) ?? 'Pornhub · $viewkey';
      final headers = <String, String>{
        'User-Agent': ResolverHttpHelper.defaultUserAgent,
        'Referer': pageUrl,
      };

      final remoteUrl = parseRemoteMediaUrl(defs);
      if (remoteUrl != null) {
        final cookieHeader = mergeCookieHeader(
          cookies?.headerForUrl(remoteUrl),
          sessionCookies,
        );
        try {
          final mediaItems = await _fetchRemoteMedia(
            client,
            remoteUrl,
            cookieHeader: cookieHeader,
            referer: pageUrl,
          );
          final direct = pickBestMp4Url(mediaItems, videoQuality);
          if (direct != null) {
            return ResolvedMedia(
              url: direct,
              title: title,
              httpHeaders: headers,
            );
          }
        } catch (_) {
          // 直链接口失败时回退 HLS
        }
      }

      final hls = pickBestHlsUrl(defs, videoQuality);
      if (hls != null) {
        return ResolvedMedia(url: hls, title: title, httpHeaders: headers);
      }
      throw const FormatException('Pornhub 未找到可播放的视频流（页面结构可能已更新）');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _applyProxy(HttpClient client) async {
    final effective = await SystemProxyService.resolveEffective(
      manualProxy: proxy,
      followSystem: followSystemProxy,
    );
    if (effective == null || !ResolverHttpHelper.isHttpProxy(effective)) {
      return;
    }
    final p = Uri.tryParse(effective);
    if (p == null || p.host.isEmpty) return;
    final port = p.hasPort ? p.port : 80;
    client.findProxy = (uri) => 'PROXY ${p.host}:$port';
  }

  Future<_PhPage> _fetchPage(HttpClient client, String url) async {
    final request = await client.getUrl(Uri.parse(url)).timeout(
          const Duration(seconds: 12),
        );
    request.headers.set('User-Agent', ResolverHttpHelper.defaultUserAgent);
    request.headers.set(
      'Accept',
      'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    );
    request.headers.set('Accept-Language', 'en-US,en;q=0.9');
    request.headers.set('Referer', 'https://www.pornhub.com/');
    final stored = cookies?.headerForUrl(url);
    if (stored != null && stored.isNotEmpty) {
      request.headers.set('Cookie', stored);
    }
    final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
    final body = await utf8.decoder.bind(response).join().timeout(
          const Duration(seconds: 15),
        );
    final setCookies =
        response.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
    return _PhPage(response.statusCode, body, parseSetCookiePairs(setCookies));
  }

  Future<List<dynamic>> _fetchRemoteMedia(
    HttpClient client,
    String url, {
    required String? cookieHeader,
    required String referer,
  }) async {
    final request = await client.getUrl(Uri.parse(url)).timeout(
          const Duration(seconds: 12),
        );
    request.headers.set('User-Agent', ResolverHttpHelper.defaultUserAgent);
    request.headers.set(
      'Accept',
      'application/json, text/javascript, */*; q=0.01',
    );
    request.headers.set('Accept-Language', 'en-US,en;q=0.9');
    request.headers.set('Referer', referer);
    request.headers.set('X-Requested-With', 'XMLHttpRequest');
    if (cookieHeader != null && cookieHeader.isNotEmpty) {
      request.headers.set('Cookie', cookieHeader);
    }
    final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
    final text = await utf8.decoder.bind(response).join().timeout(
          const Duration(seconds: 15),
        );
    if (response.statusCode != 200) {
      throw FormatException(
        'Pornhub get_media 请求失败（HTTP ${response.statusCode}）',
      );
    }
    final decoded = jsonDecode(text);
    if (decoded is! List) {
      throw const FormatException('Pornhub get_media 返回格式异常');
    }
    return decoded;
  }
}

class _PhPage {
  const _PhPage(this.statusCode, this.body, this.cookies);

  final int statusCode;
  final String body;
  final Map<String, String> cookies;
}
