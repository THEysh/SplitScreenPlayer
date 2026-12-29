import 'dart:convert';
import 'dart:io';

import '../../models/video_quality.dart';
import '../cookie_store.dart';
import '../system_proxy_service.dart';
import 'pornhub_parser.dart';
import 'video_source_resolver.dart';

/// Pornhub 站内直出解析器（不依赖 yt-dlp / Cobalt，全端可用）。
///
/// 页面结构与纯解析逻辑由 [PornhubParser] 承担；本类负责会话抓取、embed 回退与 get_media 调度。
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

  // 向后兼容静态转发方法（委托至 PornhubParser）
  static String? extractViewKey(String url) => PornhubParser.extractViewKey(url);
  static List<Map<String, dynamic>> parseMediaDefinitions(String html) =>
      PornhubParser.parseMediaDefinitions(html);
  static String? parseRemoteMediaUrl(List<Map<String, dynamic>> defs) =>
      PornhubParser.parseRemoteMediaUrl(defs);
  static String? pickBestUrl(
    List<(int, String)> candidates,
    VideoQualityPreference pref,
  ) =>
      PornhubParser.pickBestUrl(candidates, pref);
  static String? pickBestMp4Url(
    List<dynamic> items,
    VideoQualityPreference pref,
  ) =>
      PornhubParser.pickBestMp4Url(items, pref);
  static String? pickBestHlsUrl(
    List<Map<String, dynamic>> defs,
    VideoQualityPreference pref,
  ) =>
      PornhubParser.pickBestHlsUrl(defs, pref);
  static String? parseTitle(String html) => PornhubParser.parseTitle(html);
  static Map<String, String> parseSetCookiePairs(List<String> headers) =>
      PornhubParser.parseSetCookiePairs(headers);
  static String? mergeCookieHeader(
    String? storedHeader,
    Map<String, String> sessionCookies,
  ) =>
      PornhubParser.mergeCookieHeader(storedHeader, sessionCookies);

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
      final loaded = await _loadVideoPageWithFallback(client, url, viewkey);
      final defs = parseMediaDefinitions(loaded.body);
      final title = parseTitle(loaded.body) ?? 'Pornhub · $viewkey';
      final headers = <String, String>{
        'User-Agent': ResolverHttpHelper.defaultUserAgent,
        'Referer': loaded.url,
      };

      final direct = await _tryResolveDirectMp4(
        client,
        defs: defs,
        referer: loaded.url,
        sessionCookies: loaded.cookies,
      );
      if (direct.selected?.videoUrl != null) {
        return ResolvedMedia(
          url: direct.selected!.videoUrl!,
          title: title,
          httpHeaders: headers,
          qualities: direct.qualities,
          activeQualityLabel: direct.selected!.label,
        );
      }

      final hls = PornhubParser.extractHlsQualities(defs, videoQuality);
      if (hls.selected?.videoUrl != null) {
        return ResolvedMedia(
          url: hls.selected!.videoUrl!,
          title: title,
          httpHeaders: headers,
          qualities: hls.qualities,
          activeQualityLabel: hls.selected!.label,
        );
      }
      throw const FormatException('Pornhub 未找到可播放的视频流（页面结构可能已更新）');
    } finally {
      client.close(force: true);
    }
  }

  Future<_PhPage> _loadVideoPageWithFallback(
    HttpClient client,
    String url,
    String viewkey,
  ) async {
    // 归一化 /embed/<viewkey> 与 m.pornhub.com 移动域名到标准桌面页，
    // 确保拿到更快的渐进 MP4 列表，避免 embed 重复请求或移动页退化为 HLS
    final parsedUri = Uri.tryParse(url);
    final isEmbedInput = parsedUri?.path.contains('/embed/') ?? false;
    final isMobileHost =
        (parsedUri?.host.toLowerCase() ?? '').startsWith('m.');
    final primaryUrl = (isEmbedInput || isMobileHost)
        ? 'https://www.pornhub.com/view_video.php?viewkey=$viewkey'
        : url;
    final page = await _fetchPage(client, primaryUrl);
    if (page.statusCode == 200 && parseMediaDefinitions(page.body).isNotEmpty) {
      return page;
    }
    // 回退 embed 页：限制更少，页面同样内嵌 flashvars/mediaDefinitions
    final embedUrl = 'https://www.pornhub.com/embed/$viewkey';
    if (primaryUrl != embedUrl) {
      final embed = await _fetchPage(client, embedUrl);
      if (embed.statusCode == 200 &&
          parseMediaDefinitions(embed.body).isNotEmpty) {
        return _PhPage(
          embedUrl,
          embed.statusCode,
          embed.body,
          {...page.cookies, ...embed.cookies},
        );
      }
    }
    if (page.statusCode != 200) {
      throw FormatException(
        'Pornhub 视频页请求失败（HTTP ${page.statusCode}），可能被地区/网络限制或风控拦截',
      );
    }
    throw const FormatException(
      'Pornhub 页面未找到播放信息（可能需要登录/年龄验证，或页面已改版；可在设置中粘贴 Pornhub Cookie 后重试）',
    );
  }

  Future<({List<MediaQualityOption> qualities, MediaQualityOption? selected})>
      _tryResolveDirectMp4(
    HttpClient client, {
    required List<Map<String, dynamic>> defs,
    required String referer,
    required Map<String, String> sessionCookies,
  }) async {
    final remoteUrl = parseRemoteMediaUrl(defs);
    if (remoteUrl == null) {
      return (qualities: const <MediaQualityOption>[], selected: null);
    }
    final cookieHeader = mergeCookieHeader(
      cookies?.headerForUrl(remoteUrl),
      sessionCookies,
    );
    try {
      final mediaItems = await _fetchRemoteMedia(
        client,
        remoteUrl,
        cookieHeader: cookieHeader,
        referer: referer,
      );
      return PornhubParser.extractMp4Qualities(mediaItems, videoQuality);
    } catch (_) {
      // 直链接口失败时交由调用方回退 HLS
      return (qualities: const <MediaQualityOption>[], selected: null);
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

  Future<_PhPage> _fetchPage(HttpClient client, String url) =>
      ResolverHttpHelper.retryTransient(() async {
        final request = await client.getUrl(Uri.parse(url)).timeout(
              const Duration(seconds: 12),
            );
        request.headers.set('User-Agent', ResolverHttpHelper.defaultUserAgent);
        request.headers.set(HttpHeaders.connectionHeader, 'close');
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
        return _PhPage(
          url,
          response.statusCode,
          body,
          parseSetCookiePairs(setCookies),
        );
      });

  Future<List<dynamic>> _fetchRemoteMedia(
    HttpClient client,
    String url, {
    required String? cookieHeader,
    required String referer,
  }) =>
      ResolverHttpHelper.retryTransient(() async {
        final request = await client.getUrl(Uri.parse(url)).timeout(
              const Duration(seconds: 12),
            );
        request.headers.set('User-Agent', ResolverHttpHelper.defaultUserAgent);
        request.headers.set(HttpHeaders.connectionHeader, 'close');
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
      });
}

class _PhPage {
  const _PhPage(this.url, this.statusCode, this.body, this.cookies);

  final String url;
  final int statusCode;
  final String body;
  final Map<String, String> cookies;
}
