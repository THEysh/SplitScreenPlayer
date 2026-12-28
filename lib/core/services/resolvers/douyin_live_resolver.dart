import 'dart:convert';
import 'dart:io';

import '../../models/video_quality.dart';
import '../cookie_store.dart';
import 'video_source_resolver.dart';

/// 抖音直播间纯 Dart 解析器（Win / iOS / Android 全端原生可用，国内本机直连不绕远程服务器）。
///
/// 通过携带 `__ac_nonce` 访问 `https://live.douyin.com/<web_rid>` SSR 页面，
/// 直接提取页面内嵌的 `flv_pull_url` / `hls_pull_url` 与直播间标题。
class DouyinLiveResolver implements VideoSourceResolver {
  const DouyinLiveResolver({
    this.cookies,
    this.videoQuality = VideoQualityPreference.max,
  });

  final CookieStore? cookies;
  final VideoQualityPreference videoQuality;

  static final RegExp _roomRegex = RegExp(
    r'^https?://live\.douyin\.com/(\d{4,18})(?:[/?#]|$)',
    caseSensitive: false,
  );
  static final RegExp _titleRegex = RegExp(
    r'<title>(.*?)</title>',
    dotAll: true,
    caseSensitive: false,
  );
  static final RegExp _streamUrlRegex = RegExp(
    r'https?://pull-[^"\\\s]+?\.(?:flv|m3u8)[^"\\\s]*',
    caseSensitive: false,
  );

  @override
  String get name => 'DouyinLive';

  String? extractRoomId(String url) =>
      _roomRegex.firstMatch(url.trim())?.group(1);

  @override
  bool canResolve(String url) => extractRoomId(url) != null;

  @override
  String? summarize(String url) {
    final id = extractRoomId(url);
    return id != null ? '抖音直播 · #$id' : null;
  }

  /// 从 live.douyin.com SSR HTML 中提取最佳直播流、标题与全部清晰度档位（纯函数，便于离线单测）
  static ({
    String url,
    String title,
    List<MediaQualityOption> qualities,
    String? activeLabel,
  })? parseRoomHtml(
    String html, {
    required String roomId,
    VideoQualityPreference videoQuality = VideoQualityPreference.max,
  }) {
    // 还原转义斜杠与 \u0026
    final normalized = html
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u0026', '&')
        .replaceAll(r'\u002F', '/');

    final matches = _streamUrlRegex
        .allMatches(normalized)
        .map((m) => m.group(0)!)
        .toSet()
        .toList();
    if (matches.isEmpty) return null;

    final qualities = _extractQualities(matches);
    final bestUrl = _pickBestStream(matches, videoQuality);
    final activeLabel = qualities
            .where((q) => q.videoUrl == bestUrl)
            .map((q) => q.label)
            .firstOrNull ??
        qualities.firstOrNull?.label;
    final rawTitle = _titleRegex.firstMatch(html)?.group(1)?.trim() ?? '';
    final cleanTitle = rawTitle
        .replaceAll(RegExp(r'\s*-\s*抖音直播.*$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final title = cleanTitle.isNotEmpty ? '[直播] $cleanTitle' : '[直播] 抖音直播 #$roomId';
    return (
      url: bestUrl,
      title: title,
      qualities: qualities,
      activeLabel: activeLabel,
    );
  }

  static const List<({String token, String label, int height})> _qualityTiers = [
    (token: '_or4.', label: '原画', height: 1080),
    (token: '_uhd.', label: '蓝光', height: 1080),
    (token: '_hd.', label: '超清', height: 720),
    (token: '_sd.', label: '高清', height: 540),
    (token: '_md.', label: '标清', height: 480),
    (token: '_ld.', label: '流畅', height: 360),
  ];

  static List<MediaQualityOption> _extractQualities(List<String> urls) {
    final result = <MediaQualityOption>[];
    for (final tier in _qualityTiers) {
      String? flv;
      String? hls;
      for (final u in urls) {
        final lower = u.toLowerCase();
        if (!lower.contains(tier.token)) continue;
        if (lower.contains('.flv')) flv ??= u;
        if (lower.contains('.m3u8')) hls ??= u;
      }
      final picked = flv ?? hls;
      if (picked != null) {
        result.add(MediaQualityOption(
          label: tier.label,
          height: tier.height,
          videoUrl: picked,
        ));
      }
    }
    return List.unmodifiable(result);
  }

  static String _pickBestStream(
    List<String> urls,
    VideoQualityPreference pref,
  ) {
    // 按全局清晰度上限筛选倾向：不限/≥1080 优先原画，≤720 优先 hd/sd，≤480 优先 ld/sd
    final cap = pref.maxHeight;
    final preferredTokens = (cap == null || cap >= 1080)
        ? const ['_or4.', '_uhd.', '_hd.', '.m3u8', '.flv']
        : (cap >= 720
            ? const ['_hd.', '_sd.', '_md.', '.m3u8', '.flv']
            : const ['_ld.', '_sd.', '_md.', '.m3u8', '.flv']);
    for (final token in preferredTokens) {
      for (final u in urls) {
        if (u.toLowerCase().contains(token)) return u;
      }
    }
    return urls.first;
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final roomId = extractRoomId(rawUrl);
    if (roomId == null) {
      throw const FormatException('未能识别抖音直播间号（格式：https://live.douyin.com/<房间号>）');
    }

    final pageUrl = 'https://live.douyin.com/$roomId';
    final userCookie = cookies?.headerForUrl(pageUrl) ??
        cookies?.headerForUrl('https://www.douyin.com/');
    final cookieHeader = _mergeNonceCookie(userCookie);

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(pageUrl));
      req.headers.set('User-Agent', ResolverHttpHelper.defaultUserAgent);
      req.headers.set('Referer', 'https://live.douyin.com/');
      req.headers.set('Accept-Language', 'zh-CN,zh;q=0.9');
      req.headers.set('Cookie', cookieHeader);
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final body = await utf8.decoder.bind(resp).join();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw FormatException('抖音直播间请求失败（HTTP ${resp.statusCode}）');
      }

      final parsed = parseRoomHtml(
        body,
        roomId: roomId,
        videoQuality: videoQuality,
      );
      if (parsed == null) {
        throw FormatException('抖音直播间 #$roomId 当前未开播或未返回公开直播流');
      }

      return ResolvedMedia(
        url: parsed.url,
        title: parsed.title,
        httpHeaders: const {
          'User-Agent': ResolverHttpHelper.defaultUserAgent,
          'Referer': 'https://live.douyin.com/',
        },
        isLive: true,
        qualities: parsed.qualities,
        activeQualityLabel: parsed.activeLabel,
      );
    } finally {
      client.close(force: true);
    }
  }

  static String _mergeNonceCookie(String? existing) {
    const nonce = '__ac_nonce=065432109876543210987';
    if (existing == null || existing.trim().isEmpty) return nonce;
    if (existing.contains('__ac_nonce=')) return existing;
    return '$nonce; $existing';
  }
}
