import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../models/video_quality.dart';
import '../platform_actions_service.dart';
import '../system_proxy_service.dart';
import 'video_source_resolver.dart';
import 'yt_dlp_quality_parser.dart';

/// 桌面端开源 yt-dlp 外挂解析器（Win / macOS / Linux）：支持 DASH 音画分离真高清与全档位切换
class YtDlpResolver implements VideoSourceResolver {
  const YtDlpResolver({
    this.executablePath,
    this.proxy,
    this.followSystemProxy = true,
    this.cookies,
    this.videoQuality = VideoQualityPreference.max,
  });

  final String? executablePath;

  /// 可选手动代理（http:// 或 socks5:// 等），对应 yt-dlp `--proxy`
  final String? proxy;

  /// 未手动指定代理时，是否显式传入自动探测到的系统代理
  final bool followSystemProxy;

  /// 可选 Cookies 来源：cookies.txt 路径 → `--cookies`；浏览器名 → `--cookies-from-browser`
  final String? cookies;

  /// 全局清晰度上限偏好
  final VideoQualityPreference videoQuality;

  static const Duration resolveTimeout = Duration(seconds: 45);

  /// 常见浏览器名（`--cookies-from-browser` 支持的取值，可附带 `:Profile` 后缀）
  static const Set<String> _knownBrowsers = {
    'brave',
    'chrome',
    'chromium',
    'edge',
    'firefox',
    'opera',
    'safari',
    'vivaldi',
    'whale',
  };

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
    final url = await _resolveBilibiliSeasonIfNeeded(rawUrl.trim());
    final effectiveProxy = await SystemProxyService.resolveEffective(
      manualProxy: proxy,
      followSystem: followSystemProxy,
    );
    final ProcessResult result;
    try {
      result = await Process.run(
        bin,
        buildArguments(url, proxy: effectiveProxy, cookies: cookies),
        runInShell: Platform.isWindows && !File(bin).existsSync(),
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: systemEncoding,
      ).timeout(resolveTimeout);
    } on ProcessException {
      throw const FormatException(
        '本机未找到 yt-dlp，请先安装（winget install yt-dlp）或在设置中关闭/指定路径',
      );
    } on TimeoutException {
      throw FormatException(
        'yt-dlp 解析超时（${resolveTimeout.inSeconds}s），请检查网络代理设置是否可访问目标站点',
      );
    }

    if (result.exitCode != 0) {
      final err = (result.stderr as String? ?? '').trim();
      final lowerErr = err.toLowerCase();
      if (lowerErr.contains('is not recognized') ||
          err.contains('不是内部或外部命令')) {
        throw const FormatException(
          '本机未安装 yt-dlp（可运行 winget install yt-dlp 或配置 Cobalt 网关）',
        );
      }
      throw FormatException(describeError(err, exitCode: result.exitCode));
    }

    final stdout = (result.stdout as String? ?? '').trim();
    if (stdout.isEmpty) {
      throw const FormatException('yt-dlp 未返回有效结果');
    }

    final decoded = jsonDecode(stdout);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('yt-dlp 返回格式异常');
    }

    final primary = parseInfoJson(
      decoded,
      fallbackTitle: url,
      sourceUrl: url,
      videoQuality: videoQuality,
      preferHls: false,
    );

    // YouTube 点播：优先 HTTPS DASH（长连接 3MB/s+）；做 1 字节快速探活，遇 403 风控自动无缝切 HLS
    final extractor = ((decoded['extractor'] as String?) ?? '').toLowerCase();
    if (extractor.startsWith('youtube') &&
        !primary.isLive &&
        !primary.url.contains('manifest.googlevideo.com') &&
        !primary.url.toLowerCase().contains('.m3u8')) {
      final readable = await _probeFirstByteReadable(
        primary.url,
        headers: primary.httpHeaders,
        proxy: effectiveProxy,
      );
      if (!readable) {
        final hlsFallback = parseInfoJson(
          decoded,
          fallbackTitle: url,
          sourceUrl: url,
          videoQuality: videoQuality,
          preferHls: true,
        );
        if (hlsFallback.url != primary.url) return hlsFallback;
      }
    }
    return primary;
  }

  /// 对选中直链发一次 1 字节 Range 探活（仅测首字节状态码，用于识别 YouTube HTTPS 403 风控）
  static Future<bool> _probeFirstByteReadable(
    String url, {
    required Map<String, String> headers,
    String? proxy,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    if (proxy != null && ResolverHttpHelper.isHttpProxy(proxy)) {
      final p = Uri.tryParse(proxy);
      if (p != null && p.host.isNotEmpty) {
        final port = p.hasPort ? p.port : 80;
        client.findProxy = (_) => 'PROXY ${p.host}:$port';
      }
    }
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 4));
      headers.forEach(req.headers.set);
      req.headers.set('Range', 'bytes=0-0');
      req.headers.set(HttpHeaders.connectionHeader, 'close');
      final resp = await req.close().timeout(const Duration(seconds: 4));
      await resp.drain<void>().timeout(
            const Duration(seconds: 2),
            onTimeout: () {},
          );
      return resp.statusCode == 200 || resp.statusCode == 206;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 组装 yt-dlp 命令行参数（纯函数，便于单元测试）
  ///
  /// 格式优先级：直连 HTTP 渐进 MP4（audio+video 单文件）> 直连带编码信息的单文件
  /// > 其它直连 HTTP > 通用单文件 > 任意最佳。Pornhub 等站点的直连 1080p/720p MP4
  /// 在 yt-dlp 信息里 `vcodec`/`acodec` 为 null，旧选择器会跳过它们而落到 18s 长段的
  /// HLS（首播慢、易卡顿）；优先渐进 MP4 可用 Range 边下边播，启动更快更稳。
  static const String preferredFormatSelector =
      'best[protocol^=http][ext=mp4][vcodec=none][acodec=none]'
      '/best[protocol^=http][vcodec!=none][acodec!=none]'
      '/best[protocol^=http][ext=mp4]'
      '/best[vcodec!=none][acodec!=none]'
      '/bestvideo+bestaudio'
      '/best';

  static final RegExp _douyinModalIdRegex = RegExp(r'[?&]modal_id=(\d{10,25})');
  static final RegExp _biliSeasonRegex =
      RegExp(r'bilibili\.com/bangumi/play/ss(\d+)', caseSensitive: false);

  /// 若为 B站番剧整季页 `ss<id>`，通过公开 PGC 接口展开为首集 `ep<id>` 再交由 yt-dlp 解析
  static Future<String> _resolveBilibiliSeasonIfNeeded(String url) async {
    final m = _biliSeasonRegex.firstMatch(url);
    if (m == null) return url;
    try {
      final json = await ResolverHttpHelper.getJson(
        'https://api.bilibili.com/pgc/view/web/season?season_id=${m.group(1)}',
        headers: const {
          'User-Agent': ResolverHttpHelper.defaultUserAgent,
          'Referer': 'https://www.bilibili.com/',
        },
      ).timeout(const Duration(seconds: 6));
      final episodes = (json['result'] as Map?)?['episodes'];
      if (episodes is List && episodes.isNotEmpty && episodes.first is Map) {
        final epId = (episodes.first as Map)['id'];
        if (epId != null) {
          return 'https://www.bilibili.com/bangumi/play/ep$epId';
        }
      }
    } catch (_) {
      // 接口失败则回退原链接交由 yt-dlp 处理
    }
    return url;
  }

  /// 将部分 yt-dlp 不识别的网页变体归一化为标准播放页（如抖音 `discover?modal_id=` → `/video/<id>`）
  static String normalizeTargetUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    final host = uri?.host.toLowerCase() ?? '';
    if (host == 'douyin.com' || host.endsWith('.douyin.com')) {
      final m = _douyinModalIdRegex.firstMatch(trimmed);
      if (m != null) {
        return 'https://www.douyin.com/video/${m.group(1)}';
      }
    }
    return trimmed;
  }

  static List<String> buildArguments(
    String url, {
    String? proxy,
    String? cookies,
  }) {
    final targetUrl = normalizeTargetUrl(url);
    final trimmedProxy = proxy?.trim();
    final trimmedCookies = cookies?.trim();
    return [
      '-J',
      '--no-playlist',
      // 首页 / 列表页只做扁平枚举且仅取 1 条，避免分页列表无限翻页导致超时
      '--flat-playlist',
      '--playlist-end',
      '1',
      '--no-warnings',
      '--socket-timeout',
      '15',
      if (trimmedProxy != null && trimmedProxy.isNotEmpty) ...[
        '--proxy',
        trimmedProxy,
      ],
      if (trimmedCookies != null && trimmedCookies.isNotEmpty)
        ...(_isBrowserCookieSource(trimmedCookies)
            ? ['--cookies-from-browser', trimmedCookies]
            : ['--cookies', trimmedCookies]),
      '-f',
      preferredFormatSelector,
      targetUrl,
    ];
  }

  static bool _isBrowserCookieSource(String value) {
    final browser = value.split(RegExp(r'[:+]')).first.toLowerCase();
    return _knownBrowsers.contains(browser);
  }

  /// 将 yt-dlp stderr 转换为面向用户的中文提示
  static String describeError(String stderr, {int? exitCode}) {
    final err = stderr.trim();
    final lower = err.toLowerCase();
    if (lower.contains('unsupported url')) {
      return '该链接不是可识别的视频页，请粘贴具体视频播放页链接'
          '（如 .../view_video.php?viewkey=xxxx）';
    }
    if (lower.contains('no longer supported')) {
      return 'yt-dlp 已官方停止支持该站点，无法通过 yt-dlp 解析';
    }
    if ((lower.contains('could not copy') && lower.contains('cookie')) ||
        lower.contains('dpapi') ||
        lower.contains('failed to decrypt')) {
      return '读取浏览器 Cookies 失败（Chrome/Edge 需先完全关闭浏览器，且新版已加密难以读取），'
          '建议改用 firefox 或导出 cookies.txt 文件路径';
    }
    if (lower.contains('timed out') ||
        lower.contains('connection refused') ||
        lower.contains('getaddrinfo failed') ||
        lower.contains('unable to download webpage')) {
      final lastLine = err.split('\n').last;
      return '无法访问目标站点（请检查「网络代理」设置）：$lastLine';
    }
    if (lower.contains('http error 403') ||
        lower.contains('geo-restrict') ||
        lower.contains('not available in your country')) {
      final lastLine = err.split('\n').last;
      return '目标站点拒绝访问（可能是地区限制，可尝试更换代理节点或配置 Cookies）：$lastLine';
    }
    if (err.isNotEmpty) return err.split('\n').last;
    return 'yt-dlp 解析退出码 ${exitCode ?? -1}';
  }

  /// 解析 yt-dlp `-J` 输出 JSON（独立纯函数，便于单元测试）
  ///
  /// [sourceUrl] 为原始网页地址：当 yt-dlp 未返回 Referer 时自动补全，
  /// 规避部分站点 CDN（如 91porn）校验来源页导致的 403。
  static ResolvedMedia parseInfoJson(
    Map<String, dynamic> json, {
    required String fallbackTitle,
    String? sourceUrl,
    VideoQualityPreference videoQuality = VideoQualityPreference.max,
    bool preferHls = false,
  }) {
    final type = (json['_type'] as String?)?.toLowerCase();
    if (type == 'playlist' || type == 'multi_video') {
      throw const FormatException(
        '这是列表/首页链接而非单个视频，请打开具体视频后复制播放页链接',
      );
    }
    final title = (json['title'] as String?)?.trim();
    final extractor = ((json['extractor'] as String?) ?? '').toLowerCase();
    final isLive = (json['is_live'] as bool?) ??
        (extractor.contains(':live') || extractor.endsWith('live'));

    // 优先提取全清晰度档位（含 YouTube 等站点的 DASH 1080p/2K/4K 音画分离流）
    final extracted = isLive
        ? (qualities: const <MediaQualityOption>[], selected: null)
        : YtDlpQualityParser.extract(
            json,
            videoQuality: videoQuality,
            preferHls: preferHls,
          );

    String? streamUrl = extracted.selected?.videoUrl ?? (json['url'] as String?)?.trim();
    final String? audioUrl = extracted.selected?.audioUrl;
    Map<String, String> headers = _extractHeaders(json['http_headers']);
    Object? rawCookies = json['cookies'];

    if (streamUrl == null || streamUrl.isEmpty) {
      final requested = json['requested_formats'];
      if (requested is List && requested.isNotEmpty) {
        final first = requested.first;
        if (first is Map<String, dynamic>) {
          streamUrl = (first['url'] as String?)?.trim();
          final h = _extractHeaders(first['http_headers']);
          if (h.isNotEmpty) headers = h;
          rawCookies ??= first['cookies'];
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
            rawCookies ??= entry['cookies'];
            break;
          }
        }
      }
    }

    if (streamUrl == null || streamUrl.isEmpty) {
      throw const FormatException('yt-dlp 未提取到可播放直链');
    }

    headers = _mergeCookiesHeader(headers, rawCookies);
    headers = withRefererFallback(headers, sourceUrl);

    return ResolvedMedia(
      url: streamUrl,
      title: (title != null && title.isNotEmpty) ? title : fallbackTitle,
      httpHeaders: headers,
      isLive: isLive,
      audioUrl: audioUrl,
      qualities: extracted.qualities,
      activeQualityLabel: extracted.selected?.label,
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

  /// 若请求头中缺少 Referer（大小写不敏感），以原始网页地址补全
  static Map<String, String> withRefererFallback(
    Map<String, String> headers,
    String? sourceUrl,
  ) {
    final source = sourceUrl?.trim();
    if (source == null || source.isEmpty) return headers;
    final uri = Uri.tryParse(source);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return headers;
    }
    final hasReferer =
        headers.keys.any((key) => key.toLowerCase() == 'referer');
    if (hasReferer) return headers;
    return Map<String, String>.unmodifiable({...headers, 'Referer': source});
  }

  static const Set<String> _setCookieAttrKeys = {
    'domain',
    'path',
    'expires',
    'max-age',
    'secure',
    'httponly',
    'samesite',
    'priority',
    'partitioned',
  };

  /// 将 yt-dlp `-J` 输出的 `cookies` 字段清洗为标准 HTTP `Cookie` 请求头（剔除 Domain/Path/Expires/Secure 等 Set-Cookie 属性）
  static String sanitizeCookieHeader(String raw) {
    final kept = <String>[];
    for (final part in raw.split(';')) {
      final seg = part.trim();
      if (seg.isEmpty) continue;
      final eq = seg.indexOf('=');
      if (eq <= 0) continue; // 丢弃 Secure / HttpOnly / Partitioned 等无值属性
      final key = seg.substring(0, eq).trim().toLowerCase();
      if (_setCookieAttrKeys.contains(key)) continue;
      kept.add(seg);
    }
    return kept.join('; ');
  }

  static Map<String, String> _mergeCookiesHeader(
    Map<String, String> headers,
    Object? rawCookies,
  ) {
    final raw = (rawCookies is String) ? rawCookies.trim() : '';
    if (raw.isEmpty) return headers;
    final cookieStr = sanitizeCookieHeader(raw);
    if (cookieStr.isEmpty) return headers;
    final hasCookie = headers.keys.any((k) => k.toLowerCase() == 'cookie');
    if (hasCookie) return headers;
    return Map<String, String>.unmodifiable({...headers, 'Cookie': cookieStr});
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
