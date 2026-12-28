import 'dart:convert';
import 'dart:io';

import '../../models/video_quality.dart';
import '../system_proxy_service.dart';
import 'video_source_resolver.dart';

/// TikTok 全端直出解析器（Win / iOS / Android 零配置通用，无需浏览器 TLS 伪装）：
/// 通过 TikWM 公开接口获取 `tiktokcdn-us.com` 无水印高清/标清 MP4 直链，
/// 规避 `v16-webapp-prime.tiktok.com` 的 HTTP 403 与远程 Cobalt 节点的 TikTok 限流。
class TikTokResolver implements VideoSourceResolver {
  const TikTokResolver({
    this.proxy,
    this.followSystemProxy = true,
    this.videoQuality = VideoQualityPreference.max,
  });

  final String? proxy;
  final bool followSystemProxy;
  final VideoQualityPreference videoQuality;

  static const Set<String> _hosts = {
    'tiktok.com',
    'vm.tiktok.com',
    'vt.tiktok.com',
  };

  @override
  String get name => 'TikTok';

  @override
  bool canResolve(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return _hosts.any((d) => host == d || host.endsWith('.$d'));
  }

  @override
  String? summarize(String url) {
    if (!canResolve(url)) return null;
    final match = RegExp(r'/video/(\d+)').firstMatch(url);
    return match != null ? 'TikTok · ${match.group(1)}' : 'TikTok 视频';
  }

  /// 解析 TikWM JSON 响应为多清晰度直链（纯函数，便于单元测试）
  static ResolvedMedia parseApiResponse(
    Map<String, dynamic> json, {
    required String fallbackTitle,
    VideoQualityPreference videoQuality = VideoQualityPreference.max,
  }) {
    if (json['code'] != 0 || json['data'] is! Map<String, dynamic>) {
      final msg = (json['msg'] as String?)?.trim() ?? '接口未返回视频数据';
      throw FormatException('TikTok 解析失败：$msg');
    }
    final data = json['data'] as Map<String, dynamic>;
    final hdPlay = (data['hdplay'] as String?)?.trim() ?? '';
    final sdPlay = (data['play'] as String?)?.trim() ?? '';
    final qualities = <MediaQualityOption>[
      if (hdPlay.isNotEmpty)
        MediaQualityOption(label: '高清', height: 1080, videoUrl: hdPlay),
      if (sdPlay.isNotEmpty && sdPlay != hdPlay)
        MediaQualityOption(label: '标清', height: 720, videoUrl: sdPlay),
    ];
    if (qualities.isEmpty) {
      throw const FormatException('TikTok 未返回可播放视频流（可能为图文帖或私密视频）');
    }
    final cap = videoQuality.maxHeight;
    final selected = (cap != null && cap < 1080 && qualities.length > 1)
        ? qualities.last
        : qualities.first;

    final rawTitle = (data['title'] as String?)?.trim() ?? '';
    final author = data['author'] is Map<String, dynamic>
        ? ((data['author'] as Map<String, dynamic>)['nickname'] as String?)
                ?.trim() ??
            ''
        : '';
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (author.isNotEmpty ? 'TikTok · $author' : fallbackTitle);

    return ResolvedMedia(
      url: selected.videoUrl!,
      title: title,
      httpHeaders: const {'User-Agent': ResolverHttpHelper.defaultUserAgent},
      qualities: List.unmodifiable(qualities),
      activeQualityLabel: selected.label,
    );
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final target = rawUrl.trim();
    final apiUri = Uri.https('www.tikwm.com', '/api/', {
      'url': target,
      'hd': '1',
    });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final effectiveProxy = await SystemProxyService.resolveEffective(
      manualProxy: proxy,
      followSystem: followSystemProxy,
    );
    if (effectiveProxy != null && ResolverHttpHelper.isHttpProxy(effectiveProxy)) {
      final p = Uri.parse(effectiveProxy);
      client.findProxy = (_) => 'PROXY ${p.host}:${p.port}';
    }
    try {
      final req = await client.getUrl(apiUri);
      req.headers.set('User-Agent', ResolverHttpHelper.defaultUserAgent);
      req.headers.set('Accept', 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 15));
      final body = await utf8.decoder.bind(resp).join();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw FormatException('TikTok 解析接口 HTTP ${resp.statusCode}');
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('TikTok 解析接口返回格式异常');
      }
      return parseApiResponse(
        decoded,
        fallbackTitle: target,
        videoQuality: videoQuality,
      );
    } finally {
      client.close(force: true);
    }
  }
}
