import '../../models/video_quality.dart';
import 'video_source_resolver.dart';

/// 开源 Cobalt 远程解析网关插件（兼容 imputnet/cobalt v10/v11 JSON API）
/// 支持 Win / macOS / iOS / Android 全端，解决移动端沙盒限制并实现解析规则热更新
class CobaltApiResolver implements VideoSourceResolver {
  const CobaltApiResolver({
    required this.apiUrl,
    this.apiKey,
    this.videoQuality = VideoQualityPreference.max,
  });

  final String apiUrl;
  final String? apiKey;
  /// 视频清晰度上限（默认 max = 请求站点最高可用画质）
  final VideoQualityPreference videoQuality;

  bool get isConfigured => apiUrl.trim().isNotEmpty;

  String get _normalizedEndpoint {
    final trimmed = apiUrl.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  @override
  String get name => 'Cobalt';

  @override
  bool canResolve(String url) {
    if (!isConfigured) return false;
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    return !ResolverHttpHelper.isDirectMediaUrl(uri);
  }

  @override
  String? summarize(String url) => null;

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    if (!isConfigured) {
      throw const FormatException('未配置 Cobalt 远程解析服务地址');
    }
    final headers = <String, String>{
      if (apiKey != null && apiKey!.trim().isNotEmpty)
        'Authorization': 'Api-Key ${apiKey!.trim()}',
    };

    final json = await ResolverHttpHelper.postJson(
      '$_normalizedEndpoint/',
      headers: headers,
      body: buildRequestBody(rawUrl),
      timeout: const Duration(seconds: 30),
    );

    return parseResponse(json, fallbackTitle: rawUrl.trim());
  }

  /// 构造 Cobalt POST 请求体（纯函数便于单测）
  Map<String, dynamic> buildRequestBody(String rawUrl) => {
        'url': rawUrl.trim(),
        'videoQuality': videoQuality.cobaltValue,
        'filenameStyle': 'basic',
      };

  /// 解析 Cobalt JSON 响应（兼容 tunnel / redirect / picker / error，纯函数便于单元测试）
  static ResolvedMedia parseResponse(
    Map<String, dynamic> json, {
    required String fallbackTitle,
  }) {
    final status = (json['status'] as String?)?.toLowerCase();
    if (status == 'error') {
      final errObj = json['error'];
      final code = errObj is Map<String, dynamic>
          ? (errObj['code'] as String? ?? '未知错误')
          : '未知错误';
      throw FormatException(describeErrorCode(code));
    }

    if (status == 'tunnel' || status == 'redirect' || status == 'stream') {
      final url = (json['url'] as String?)?.trim();
      if (url != null && url.isNotEmpty) {
        final filename = (json['filename'] as String?)?.trim();
        return ResolvedMedia(
          url: url,
          title: (filename != null && filename.isNotEmpty)
              ? filename
              : fallbackTitle,
          httpHeaders: const {
            'User-Agent': ResolverHttpHelper.defaultUserAgent,
          },
        );
      }
    }

    if (status == 'local-processing') {
      final tunnels = json['tunnel'];
      if (tunnels is List && tunnels.isNotEmpty && tunnels.first is String) {
        final url = (tunnels.first as String).trim();
        if (url.isNotEmpty) {
          final output = json['output'];
          final filename = output is Map<String, dynamic>
              ? (output['filename'] as String?)?.trim()
              : null;
          return ResolvedMedia(
            url: url,
            title: (filename != null && filename.isNotEmpty)
                ? filename
                : fallbackTitle,
            httpHeaders: const {
              'User-Agent': ResolverHttpHelper.defaultUserAgent,
            },
          );
        }
      }
    }

    if (status == 'picker') {
      final picker = json['picker'];
      if (picker is List) {
        for (final item in picker) {
          if (item is! Map<String, dynamic>) continue;
          final type = (item['type'] as String?)?.toLowerCase();
          final url = (item['url'] as String?)?.trim();
          if (url != null &&
              url.isNotEmpty &&
              (type == 'video' || type == 'gif' || type == null)) {
            return ResolvedMedia(
              url: url,
              title: fallbackTitle,
              httpHeaders: const {
                'User-Agent': ResolverHttpHelper.defaultUserAgent,
              },
            );
          }
        }
      }
    }

    throw FormatException('Cobalt 未返回可播放视频流（status: ${status ?? 'unknown'}）');
  }

  /// 将 Cobalt 机器错误码翻译为可读中文提示（保留原始错误码便于排查）
  static String describeErrorCode(String code) {
    final lower = code.toLowerCase();
    String? mapped;
    if (lower.contains('auth')) {
      mapped = 'Cobalt API Key 缺失或无效：请在设置中填写服务端 Api-Key';
    } else if (lower.contains('fetch.empty')) {
      mapped = 'Cobalt 未获取到视频流（该站点可能需要登录 Cookie 或触发了站点风控）';
    } else if (lower.contains('link.unsupported')) {
      mapped = '该站点不受 Cobalt 支持';
    } else if (lower.contains('link.invalid')) {
      mapped = '链接无效或不受支持';
    } else if (lower.contains('rate') || lower.contains('limit')) {
      mapped = 'Cobalt 请求过于频繁（限流），请稍后再试';
    } else if (lower.contains('timeout')) {
      mapped = 'Cobalt 上游站点请求超时';
    } else if (lower.contains('unavailable')) {
      mapped = '视频在当前地区不可用';
    } else if (lower.contains('content.video')) {
      mapped = '视频无法获取（可能已删除、私密或地区受限）';
    }
    return mapped != null ? '$mapped（$code）' : 'Cobalt 返回错误：$code';
  }

  /// 测试远程 Cobalt 实例连通性，返回服务版本或报错信息
  static Future<({bool ok, String message})> testConnection({
    required String apiUrl,
    String? apiKey,
  }) async {
    final trimmed = apiUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (trimmed.isEmpty ||
        uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return (ok: false, message: '请输入有效的 http:// 或 https:// 地址');
    }
    final endpoint = trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
    try {
      final info = await ResolverHttpHelper.getJson(
        '$endpoint/',
        headers: {
          'Accept': 'application/json',
          if (apiKey != null && apiKey.trim().isNotEmpty)
            'Authorization': 'Api-Key ${apiKey.trim()}',
        },
      );
      final cobalt = info['cobalt'];
      if (cobalt is Map<String, dynamic>) {
        final version = cobalt['version'] as String? ?? 'unknown';
        final turnstile = (cobalt['turnstileSitekey'] as String?)?.trim();
        final note = (turnstile != null && turnstile.isNotEmpty)
            ? '（实例启用了 Turnstile 人机验证，App 直连会被拒绝）'
            : '';
        return (ok: true, message: '连接成功 · Cobalt v$version$note');
      }
      return (ok: true, message: '连接成功（服务在线）');
    } catch (e) {
      return (ok: false, message: '连接失败：$e');
    }
  }
}
