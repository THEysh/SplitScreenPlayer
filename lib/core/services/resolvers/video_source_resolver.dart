import 'dart:convert';
import 'dart:io';

/// 解析后的真实可播放视频流信息
class ResolvedMedia {
  const ResolvedMedia({
    required this.url,
    required this.title,
    this.httpHeaders = const {},
    this.isLive = false,
  });

  final String url;
  final String title;
  final Map<String, String> httpHeaders;
  final bool isLive;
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

/// 解析器共用的轻量 HTTP 工具（避免各解析器重复编写 HttpClient / 超时逻辑）
abstract final class ResolverHttpHelper {
  static const String defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// 判断链接是否已是可直接播放的直链/私有流地址（供通用兜底解析器跳过）
  static bool isDirectMediaUrl(Uri uri) {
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
    return lowerPath.contains('/api/jf/') ||
        lowerPath.contains('/stream/') ||
        lowerPath.contains('/jellyfin/');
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
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      throw const FormatException('返回内容不是有效 JSON');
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
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
      throw const FormatException('返回内容不是有效 JSON');
    } finally {
      client.close(force: true);
    }
  }
}
