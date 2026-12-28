import 'dart:convert';
import 'dart:io';

import '../models/iptv_channel.dart';
import 'resolvers/video_source_resolver.dart';

/// 纯 Dart IPTV 播放列表解析器：同时兼容标准 #EXTM3U 格式与常见 TXT（频道名,URL）格式
abstract final class M3uParser {
  static final RegExp _groupRegex = RegExp(
    r'group-title="([^"]*)"',
    caseSensitive: false,
  );
  static final RegExp _logoRegex = RegExp(
    r'tvg-logo="([^"]*)"',
    caseSensitive: false,
  );
  static final RegExp _tvgNameRegex = RegExp(
    r'tvg-name="([^"]*)"',
    caseSensitive: false,
  );

  /// 从本地文件或网络 URL 读取并解析频道列表
  static Future<List<IptvChannel>> loadFromUri(
    String uri, {
    required bool isLocalFile,
  }) async {
    final content = isLocalFile
        ? await File(uri).readAsString()
        : await ResolverHttpHelper.getText(
            uri,
            timeout: const Duration(seconds: 20),
          );
    return parse(content);
  }

  /// 解析 M3U / M3U8 或 TXT 文本内容为频道列表
  static List<IptvChannel> parse(String rawContent) {
    final cleaned = rawContent.startsWith('\uFEFF')
        ? rawContent.substring(1)
        : rawContent;
    final lines = const LineSplitter().convert(cleaned);

    final isM3u = lines.any(
      (line) =>
          line.trimLeft().startsWith('#EXTM3U') ||
          line.trimLeft().startsWith('#EXTINF'),
    );

    return isM3u ? _parseM3uLines(lines) : _parseTxtLines(lines);
  }

  static List<IptvChannel> _parseM3uLines(List<String> lines) {
    final channels = <IptvChannel>[];
    String? pendingName;
    String pendingGroup = '默认分组';
    String? pendingLogo;
    final pendingHeaders = <String, String>{};

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTINF:')) {
        pendingGroup = _groupRegex.firstMatch(line)?.group(1)?.trim() ?? '';
        if (pendingGroup.isEmpty) pendingGroup = '默认分组';
        pendingLogo = _logoRegex.firstMatch(line)?.group(1)?.trim();

        final commaIdx = line.lastIndexOf(',');
        final trailingName =
            commaIdx >= 0 ? line.substring(commaIdx + 1).trim() : '';
        pendingName = trailingName.isNotEmpty
            ? trailingName
            : (_tvgNameRegex.firstMatch(line)?.group(1)?.trim() ?? '未命名频道');
        continue;
      }

      if (line.startsWith('#EXTVLCOPT:')) {
        final opt = line.substring('#EXTVLCOPT:'.length).trim();
        final lower = opt.toLowerCase();
        if (lower.startsWith('http-user-agent=')) {
          pendingHeaders['User-Agent'] = opt.substring('http-user-agent='.length);
        } else if (lower.startsWith('http-referrer=')) {
          pendingHeaders['Referer'] = opt.substring('http-referrer='.length);
        }
        continue;
      }

      if (line.startsWith('#')) continue;

      if (_looksLikeStreamUrl(line)) {
        channels.add(
          IptvChannel(
            name: (pendingName != null && pendingName.isNotEmpty)
                ? pendingName
                : _fallbackChannelName(line, channels.length + 1),
            url: line,
            group: pendingGroup,
            logoUrl:
                (pendingLogo != null && pendingLogo.isNotEmpty) ? pendingLogo : null,
            httpHeaders: pendingHeaders.isEmpty
                ? const {}
                : Map<String, String>.unmodifiable(pendingHeaders),
          ),
        );
        pendingName = null;
        pendingGroup = '默认分组';
        pendingLogo = null;
        pendingHeaders.clear();
      }
    }

    return List<IptvChannel>.unmodifiable(channels);
  }

  /// 兼容中文 IPTV 常用的 TXT 格式（如：`央视频道,#genre#` + `CCTV-1,http://...`）
  static List<IptvChannel> _parseTxtLines(List<String> lines) {
    final channels = <IptvChannel>[];
    var currentGroup = '默认分组';

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final commaIdx = line.indexOf(',');
      if (commaIdx <= 0) continue;

      final left = line.substring(0, commaIdx).trim();
      final right = line.substring(commaIdx + 1).trim();
      if (right.toLowerCase().contains('#genre#')) {
        if (left.isNotEmpty) currentGroup = left;
        continue;
      }

      if (_looksLikeStreamUrl(right)) {
        channels.add(
          IptvChannel(
            name: left.isNotEmpty ? left : _fallbackChannelName(right, channels.length + 1),
            url: right,
            group: currentGroup,
          ),
        );
      }
    }

    return List<IptvChannel>.unmodifiable(channels);
  }

  static bool _looksLikeStreamUrl(String value) {
    final lower = value.toLowerCase();
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('rtsp://') ||
        lower.startsWith('rtmp://') ||
        lower.startsWith('rtp://') ||
        lower.startsWith('udp://');
  }

  static String _fallbackChannelName(String url, int index) {
    final seg = Uri.tryParse(url)?.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    return (seg != null && seg.isNotEmpty) ? seg : '频道 $index';
  }
}
