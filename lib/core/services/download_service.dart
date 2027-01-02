import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'platform_actions_service.dart';
import 'resolvers/video_source_resolver.dart';
import 'system_proxy_service.dart';

/// 取消句柄：用于随时中止进行中的流式下载并清理临时文件
class DownloadCancelToken {
  bool _cancelled = false;
  HttpClient? _client;

  bool get isCancelled => _cancelled;

  void attach(HttpClient client) {
    _client = client;
    if (_cancelled) client.close(force: true);
  }

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }
}

/// 纯 Dart 流式视频下载引擎：支持代理、Range 断点续传、中途瞬断自动重试、403/410 重解析续传与取消
class DownloadService {
  static bool get supportsCustomDirectory => PlatformActionsService.isDesktop;

  static Directory resolveDownloadDirectory({String? customPath}) {
    final trimmed = customPath?.trim();
    if (supportsCustomDirectory && trimmed != null && trimmed.isNotEmpty) {
      return Directory(trimmed);
    }
    if (supportsCustomDirectory) {
      final home =
          Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return Directory(
          '$home${Platform.pathSeparator}Downloads${Platform.pathSeparator}SplitScreenPlayer',
        );
      }
    }
    // iOS 写入沙盒 Documents/Downloads，配合 Info.plist 共享开关可在系统「文件」App 直接查看
    if (!kIsWeb && Platform.isIOS) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return Directory('$home/Documents/Downloads');
      }
    }
    return Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}SplitScreenPlayer${Platform.pathSeparator}Downloads',
    );
  }

  static String sanitizeFileName(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return 'video';
    return cleaned.length > 80 ? cleaned.substring(0, 80).trim() : cleaned;
  }

  static String inferExtension(String url, String? contentType) {
    final path = (Uri.tryParse(url)?.path ?? '').toLowerCase();
    for (final ext in const ['.mp4', '.mkv', '.mov', '.webm', '.flv', '.ts']) {
      if (path.endsWith(ext)) return ext;
    }
    final ct = (contentType ?? '').toLowerCase();
    if (ct.contains('matroska')) return '.mkv';
    if (ct.contains('webm')) return '.webm';
    if (ct.contains('quicktime')) return '.mov';
    return '.mp4';
  }

  /// 删除未完成的 .part 临时文件（仅在用户主动取消或移除任务时调用）
  static void deletePartFileIfExists(String? partPath) {
    if (partPath == null || partPath.isEmpty) return;
    try {
      final f = File(partPath);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// 执行流式下载（支持 Range 断点续传 + 自动重试 + 403/410 直链刷新），返回最终本地路径
  Future<String> downloadToFile({
    required String url,
    required String preferredTitle,
    String? customDirectory,
    Map<String, String> httpHeaders = const {},
    String? proxy,
    bool followSystemProxy = true,
    String? resumePartPath,
    Future<({String url, Map<String, String> httpHeaders})> Function()?
        onRefreshSource,
    void Function(String partPath)? onPartFileAllocated,
    void Function(int attempt, int maxAttempts, String reason)? onRetry,
    int maxAutoRetries = 3,
    Duration baseRetryDelay = const Duration(seconds: 1),
    Duration idleTimeout = const Duration(seconds: 20),
    required DownloadCancelToken cancelToken,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) async {
    final lowerPath = (Uri.tryParse(url)?.path ?? '').toLowerCase();
    if (lowerPath.endsWith('.m3u8') || lowerPath.endsWith('.mpd')) {
      throw const FormatException('HLS/DASH 分片直播流暂不支持直接单文件下载');
    }

    var currentUrl = url;
    var currentHeaders = httpHeaders;
    File? targetFile;
    File? partFile;
    if (resumePartPath != null &&
        resumePartPath.endsWith('.part') &&
        File(resumePartPath).existsSync()) {
      partFile = File(resumePartPath);
      targetFile =
          File(resumePartPath.substring(0, resumePartPath.length - 5));
    }

    final effProxy = await SystemProxyService.resolveEffective(
      manualProxy: proxy,
      followSystem: followSystemProxy,
    );

    for (var attempt = 0; attempt <= maxAutoRetries; attempt++) {
      if (cancelToken.isCancelled) throw const _DownloadCancelledException();
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      if (effProxy != null && ResolverHttpHelper.isHttpProxy(effProxy)) {
        final p = Uri.tryParse(effProxy);
        if (p != null && p.host.isNotEmpty) {
          client.findProxy = (_) => 'PROXY ${p.host}:${p.hasPort ? p.port : 80}';
        }
      }
      cancelToken.attach(client);
      IOSink? sink;
      try {
        final existingBytes =
            (partFile != null && partFile.existsSync()) ? partFile.lengthSync() : 0;
        final request = await client
            .getUrl(Uri.parse(currentUrl))
            .timeout(const Duration(seconds: 15));
        currentHeaders.forEach(request.headers.set);
        if (!currentHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
          request.headers.set('User-Agent', ResolverHttpHelper.defaultUserAgent);
        }
        if (existingBytes > 0) {
          request.headers.set('Range', 'bytes=$existingBytes-');
        }

        final response = await request.close().timeout(const Duration(seconds: 15));
        if (cancelToken.isCancelled) throw const _DownloadCancelledException();

        // 416 Range Not Satisfiable：若已下完或 offset 越界，清空 .part 重新拉取
        if (response.statusCode == 416 && existingBytes > 0) {
          await response.drain<void>();
          deletePartFileIfExists(partFile?.path);
          if (attempt < maxAutoRetries) continue;
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          await response.drain<void>();
          throw _DownloadHttpStatusException(response.statusCode, currentUrl);
        }

        if (targetFile == null || partFile == null) {
          final dir = resolveDownloadDirectory(customPath: customDirectory);
          if (!dir.existsSync()) dir.createSync(recursive: true);
          final ext =
              inferExtension(currentUrl, response.headers.contentType?.mimeType);
          var baseName = sanitizeFileName(preferredTitle);
          if (baseName.toLowerCase().endsWith(ext)) {
            baseName = baseName.substring(0, baseName.length - ext.length);
          }
          targetFile = _allocateUniqueFile(dir, baseName, ext);
          partFile = File('${targetFile.path}.part');
          onPartFileAllocated?.call(partFile.path);
        }

        final isResume206 = existingBytes > 0 && response.statusCode == 206;
        var receivedBytes = isResume206 ? existingBytes : 0;
        final totalBytes = _resolveTotalBytes(response, receivedBytes);
        sink = partFile.openWrite(
          mode: isResume206 ? FileMode.append : FileMode.write,
        );
        var lastEmitMs = 0;
        onProgress(receivedBytes, totalBytes);

        await for (final chunk in response.timeout(idleTimeout)) {
          if (cancelToken.isCancelled) throw const _DownloadCancelledException();
          sink.add(chunk);
          receivedBytes += chunk.length;
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (nowMs - lastEmitMs >= 180) {
            lastEmitMs = nowMs;
            onProgress(receivedBytes, totalBytes);
          }
        }

        await sink.flush();
        await sink.close();
        sink = null;
        if (cancelToken.isCancelled) throw const _DownloadCancelledException();

        // 若目标文件名在重试期间被占用则重新分配
        final finalTarget = targetFile.existsSync()
            ? _allocateUniqueFile(
                targetFile.parent,
                sanitizeFileName(preferredTitle),
                inferExtension(currentUrl, response.headers.contentType?.mimeType),
              )
            : targetFile;
        await partFile.rename(finalTarget.path);
        onProgress(receivedBytes, totalBytes > 0 ? totalBytes : receivedBytes);
        return finalTarget.path;
      } catch (e) {
        try {
          await sink?.flush();
          await sink?.close();
        } catch (_) {}
        if (cancelToken.isCancelled || e is _DownloadCancelledException) {
          deletePartFileIfExists(partFile?.path);
          throw const _DownloadCancelledException();
        }
        final isExpiredLink =
            e is _DownloadHttpStatusException && (e.statusCode == 403 || e.statusCode == 410);
        final isTransient = e is HttpException ||
            e is SocketException ||
            e is TimeoutException ||
            (e is _DownloadHttpStatusException && e.statusCode >= 500);
        if (attempt < maxAutoRetries && (isExpiredLink || isTransient)) {
          final nextAttempt = attempt + 1;
          onRetry?.call(
            nextAttempt,
            maxAutoRetries,
            isExpiredLink ? '链接已过期，重新解析续传' : '连接中断，自动重连续传',
          );
          if (isExpiredLink && onRefreshSource != null) {
            try {
              final refreshed = await onRefreshSource();
              currentUrl = refreshed.url;
              currentHeaders = refreshed.httpHeaders;
            } catch (_) {}
          }
          final waitMs = baseRetryDelay.inMilliseconds * (1 << attempt);
          if (waitMs > 0) await Future<void>.delayed(Duration(milliseconds: waitMs));
          continue;
        }
        // 非取消失败时保留 .part 文件供用户手动点「重试」断点续传
        rethrow;
      } finally {
        client.close(force: true);
      }
    }
    throw const FormatException('下载重试次数已耗尽');
  }

  static int _resolveTotalBytes(HttpClientResponse response, int startOffset) {
    final contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
    if (contentRange != null) {
      final slash = contentRange.lastIndexOf('/');
      if (slash > 0) {
        final parsed = int.tryParse(contentRange.substring(slash + 1).trim());
        if (parsed != null && parsed > 0) return parsed;
      }
    }
    final len = response.contentLength;
    return len > 0 ? startOffset + len : -1;
  }

  File _allocateUniqueFile(Directory dir, String baseName, String ext) {
    var candidate = File('${dir.path}${Platform.pathSeparator}$baseName$ext');
    var suffix = 1;
    while (candidate.existsSync()) {
      candidate =
          File('${dir.path}${Platform.pathSeparator}${baseName}_$suffix$ext');
      suffix += 1;
    }
    return candidate;
  }
}

class _DownloadHttpStatusException implements Exception {
  const _DownloadHttpStatusException(this.statusCode, this.url);
  final int statusCode;
  final String url;

  @override
  String toString() => '服务端返回 HTTP $statusCode';
}

class _DownloadCancelledException implements Exception {
  const _DownloadCancelledException();
}
