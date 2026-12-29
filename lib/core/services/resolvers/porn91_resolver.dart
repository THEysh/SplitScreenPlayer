import 'dart:convert';
import 'dart:io';

import '../cookie_store.dart';
import '../system_proxy_service.dart';
import 'video_source_resolver.dart';

/// 91porn 站内直出解析器（不依赖 yt-dlp，yt-dlp 已官方拒绝支持该站）。
///
/// 页面结构（2026-12 实测）：
/// - 视频页 `view_video.php?viewkey=<id>` 必须携带列表页下发的 `c` token，
///   否则被 Cloudflare 403 拦截；首页 /index.php 中任意一条
///   `view_video.php?viewkey=...&c=<token>` 的 token 可跨视频复用。
/// - 页面内嵌 `document.write(strencode2("<percent-encoded HTML>"))`，
///   percent-decode 后是 `<source src='https://cdn.../xxx.mp4?st=...'>`。
/// - 播放直链支持 HTTP Range（206），需要带浏览器 UA 与视频页 Referer。
/// - 高清页 `view_video_hd.php` 仅 VIP 会员可看（页面提示 Sorry, only VIP member...）。
class Porn91Resolver implements VideoSourceResolver {
  const Porn91Resolver({
    this.proxy,
    this.followSystemProxy = true,
    this.cookies,
  });

  /// 手动代理（与 App 设置一致，仅 http 代理可被 Dart HttpClient 使用）
  final String? proxy;
  final bool followSystemProxy;

  /// 跨端登录凭证（.91porn.com 的 Cookie 会附加到视频页 / 首页请求）
  final CookieStore? cookies;

  static final RegExp _viewLinkPattern = RegExp(
    r'''view_video\.php\?viewkey=[0-9a-zA-Z]+[^"'\s<>]*''',
    caseSensitive: false,
  );
  static final RegExp _cParamPattern = RegExp(
    r'[?&]c=([A-Za-z0-9_\-]+)',
  );
  /// 兼容旧版 `document.write(strencode2("..."))` 与 2026 新版 `var vbF0=strencode2("...")`
  static final RegExp _strencodePattern = RegExp(
    r'''strencode2\(\s*(?:"([^"]+)"|'([^']+)')\s*\)''',
    caseSensitive: false,
  );
  static final RegExp _htmlCommentPattern = RegExp(r'<!--[\s\S]*?-->');
  static final RegExp _sourcePattern = RegExp(
    r'''<source\s+[^>]*src=['"]([^'"]+)['"]''',
    caseSensitive: false,
  );
  static final RegExp _titlePattern = RegExp(
    r'<h4[^>]*>(.*?)</h4>',
    dotAll: true,
    caseSensitive: false,
  );

  @override
  String get name => '91porn';

  @override
  bool canResolve(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return false;
    final host = uri.host.toLowerCase();
    if (host != '91porn.com' && !host.endsWith('.91porn.com')) return false;
    final path = uri.path.toLowerCase();
    return path.contains('view_video.php') || path.contains('view_video_hd.php');
  }

  @override
  String? summarize(String url) {
    if (!canResolve(url)) return null;
    final viewkey = extractViewKey(url);
    if (viewkey == null) return '91porn 视频';
    return '91porn · ${viewkey.length > 10 ? viewkey.substring(0, 10) : viewkey}';
  }

  static String? extractViewKey(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    final vk = uri.queryParameters['viewkey'];
    return (vk == null || vk.trim().isEmpty) ? null : vk.trim();
  }

  /// 从列表页 HTML 中提取任意一条视频链接携带的 `c` token
  static String? extractCToken(String html) {
    for (final link in _viewLinkPattern.allMatches(html)) {
      final c = _cParamPattern.firstMatch(link.group(0)!);
      if (c != null) return c.group(1);
    }
    return null;
  }

  /// 还原页面里的 strencode2 载荷并取第一个 `<source src>`；
  /// 已登录态页面常直接输出明文 `<source src="...mp4/m3u8">`，无 strencode2 时自动回退明文匹配。
  static String? parseSourceUrl(String html) {
    for (final match in _strencodePattern.allMatches(html)) {
      final raw = match.group(1) ?? match.group(2);
      if (raw == null || raw.isEmpty) continue;
      String decoded;
      try {
        decoded = Uri.decodeComponent(raw);
      } catch (_) {
        continue;
      }
      final source = _sourcePattern.firstMatch(decoded);
      if (source != null) {
        return source.group(1)!.replaceAll('&amp;', '&');
      }
    }
    // 回退明文 <source> 前先剔除 HTML 注释，避免误命中页面注释里的假蜜罐链接（如 358999.mp4）
    final uncommented = html.replaceAll(_htmlCommentPattern, '');
    for (final match in _sourcePattern.allMatches(uncommented)) {
      final candidate = match.group(1)!.replaceAll('&amp;', '&').trim();
      final lower = candidate.toLowerCase();
      if (lower.startsWith('http') &&
          (lower.contains('.mp4') || lower.contains('.m3u8'))) {
        return candidate;
      }
    }
    return null;
  }

  /// 取页面第一个 `<h4>` 作为视频标题（实测即视频标题；次个为 Video Information）
  static String? parseTitle(String html) {
    final match = _titlePattern.firstMatch(html);
    if (match == null) return null;
    final title = match
        .group(1)!
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&#039;', "'")
        .replaceAll('&quot;', '"')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return title.isEmpty ? null : title;
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final url = rawUrl.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || !canResolve(url)) {
      throw const FormatException('不是 91porn 视频页链接');
    }
    final viewkey = extractViewKey(url);
    if (viewkey == null) {
      throw const FormatException('链接缺少 viewkey，请粘贴具体视频播放页链接');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 10);
    await _applyProxy(client);
    try {
      var pageUrl = url;
      var token = uri.queryParameters['c'];
      if (token == null || token.isEmpty) {
        token = await _fetchFreshCToken(client, uri.host);
        if (token == null) {
          throw const FormatException(
            '未能从 91porn 首页获取访问 token（可能被 Cloudflare 拦截或代理不可用）',
          );
        }
        pageUrl = _withCPageUrl(uri, token).toString();
      }

      var page = await _getVideoPage(client, pageUrl, refererHost: uri.host);
      if (!_looksLikePlayablePage(page.body)) {
        // 链接里的 c 过期 / 无效：重新从首页取 token 再试一次
        final fresh = await _fetchFreshCToken(client, uri.host);
        if (fresh != null && fresh != token) {
          token = fresh;
          pageUrl = _withCPageUrl(uri, token).toString();
          page = await _getVideoPage(client, pageUrl, refererHost: uri.host);
        }
      }

      if (page.statusCode != 200) {
        throw FormatException(
          '91porn 视频页请求失败（HTTP ${page.statusCode}），可能被 Cloudflare 风控拦截',
        );
      }
      final html = page.body;
      if (html.contains('only VIP member can watch HD')) {
        throw const FormatException(
          '91porn 高清版仅 VIP 会员可看：请在设置中粘贴/导入 VIP 账号的 91porn Cookie 后重试',
        );
      }
      final sourceUrl = parseSourceUrl(html);
      if (sourceUrl == null) {
        final isHd = uri.path.toLowerCase().contains('view_video_hd.php');
        throw FormatException(
          isHd
              ? '91porn 高清页（view_video_hd.php）仅 VIP 会员可看：请在设置中配置 VIP 账号 Cookie，或改用普通页 view_video.php'
              : '91porn 视频页未找到播放地址（可能仅登录会员/新视频可见：请在设置中填写 91porn Cookie；或页面结构已更新）',
        );
      }

      return ResolvedMedia(
        url: sourceUrl,
        title: parseTitle(html) ?? '91porn · $viewkey',
        httpHeaders: {
          'User-Agent': ResolverHttpHelper.defaultUserAgent,
          'Referer': pageUrl,
        },
      );
    } finally {
      client.close(force: true);
    }
  }

  bool _looksLikePlayablePage(String html) => parseSourceUrl(html) != null;

  static Uri _withCPageUrl(Uri uri, String token) {
    final params = Map<String, String>.from(uri.queryParameters);
    params['c'] = token;
    return uri.replace(queryParameters: params);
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

  Future<String?> _fetchFreshCToken(HttpClient client, String host) async {
    final candidateHosts = <String>[
      host,
      'www.91porn.com',
    ];
    for (final h in candidateHosts) {
      try {
        final result = await _get(client, 'https://$h/index.php');
        if (result.statusCode != 200) continue;
        final token = extractCToken(result.body);
        if (token != null) return token;
      } catch (_) {
        // 尝试下一个主机
      }
    }
    return null;
  }

  Future<_HtmlResult> _getVideoPage(
    HttpClient client,
    String url, {
    required String refererHost,
  }) {
    return _get(
      client,
      url,
      headers: {
        'Accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
        'Referer': 'https://$refererHost/index.php',
      },
    );
  }

  /// 过滤仅绑定浏览器 TLS 指纹/UA 的 Cloudflare Cookie（防止跨客户端触发 HTTP 403）
  static String? stripBrowserBoundCookies(String? cookieHeader) {
    if (cookieHeader == null || cookieHeader.trim().isEmpty) return null;
    final kept = <String>[];
    for (final part in cookieHeader.split(';')) {
      final seg = part.trim();
      if (seg.isEmpty) continue;
      final eq = seg.indexOf('=');
      final key = (eq > 0 ? seg.substring(0, eq) : seg).trim().toLowerCase();
      if (key == 'cf_clearance' || key == '__cf_bm') continue;
      kept.add(seg);
    }
    return kept.isEmpty ? null : kept.join('; ');
  }

  Future<_HtmlResult> _get(
    HttpClient client,
    String url, {
    Map<String, String> headers = const {},
  }) =>
      ResolverHttpHelper.retryTransient(() async {
        final request = await client.getUrl(Uri.parse(url)).timeout(
              const Duration(seconds: 12),
            );
        request.headers.set('User-Agent', ResolverHttpHelper.defaultUserAgent);
        // 避免复用代理/Cloudflare 半关闭 Keep-Alive 连接导致 Connection closed while receiving data
        request.headers.set(HttpHeaders.connectionHeader, 'close');
        headers.forEach(request.headers.set);
        final cookieHeader =
            stripBrowserBoundCookies(cookies?.headerForUrl(url));
        if (cookieHeader != null &&
            cookieHeader.isNotEmpty &&
            !headers.containsKey('Cookie')) {
          request.headers.set('Cookie', cookieHeader);
        }
        final response = await request.close().timeout(
              const Duration(seconds: 15),
            );
        final body = await utf8.decoder.bind(response).join().timeout(
              const Duration(seconds: 15),
            );
        return _HtmlResult(response.statusCode, body);
      });
}

class _HtmlResult {
  const _HtmlResult(this.statusCode, this.body);
  final int statusCode;
  final String body;
}
