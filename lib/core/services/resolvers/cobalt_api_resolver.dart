import 'video_source_resolver.dart';

/// 开源 Cobalt 远程解析网关插件（兼容 imputnet/cobalt v10/v11 JSON API）
/// 支持 Win / macOS / iOS / Android 全端，解决移动端沙盒限制并实现解析规则热更新
class CobaltApiResolver implements VideoSourceResolver {
  const CobaltApiResolver({
    required this.apiUrl,
    this.apiKey,
  });

  final String apiUrl;
  final String? apiKey;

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
      body: {
        'url': rawUrl.trim(),
        'videoQuality': '1080',
        'filenameStyle': 'basic',
      },
      timeout: const Duration(seconds: 20),
    );

    return parseResponse(json, fallbackTitle: rawUrl.trim());
  }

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
      throw FormatException('Cobalt 返回错误：$code');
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
        return (ok: true, message: '连接成功 · Cobalt v$version');
      }
      return (ok: true, message: '连接成功（服务在线）');
    } catch (e) {
      return (ok: false, message: '连接失败：$e');
    }
  }
}
