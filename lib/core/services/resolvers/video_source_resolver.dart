import 'dart:convert';
import 'dart:io';

import '../../models/media_quality_option.dart';

export '../../models/media_quality_option.dart'
    show MediaQualityOption, formatQualityLabel;

/// 解析后的真实可播放视频流信息（支持 DASH 音画分离外挂音轨与多清晰度档位列表）
class ResolvedMedia {
  const ResolvedMedia({
    required this.url,
    required this.title,
    this.httpHeaders = const {},
    this.isLive = false,
    this.audioUrl,
    this.qualities = const [],
    this.activeQualityLabel,
    this.resolverName,
  });

  final String url;
  final String title;
  final Map<String, String> httpHeaders;
  final bool isLive;

  /// 可选独立音轨（YouTube / B站 DASH 音画分离时由 libmpv 原生挂载同步播放）
  final String? audioUrl;

  /// 当前视频可用的全部清晰度档位（供播放器右下角一键切换）
  final List<MediaQualityOption> qualities;

  /// 当前默认选中的清晰度标签（如 `1080p` / `原画`）
  final String? activeQualityLabel;

  /// 实际命中此次解析的引擎名（供阶段 C 起播失败时跳过该引擎自动降级）
  final String? resolverName;

  ResolvedMedia withResolverName(String name) => ResolvedMedia(
        url: url,
        title: title,
        httpHeaders: httpHeaders,
        isLive: isLive,
        audioUrl: audioUrl,
        qualities: qualities,
        activeQualityLabel: activeQualityLabel,
        resolverName: name,
      );
}

/// 标准网页视频解析插件接口（新增平台如 YouTube / Cobalt / Jellyfin 只需实现此接口并注册）
abstract interface class VideoSourceResolver {
  String get name;

  /// 判断此解析器是否支持目标链接
  bool canResolve(String url);

  /// 为剪贴板横幅生成简短展示标签；不支持时返回 null
  String? summarize(String url);

  /// 将网页链接解析为真实可播流地址与请求头
  Future<ResolvedMedia> resolve(String url);
}

/// 支持按清晰度标识（如斗鱼 rate / B站直播 qn / Cobalt videoQuality）按需重新解析的解析器接口
abstract interface class QualitySwitchableResolver
    implements VideoSourceResolver {
  Future<ResolvedMedia> resolveWithQuality(String url, String qualityKey);
}

/// 解析器共用的轻量 HTTP 工具（避免各解析器重复编写 HttpClient / 超时逻辑）
abstract final class ResolverHttpHelper {
  static const String defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// 规范化用户输入的代理地址：缺省协议时补全 http://；非法输入返回 null
  /// 支持 http / https / socks4 / socks4a / socks5 / socks5h（libmpv 仅能使用 http 代理）
  static String? normalizeProxy(String? raw) {
    var value = raw?.trim() ?? '';
    if (value.isEmpty) return null;
    if (!value.contains('://')) value = 'http://$value';
    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty) return null;
    const allowed = {'http', 'https', 'socks4', 'socks4a', 'socks5', 'socks5h'};
    if (!allowed.contains(uri.scheme.toLowerCase())) return null;
    return value.endsWith('/') ? value.substring(0, value.length - 1) : value;
  }

  /// 判断代理是否可被 libmpv / FFmpeg 使用（仅支持 HTTP CONNECT 代理）
  static bool isHttpProxy(String? proxy) =>
      Uri.tryParse(proxy ?? '')?.scheme.toLowerCase() == 'http';

  /// 判断链接是否已是可直接播放的直链、局域网/私网流或非 HTTP 协议流（供通用兜底解析器跳过）
  static bool isDirectMediaUrl(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return true;
    if (isPrivateOrLocalHost(uri.host)) return true;

    final lowerPath = uri.path.toLowerCase();
    const directExts = <String>[
      '.mp4',
      '.mkv',
      '.m3u8',
      '.mov',
      '.webm',
      '.flv',
      '.ts',
      '.avi',
      '.m4v',
      '.mpd',
    ];
    if (directExts.any(lowerPath.endsWith)) return true;
    return lowerPath.endsWith('/stream') ||
        lowerPath.contains('/stream/') ||
        lowerPath.contains('/api/adult/') ||
        lowerPath.contains('/api/jf/') ||
        lowerPath.contains('/jellyfin/') ||
        lowerPath.contains('/emby/');
  }

  /// 轻量 HEAD 嗅探：判断无后缀公网链接是否直接返回音视频 / HLS / DASH 媒体流，避免被 Cobalt / yt-dlp 误拦截
  static Future<bool> probeDirectMediaContentType(
    String rawUrl, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.headUrl(uri).timeout(timeout);
      req.headers.set('User-Agent', defaultUserAgent);
      req.followRedirects = true;
      req.maxRedirects = 3;
      final resp = await req.close().timeout(timeout);
      await resp.drain<void>();
      if (resp.statusCode < 200 || resp.statusCode >= 300) return false;
      final mime = (resp.headers.contentType?.mimeType ?? '').toLowerCase();
      return mime.startsWith('video/') ||
          mime.startsWith('audio/') ||
          mime == 'application/vnd.apple.mpegurl' ||
          mime == 'application/x-mpegurl' ||
          mime == 'application/dash+xml';
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 判断主机名是否属于局域网、回环地址或本地域名（防止 yt-dlp / Cobalt 误拦截家庭 NAS / IPTV 代理流）
  static bool isPrivateOrLocalHost(String rawHost) {
    final host = rawHost.trim().toLowerCase();
    if (host.isEmpty) return true;
    if (host == 'localhost' ||
        host == '::1' ||
        host.endsWith('.local') ||
        host.endsWith('.lan')) {
      return true;
    }
    final ip = InternetAddress.tryParse(host);
    if (ip == null) return false;
    if (ip.isLoopback || ip.isLinkLocal) return true;
    if (ip.type == InternetAddressType.IPv4) {
      final b = ip.rawAddress;
      if (b[0] == 10) return true;
      if (b[0] == 127) return true;
      if (b[0] == 192 && b[1] == 168) return true;
      if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
    }
    return false;
  }

  static Future<String> followRedirect(String url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', defaultUserAgent);
      request.followRedirects = true;
      request.maxRedirects = 5;
      final response = await request.close().timeout(
            const Duration(seconds: 10),
          );
      await response.drain<void>();
      if (response.redirects.isNotEmpty) {
        return response.redirects.last.location.toString();
      }
      return url;
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>> getJson(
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
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        throw const FormatException(
          '上游接口返回非 JSON 内容（可能受网络代理、地区限制或风控拦截）',
        );
      }
      throw const FormatException('返回内容不是有效 JSON 对象');
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> getText(
    String url, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', defaultUserAgent);
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'HTTP ${response.statusCode}',
          uri: Uri.parse(url),
        );
      }
      return body;
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>> postJson(
    String url, {
    required Map<String, dynamic> body,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(Uri.parse(url));
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');
      request.headers.set('User-Agent', defaultUserAgent);
      headers.forEach(request.headers.set);
      request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'HTTP ${response.statusCode}: ${text.length > 120 ? text.substring(0, 120) : text}',
          uri: Uri.parse(url),
        );
      }
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        throw const FormatException(
          '上游接口返回非 JSON 内容（可能受网络代理、地区限制或风控拦截）',
        );
      }
      throw const FormatException('返回内容不是有效 JSON 对象');
    } finally {
      client.close(force: true);
    }
  }

  /// 对网络瞬断（HttpException / SocketException）自动重试一次（不重试超时，避免死代理翻倍卡顿）
  static Future<T> retryTransient<T>(
    Future<T> Function() action, {
    Duration delay = const Duration(milliseconds: 250),
  }) async {
    try {
      return await action();
    } catch (e) {
      if (e is HttpException || e is SocketException) {
        await Future<void>.delayed(delay);
        return action();
      }
      rethrow;
    }
  }
}
