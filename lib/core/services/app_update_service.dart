import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/app_update_info.dart';
import 'download_service.dart';
import 'platform_actions_service.dart';

/// 跨平台应用更新服务：原生版本读取 + GitHub 直连/镜像自适应探测与双向回退 + 三端下载安装
class AppUpdateService {
  static const MethodChannel _updaterChannel =
      MethodChannel('split_screen_player/updater');
  static const String _userAgent = 'SplitScreenPlayer-Updater/1.1';

  /// 读取当前平台原生版本号（Windows Runner.rc / Android versionName / iOS Info.plist）
  Future<SemVer> getCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final combined = info.buildNumber.trim().isNotEmpty
          ? '${info.version}+${info.buildNumber.trim()}'
          : info.version;
      return SemVer.tryParse(combined) ??
          const SemVer(major: 1, minor: 1, patch: 0, buildNumber: 2);
    } catch (_) {
      return const SemVer(major: 1, minor: 1, patch: 0, buildNumber: 2);
    }
  }

  /// 按配置生成镜像地址（支持 `{url}` 模板或常规前缀代理如 `https://ghfast.top`）
  static String buildMirrorUrl(String targetUrl, String mirrorBaseUrl) {
    final mirror = mirrorBaseUrl.trim();
    if (mirror.isEmpty) return targetUrl;
    if (mirror.contains('{url}')) {
      return mirror.replaceAll('{url}', targetUrl);
    }
    final normalized =
        mirror.endsWith('/') ? mirror.substring(0, mirror.length - 1) : mirror;
    return '$normalized/$targetUrl';
  }

  /// 探测 GitHub 直连可用性与延迟（HEAD 或 GET，受可配置超时约束）
  Future<({bool reachable, int? latencyMs})> probeDirectRoute({
    required String directUrl,
    required Duration timeout,
    required UpdateProbeMode mode,
  }) async {
    final sw = Stopwatch()..start();
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = Uri.parse(directUrl);
      final req = mode == UpdateProbeMode.head
          ? await client.headUrl(uri).timeout(timeout)
          : await client.getUrl(uri).timeout(timeout);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/vnd.github+json');
      final resp = await req.close().timeout(timeout);
      await resp.drain<void>().timeout(timeout);
      sw.stop();
      // 2xx / 3xx / 403(速率限制但直连可达) 均表示直连网络通畅；404 表示尚无 Release 也说明直连可达
      final ok = resp.statusCode >= 200 && resp.statusCode < 500;
      return (reachable: ok, latencyMs: sw.elapsedMilliseconds);
    } catch (_) {
      return (reachable: false, latencyMs: null);
    } finally {
      client.close(force: true);
    }
  }

  /// 检查更新：先探测直连，再执行「主线路 → 自动回退备用线路（直连 ↔ 镜像）」
  Future<AppUpdateInfo> checkForUpdates({
    required SemVer currentVersion,
    required AppUpdateConfig config,
    String? targetPlatformOverride,
  }) async {
    final directUrl = config.latestReleaseApiUrl;
    final hasMirror = config.mirrorBaseUrl.trim().isNotEmpty;
    final probeTimeout = Duration(milliseconds: config.probeTimeoutMs);

    final probe = await probeDirectRoute(
      directUrl: directUrl,
      timeout: probeTimeout,
      mode: config.probeMode,
    );

    final primaryRoute =
        (probe.reachable || !hasMirror) ? UpdateRoute.direct : UpdateRoute.mirror;
    final routesToTry = <UpdateRoute>[
      primaryRoute,
      if (hasMirror)
        (primaryRoute == UpdateRoute.direct
            ? UpdateRoute.mirror
            : UpdateRoute.direct),
    ];

    final errors = <String>[];
    for (var i = 0; i < routesToTry.length; i++) {
      final route = routesToTry[i];
      final requestUrl = route == UpdateRoute.direct
          ? directUrl
          : buildMirrorUrl(directUrl, config.mirrorBaseUrl);
      try {
        final json = await _fetchReleaseJson(
          requestUrl,
          timeout: const Duration(seconds: 12),
        );
        return parseReleaseJson(
          json: json,
          currentVersion: currentVersion,
          routeUsed: route,
          fallbackTriggered: i > 0,
          probeLatencyMs: route == UpdateRoute.direct ? probe.latencyMs : null,
          fallbackHtmlUrl: config.releasesPageUrl,
          targetPlatform: targetPlatformOverride ?? currentPlatformKey,
        );
      } catch (e) {
        errors.add('[${route.label}] $e');
      }
    }

    throw FormatException('更新检查失败（直连与镜像均不可用）：${errors.join('；')}');
  }

  /// 解析 GitHub Releases JSON 并按平台挑选最合适的安装产物（纯函数便于单测）
  static AppUpdateInfo parseReleaseJson({
    required Map<String, dynamic> json,
    required SemVer currentVersion,
    required UpdateRoute routeUsed,
    required bool fallbackTriggered,
    int? probeLatencyMs,
    required String fallbackHtmlUrl,
    required String targetPlatform,
  }) {
    final tagName = (json['tag_name'] as String?)?.trim() ?? '';
    if (tagName.isEmpty) {
      throw const FormatException('Release 数据缺少 tag_name 字段');
    }
    final latestVersion = SemVer.parse(tagName);
    final releaseNotes = (json['body'] as String?)?.trim() ?? '';
    final htmlUrl = (json['html_url'] as String?)?.trim();
    final publishedAt = DateTime.tryParse((json['published_at'] as String?) ?? '');

    final rawAssets = json['assets'];
    final assets = <ReleaseAsset>[];
    if (rawAssets is List) {
      for (final entry in rawAssets) {
        if (entry is! Map<String, dynamic>) continue;
        final name = (entry['name'] as String?)?.trim() ?? '';
        final url = (entry['browser_download_url'] as String?)?.trim() ?? '';
        final size = (entry['size'] as num?)?.toInt() ?? 0;
        if (name.isNotEmpty && url.isNotEmpty) {
          assets.add(
            ReleaseAsset(name: name, downloadUrl: url, sizeBytes: size),
          );
        }
      }
    }

    return AppUpdateInfo(
      tagName: tagName,
      latestVersion: latestVersion,
      currentVersion: currentVersion,
      releaseNotes: releaseNotes,
      htmlUrl:
          (htmlUrl != null && htmlUrl.isNotEmpty) ? htmlUrl : fallbackHtmlUrl,
      assets: List<ReleaseAsset>.unmodifiable(assets),
      routeUsed: routeUsed,
      fallbackTriggered: fallbackTriggered,
      probeLatencyMs: probeLatencyMs,
      publishedAt: publishedAt,
      platformAsset: matchAssetForPlatform(assets, targetPlatform),
    );
  }

  /// 按目标平台匹配最优安装包产物
  static ReleaseAsset? matchAssetForPlatform(
    List<ReleaseAsset> assets,
    String platform,
  ) {
    if (assets.isEmpty) return null;
    ReleaseAsset? findByExt(List<String> exts, {String? keyword}) {
      for (final ext in exts) {
        for (final a in assets) {
          final lower = a.name.toLowerCase();
          if (lower.endsWith(ext) &&
              (keyword == null || lower.contains(keyword))) {
            return a;
          }
        }
      }
      return null;
    }

    return switch (platform) {
      'windows' => findByExt(['.exe', '.msix', '.zip'], keyword: 'win') ??
          findByExt(['.exe', '.msix', '.zip']),
      'android' => findByExt(['.apk'], keyword: 'arm64') ??
          findByExt(['.apk']),
      'ios' => findByExt(['.ipa']),
      'macos' => findByExt(['.dmg', '.zip'], keyword: 'mac') ??
          findByExt(['.dmg']),
      'linux' => findByExt(['.appimage', '.tar.gz', '.deb'], keyword: 'linux') ??
          findByExt(['.appimage', '.tar.gz']),
      _ => null,
    };
  }

  /// 流式下载更新包：优先沿用检查命中的线路，失败自动在「直连 ↔ 镜像」间回退
  Future<({String filePath, UpdateRoute routeUsed})> downloadAsset({
    required ReleaseAsset asset,
    required AppUpdateConfig config,
    required UpdateRoute preferredRoute,
    DownloadCancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
    Directory? targetDirectoryOverride,
  }) async {
    final hasMirror = config.mirrorBaseUrl.trim().isNotEmpty;
    final routes = <UpdateRoute>[
      preferredRoute,
      if (hasMirror)
        (preferredRoute == UpdateRoute.direct
            ? UpdateRoute.mirror
            : UpdateRoute.direct),
    ];

    final saveDir = targetDirectoryOverride ??
        PlatformActionsService.resolveCacheSubdirectory('updates');
    if (!saveDir.existsSync()) {
      saveDir.createSync(recursive: true);
    }

    final safeName = DownloadService.sanitizeFileName(asset.name);
    final finalPath = '${saveDir.path}${Platform.pathSeparator}$safeName';
    final errors = <String>[];

    for (final route in routes) {
      if (cancelToken?.isCancelled == true) {
        throw const FormatException('已取消更新下载');
      }
      final url = route == UpdateRoute.direct
          ? asset.downloadUrl
          : buildMirrorUrl(asset.downloadUrl, config.mirrorBaseUrl);
      try {
        await _streamDownload(
          url: url,
          finalPath: finalPath,
          expectedTotal: asset.sizeBytes,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
        return (filePath: finalPath, routeUsed: route);
      } catch (e) {
        if (cancelToken?.isCancelled == true) rethrow;
        errors.add('[${route.label}] $e');
      }
    }

    throw FormatException('更新包下载失败：${errors.join('；')}');
  }

  /// 按平台触发更新安装（Windows 执行安装程序或打开目录；Android 调系统 APK 安装器）
  Future<({bool launched, String message})> installDownloadedFile(
    String filePath,
  ) async {
    final file = File(filePath);
    if (!file.existsSync()) {
      return (launched: false, message: '安装包文件不存在，请重新下载');
    }
    final lower = filePath.toLowerCase();

    if (!kIsWeb && Platform.isWindows) {
      if (lower.endsWith('.exe') || lower.endsWith('.msix')) {
        await Process.start(filePath, const [], mode: ProcessStartMode.detached);
        return (launched: true, message: '已启动 Windows 安装程序，请按向导完成更新');
      }
      await PlatformActionsService.revealFileInFolder(filePath);
      return (
        launched: true,
        message: '已定位到便携更新压缩包，请解压覆盖当前目录后重启应用',
      );
    }

    if (!kIsWeb && Platform.isAndroid) {
      try {
        await _updaterChannel.invokeMethod<void>(
          'installApk',
          {'path': filePath},
        );
        return (launched: true, message: '已调起 Android 系统安装器');
      } catch (e) {
        return (launched: false, message: '调起系统安装器失败（请确认已允许安装未知应用）：$e');
      }
    }

    if (!kIsWeb && (Platform.isMacOS || Platform.isLinux)) {
      await PlatformActionsService.revealFileInFolder(filePath);
      return (launched: true, message: '已在文件管理器中定位更新包');
    }

    return (launched: false, message: '当前平台不支持直接自安装，请前往 Release 页面手动更新');
  }

  /// 在系统默认浏览器中打开指定链接（iOS / Android / 桌面端全支持）
  Future<bool> openExternalUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    try {
      if (!kIsWeb && (Platform.isIOS || Platform.isAndroid)) {
        final ok = await _updaterChannel.invokeMethod<bool>(
          'openUrl',
          {'url': trimmed},
        );
        return ok ?? false;
      }
      if (!kIsWeb && Platform.isWindows) {
        await Process.start(
          'cmd',
          ['/c', 'start', '', trimmed],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (!kIsWeb && Platform.isMacOS) {
        await Process.start('open', [trimmed], mode: ProcessStartMode.detached);
        return true;
      }
      if (!kIsWeb && Platform.isLinux) {
        await Process.start(
          'xdg-open',
          [trimmed],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  static String get currentPlatformKey {
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    return 'unknown';
  }

  Future<Map<String, dynamic>> _fetchReleaseJson(
    String url, {
    required Duration timeout,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set('Accept', 'application/vnd.github+json');
      final response = await request.close().timeout(timeout);
      final body = await utf8.decoder.bind(response).join().timeout(timeout);

      if (response.statusCode == 404) {
        throw const FormatException('仓库暂未发布任何 GitHub Release');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}', uri: Uri.parse(url));
      }

      try {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        throw const FormatException('返回内容非有效 JSON（镜像或网络可能受限）');
      }
      throw const FormatException('Release 响应格式异常');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _streamDownload({
    required String url,
    required String finalPath,
    required int expectedTotal,
    DownloadCancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    final partFile = File('$finalPath.part');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    cancelToken?.attach(client);

    IOSink? sink;
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', _userAgent);
      final response = await request.close().timeout(const Duration(seconds: 25));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}', uri: Uri.parse(url));
      }

      final totalBytes =
          response.contentLength > 0 ? response.contentLength : expectedTotal;
      sink = partFile.openWrite();
      var received = 0;
      var lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

      await for (final chunk in response) {
        if (cancelToken?.isCancelled == true) {
          throw const FormatException('已取消更新下载');
        }
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastNotify).inMilliseconds >= 150) {
          lastNotify = now;
          onProgress?.call(received, totalBytes);
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;
      onProgress?.call(received, totalBytes > 0 ? totalBytes : received);

      final target = File(finalPath);
      if (target.existsSync()) await target.delete();
      await partFile.rename(finalPath);
    } catch (e) {
      await sink?.close();
      try {
        if (partFile.existsSync()) await partFile.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}
