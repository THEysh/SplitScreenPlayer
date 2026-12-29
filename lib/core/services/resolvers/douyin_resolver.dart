import 'dart:convert';
import 'dart:io';

import '../cookie_store.dart';
import 'video_source_resolver.dart';

/// 抖音（Douyin）纯 Dart 轻量直连解析器：
/// 手机/桌面直接用本机网络解析 `douyin.com` / `v.douyin.com` / `iesdouyin.com` 公开短视频，
/// 绕开海外服务器风控，不消耗远程 Cobalt 流量。
class DouyinResolver implements VideoSourceResolver {
  const DouyinResolver({this.cookies});

  final CookieStore? cookies;

  static const String _mobileUa =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) '
      'Version/17.0 Mobile/15E148 Safari/604.1';

  static final RegExp _videoIdRegex = RegExp(
    r'/(?:video|note|slides|share/video)/(\d{10,25})',
    caseSensitive: false,
  );
  static final RegExp _modalIdRegex = RegExp(r'[?&]modal_id=(\d{10,25})');
  static final RegExp _routerDataRegex = RegExp(
    r'window\._ROUTER_DATA\s*=\s*(\{.*?\})\s*</script>',
    dotAll: true,
  );

  @override
  String get name => 'Douyin';

  @override
  bool canResolve(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host == 'douyin.com' ||
        host.endsWith('.douyin.com') ||
        host == 'iesdouyin.com' ||
        host.endsWith('.iesdouyin.com');
  }

  @override
  String? summarize(String url) {
    if (!canResolve(url)) return null;
    final id = extractVideoId(url);
    return id != null ? '抖音 · $id' : '抖音视频链接';
  }

  static String? extractVideoId(String url) {
    final trimmed = url.trim();
    return _videoIdRegex.firstMatch(trimmed)?.group(1) ??
        _modalIdRegex.firstMatch(trimmed)?.group(1);
  }

  /// 从 iesdouyin 移动分享页 HTML 中解析无水印直链与标题（纯函数，便于离线单测）
  static ({String url, String title})? parseSharePageHtml(String html) {
    final result = parseSharePageDetail(html);
    if (result.url == null || result.title == null) return null;
    return (url: result.url!, title: result.title!);
  }

  /// 带过滤原因的完整解析：可区分「作品已私密/下架」与「页面风控」
  static ({String? url, String? title, String? filterReason})
      parseSharePageDetail(String html) {
    final match = _routerDataRegex.firstMatch(html);
    if (match == null) {
      return (url: null, title: null, filterReason: null);
    }
    Map<String, dynamic> root;
    try {
      final decoded = jsonDecode(match.group(1)!);
      if (decoded is! Map<String, dynamic>) {
        return (url: null, title: null, filterReason: null);
      }
      root = decoded;
    } catch (_) {
      return (url: null, title: null, filterReason: null);
    }
    final loaderData = root['loaderData'];
    if (loaderData is! Map<String, dynamic>) {
      return (url: null, title: null, filterReason: null);
    }

    Map<String, dynamic>? item;
    String? filterReason;
    for (final value in loaderData.values) {
      if (value is! Map<String, dynamic>) continue;
      final res = value['videoInfoRes'];
      if (res is Map<String, dynamic>) {
        final list = res['item_list'];
        if (list is List && list.isNotEmpty && list.first is Map) {
          item = Map<String, dynamic>.from(list.first as Map);
          break;
        }
        final filtered = res['filter_list'];
        if (filtered is List && filtered.isNotEmpty && filtered.first is Map) {
          final f = filtered.first as Map;
          final reason = (f['filter_reason'] as String?)?.trim();
          final detail = (f['detail_msg'] as String?)?.trim();
          filterReason = (detail != null && detail.isNotEmpty)
              ? detail
              : (reason != null && reason.isNotEmpty ? reason : null);
        }
      }
    }
    if (item == null) {
      return (url: null, title: null, filterReason: filterReason);
    }

    final video = item['video'];
    final playAddr = video is Map ? video['play_addr'] : null;
    final urlList = playAddr is Map ? playAddr['url_list'] : null;
    if (urlList is! List || urlList.isEmpty) {
      return (url: null, title: null, filterReason: filterReason);
    }

    var rawUrl = (urlList.first as String?)?.trim() ?? '';
    if (rawUrl.isEmpty) {
      return (url: null, title: null, filterReason: filterReason);
    }
    // playwm -> play 切换为无水印直链
    rawUrl = rawUrl.replaceFirst('/playwm/', '/play/');
    if (rawUrl.startsWith('//')) rawUrl = 'https:$rawUrl';

    final desc = ((item['desc'] as String?) ?? '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final author = (item['author'] is Map)
        ? ((item['author'] as Map)['nickname'] as String?)?.trim() ?? ''
        : '';
    final title = desc.isNotEmpty
        ? (author.isNotEmpty ? '$author：$desc' : desc)
        : (author.isNotEmpty ? '$author 的抖音视频' : '抖音视频');
    return (url: rawUrl, title: title, filterReason: null);
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    var target = rawUrl.trim();
    var videoId = extractVideoId(target);
    if (videoId == null) {
      // 处理 v.douyin.com 短链重定向
      target = await _followMobileRedirect(target);
      videoId = extractVideoId(target);
    }
    if (videoId == null) {
      throw const FormatException('未能从抖音链接中识别视频 ID（请复制具体视频分享链接）');
    }

    final candidatePages = [
      'https://m.douyin.com/share/video/$videoId/',
      'https://www.iesdouyin.com/share/video/$videoId/',
    ];
    ({String? url, String? title, String? filterReason}) parsed =
        (url: null, title: null, filterReason: null);
    for (final shareUrl in candidatePages) {
      final cookieHeader = cookies?.headerForUrl(shareUrl) ??
          cookies?.headerForUrl('https://www.douyin.com/');
      try {
        final html = await ResolverHttpHelper.getText(
          shareUrl,
          headers: {
            'User-Agent': _mobileUa,
            'Referer': 'https://www.douyin.com/',
            'Accept-Language': 'zh-CN,zh;q=0.9',
            if (cookieHeader != null && cookieHeader.isNotEmpty)
              'Cookie': cookieHeader,
          },
        );
        parsed = parseSharePageDetail(html);
        if (parsed.url != null || parsed.filterReason != null) break;
      } catch (_) {
        // 尝试下一个分享域名
      }
    }
    if (parsed.url == null || parsed.title == null) {
      if (parsed.filterReason != null) {
        throw FormatException(
          '该抖音作品无法公开播放（已设为仅作者可见、审核中或已下架：${parsed.filterReason}）',
        );
      }
      throw const FormatException(
        '抖音分享页未返回公开视频流（可能为私密/图文作品或触发风控，桌面端将自动尝试 yt-dlp 兜底）',
      );
    }

    // 跟随无水印直链重定向到真实 CDN 地址（libmpv 直播更稳）
    final realStreamUrl = await _followMobileRedirect(parsed.url!);
    return ResolvedMedia(
      url: realStreamUrl,
      title: parsed.title!,
      httpHeaders: const {
        'User-Agent': _mobileUa,
        'Referer': 'https://www.douyin.com/',
      },
    );
  }

  Future<String> _followMobileRedirect(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    var current = Uri.parse(url);
    try {
      for (var hop = 0; hop < 6; hop++) {
        final req =
            await client.getUrl(current).timeout(const Duration(seconds: 8));
        req.headers.set('User-Agent', _mobileUa);
        req.headers.set('Referer', 'https://www.douyin.com/');
        req.headers.set('Range', 'bytes=0-0');
        req.followRedirects = false;
        final resp = await req.close().timeout(const Duration(seconds: 8));
        final loc = resp.headers.value(HttpHeaders.locationHeader)?.trim();
        if (resp.isRedirect && loc != null && loc.isNotEmpty) {
          await resp
              .drain<void>()
              .timeout(const Duration(seconds: 2), onTimeout: () {});
          current = current.resolve(loc);
          continue;
        }
        // 若最终跳点被 CDN 拒绝（403/404），退回原 play 地址交由 libmpv 自主追跳
        if (resp.statusCode >= 400) return url;
        return current.toString();
      }
      return current.toString();
    } catch (_) {
      return url;
    } finally {
      client.close(force: true);
    }
  }
}
