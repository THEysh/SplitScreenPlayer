import 'dart:convert';
import 'dart:io';

import '../platform_actions_service.dart';
import 'video_source_resolver.dart';

/// 桌面端开源 yt-dlp 外挂解析器（Win / macOS / Linux）：覆盖斗鱼/虎牙/Twitch/抖音/小红书/YouTube 等上千站点
class YtDlpResolver implements VideoSourceResolver {
  const YtDlpResolver({this.executablePath});

  final String? executablePath;

  String get _binary => resolveBinaryPath(customPath: executablePath);

  /// 解析 yt-dlp 可执行路径：优先自定义路径，其次自动探测 WinGet/Scoop/Chocolatey/Homebrew 常见安装目录，最后回退 PATH
  static String resolveBinaryPath({String? customPath}) {
    final trimmed = customPath?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;

    for (final candidate in _wellKnownBinaryPaths()) {
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
    return 'yt-dlp';
  }

  static List<String> _wellKnownBinaryPaths() {
    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA'];
      final userProfile = Platform.environment['USERPROFILE'];
      return [
        if (localAppData != null && localAppData.isNotEmpty)
          '$localAppData\\Microsoft\\WinGet\\Links\\yt-dlp.exe',
        if (userProfile != null && userProfile.isNotEmpty)
          '$userProfile\\scoop\\shims\\yt-dlp.exe',
        r'C:\ProgramData\chocolatey\bin\yt-dlp.exe',
      ];
    }
    if (Platform.isMacOS) {
      return const ['/opt/homebrew/bin/yt-dlp', '/usr/local/bin/yt-dlp'];
    }
    return const ['/usr/local/bin/yt-dlp', '/usr/bin/yt-dlp'];
  }

  @override
  String get name => 'yt-dlp';

  @override
  bool canResolve(String url) {
    if (!PlatformActionsService.isDesktop) return false;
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
    if (!PlatformActionsService.isDesktop) {
      throw UnsupportedError('移动端不支持直接调用本地 yt-dlp');
    }

    final bin = _binary;
    final ProcessResult result;
    try {
      result = await Process.run(
        bin,
        [
          '-J',
          '--no-playlist',
          '--no-warnings',
          '--socket-timeout',
          '15',
          '-f',
          'best[protocol^=http][vcodec!=none][acodec!=none]/best[vcodec!=none]/best',
          rawUrl.trim(),
        ],
        runInShell: Platform.isWindows && !File(bin).existsSync(),
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: systemEncoding,
      ).timeout(const Duration(seconds: 25));
    } on ProcessException {
      throw const FormatException(
        '本机未找到 yt-dlp，请先安装（winget install yt-dlp）或在设置中关闭/指定路径',
      );
    }

    if (result.exitCode != 0) {
      final err = (result.stderr as String? ?? '').trim();
      final lowerErr = err.toLowerCase();
      if (lowerErr.contains('is not recognized') ||
          lowerErr.contains('not found') ||
          err.contains('不是内部或外部命令')) {
        throw const FormatException(
          '本机未安装 yt-dlp（可运行 winget install yt-dlp 或配置 Cobalt 网关）',
        );
      }
      throw FormatException(
        err.isNotEmpty
            ? err.split('\n').last
            : 'yt-dlp 解析退出码 ${result.exitCode}',
      );
    }

    final stdout = (result.stdout as String? ?? '').trim();
    if (stdout.isEmpty) {
      throw const FormatException('yt-dlp 未返回有效结果');
    }

    final decoded = jsonDecode(stdout);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('yt-dlp 返回格式异常');
    }

    return parseInfoJson(decoded, fallbackTitle: rawUrl.trim());
  }

  /// 解析 yt-dlp `-J` 输出 JSON（独立纯函数，便于单元测试）
  static ResolvedMedia parseInfoJson(
    Map<String, dynamic> json, {
    required String fallbackTitle,
  }) {
    final title = (json['title'] as String?)?.trim();
    final extractor = ((json['extractor'] as String?) ?? '').toLowerCase();
    final isLive = (json['is_live'] as bool?) ??
        (extractor.contains(':live') || extractor.endsWith('live'));

    String? streamUrl = (json['url'] as String?)?.trim();
    Map<String, String> headers = _extractHeaders(json['http_headers']);

    if (streamUrl == null || streamUrl.isEmpty) {
      final requested = json['requested_formats'];
      if (requested is List && requested.isNotEmpty) {
        final first = requested.first;
        if (first is Map<String, dynamic>) {
          streamUrl = (first['url'] as String?)?.trim();
          final h = _extractHeaders(first['http_headers']);
          if (h.isNotEmpty) headers = h;
        }
      }
    }

    if (streamUrl == null || streamUrl.isEmpty) {
      final formats = json['formats'];
      if (formats is List) {
        for (final entry in formats.reversed) {
          if (entry is! Map<String, dynamic>) continue;
          final u = (entry['url'] as String?)?.trim();
          final vcodec = entry['vcodec'] as String?;
          if (u != null && u.isNotEmpty && vcodec != 'none') {
            streamUrl = u;
            final h = _extractHeaders(entry['http_headers']);
            if (h.isNotEmpty) headers = h;
            break;
          }
        }
      }
    }

    if (streamUrl == null || streamUrl.isEmpty) {
      throw const FormatException('yt-dlp 未提取到可播放直链');
    }

    return ResolvedMedia(
      url: streamUrl,
      title: (title != null && title.isNotEmpty) ? title : fallbackTitle,
      httpHeaders: headers,
      isLive: isLive,
    );
  }

  /// 检测本机是否安装 yt-dlp，返回版本号字符串；未安装返回 null
  static Future<String?> detectVersion({String? customPath}) async {
    if (!PlatformActionsService.isDesktop) return null;
    final bin = resolveBinaryPath(customPath: customPath);
    try {
      final result = await Process.run(
        bin,
        ['--version'],
        runInShell: Platform.isWindows && !File(bin).existsSync(),
      ).timeout(const Duration(seconds: 5));
      if (result.exitCode == 0) {
        final version = (result.stdout as String? ?? '').trim();
        return version.isNotEmpty ? version : '已安装';
      }
    } catch (_) {
      // 未安装或路径无效
    }
    return null;
  }

  static Map<String, String> _extractHeaders(Object? raw) {
    if (raw is! Map) return const {};
    final map = <String, String>{};
    for (final entry in raw.entries) {
      if (entry.key is String && entry.value is String) {
        map[entry.key as String] = entry.value as String;
      }
    }
    return map.isEmpty ? const {} : Map<String, String>.unmodifiable(map);
  }
}
