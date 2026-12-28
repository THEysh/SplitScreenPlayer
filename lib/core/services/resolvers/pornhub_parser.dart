import 'dart:convert';

import '../../models/media_quality_option.dart';
import '../../models/video_quality.dart';

/// Pornhub 页面 HTML / mediaDefinitions / Cookie 纯解析工具（无网络 I/O，便于单测）
abstract final class PornhubParser {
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

  static String? extractViewKey(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    final vk = uri.queryParameters['viewkey']?.trim();
    if (vk != null && vk.isNotEmpty) return vk;
    return _embedPathPattern.firstMatch(uri.path)?.group(1);
  }

  /// 提取 flashvars 里的 mediaDefinitions 列表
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
    final sorted = [...candidates]..sort((a, b) => a.$1.compareTo(b.$1));
    return sorted.first.$2;
  }

  /// 从 get_media 返回的 MP4 列表里按上限选最高可用
  static String? pickBestMp4Url(
    List<dynamic> items,
    VideoQualityPreference pref,
  ) =>
      extractMp4Qualities(items, pref).selected?.videoUrl;

  /// 从 get_media 返回的 MP4 列表提取全部清晰度档位（降序去重）并选出默认项
  static ({
    List<MediaQualityOption> qualities,
    MediaQualityOption? selected,
  }) extractMp4Qualities(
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
    return _buildQualityList(candidates, pref);
  }

  /// 从页面 mediaDefinitions 的 HLS 项里按上限选最高可用（get_media 失败时兜底）
  static String? pickBestHlsUrl(
    List<Map<String, dynamic>> defs,
    VideoQualityPreference pref,
  ) =>
      extractHlsQualities(defs, pref).selected?.videoUrl;

  /// 从页面 mediaDefinitions 的 HLS 项提取全部清晰度档位并选出默认项
  static ({
    List<MediaQualityOption> qualities,
    MediaQualityOption? selected,
  }) extractHlsQualities(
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
    return _buildQualityList(candidates, pref);
  }

  static ({
    List<MediaQualityOption> qualities,
    MediaQualityOption? selected,
  }) _buildQualityList(
    List<(int, String)> candidates,
    VideoQualityPreference pref,
  ) {
    if (candidates.isEmpty) return (qualities: const [], selected: null);
    final byHeight = <int, MediaQualityOption>{};
    for (final (h, url) in candidates) {
      byHeight.putIfAbsent(
        h,
        () => MediaQualityOption(
          label: h > 0 ? formatQualityLabel(h) : '默认',
          height: h,
          videoUrl: url,
        ),
      );
    }
    final heights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
    final qualities = [for (final h in heights) byHeight[h]!];
    final bestUrl = pickBestUrl(candidates, pref);
    final selected = qualities.firstWhere(
      (q) => q.videoUrl == bestUrl,
      orElse: () => qualities.first,
    );
    return (qualities: List.unmodifiable(qualities), selected: selected);
  }

  /// 取 og:title 或 `<title>` 作为视频标题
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
}
