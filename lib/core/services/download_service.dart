import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 取消句柄：用于随时中止进行中的流式下载并清理临时文件
class DownloadCancelToken {
  bool _cancelled = false;
  HttpClient? _client;

  bool get isCancelled => _cancelled;

  void attach(HttpClient client) {
    _client = client;
    if (_cancelled) {
      client.close(force: true);
    }
  }

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }
}

/// 纯 Dart 流式视频下载引擎（支持自定义 Referer/UA、大文件分块写盘、自定义目录与取消）
class DownloadService {
  static bool get supportsCustomDirectory =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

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

  /// 执行流式下载，返回最终保存的本地文件路径
  Future<String> downloadToFile({
    required String url,
    required String preferredTitle,
    String? customDirectory,
    Map<String, String> httpHeaders = const {},
    required DownloadCancelToken cancelToken,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) async {
    final lowerPath = (Uri.tryParse(url)?.path ?? '').toLowerCase();
    if (lowerPath.endsWith('.m3u8') || lowerPath.endsWith('.mpd')) {
      throw const FormatException('HLS/DASH 分片直播流暂不支持直接单文件下载');
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    cancelToken.attach(client);

    File? partFile;
    IOSink? sink;

    try {
      final request = await client.getUrl(Uri.parse(url));
      httpHeaders.forEach(request.headers.set);
      if (!httpHeaders.containsKey('User-Agent')) {
        request.headers.set(
          'User-Agent',
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        );
      }

      final response = await request.close();
      if (cancelToken.isCancelled) {
        throw const _DownloadCancelledException();
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          '服务端返回 HTTP ${response.statusCode}',
          uri: Uri.parse(url),
        );
      }

      final dir = resolveDownloadDirectory(customPath: customDirectory);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }

      final ext = inferExtension(
        url,
        response.headers.contentType?.mimeType,
      );
      var baseName = sanitizeFileName(preferredTitle);
      if (baseName.toLowerCase().endsWith(ext)) {
        baseName = baseName.substring(0, baseName.length - ext.length);
      }

      final targetFile = _allocateUniqueFile(dir, baseName, ext);
      partFile = File('${targetFile.path}.part');
      sink = partFile.openWrite();

      final totalBytes = response.contentLength;
      var receivedBytes = 0;
      var lastEmitMs = 0;

      await for (final chunk in response) {
        if (cancelToken.isCancelled) {
          throw const _DownloadCancelledException();
        }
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

      if (cancelToken.isCancelled) {
        throw const _DownloadCancelledException();
      }

      await partFile.rename(targetFile.path);
      partFile = null;
      onProgress(receivedBytes, totalBytes > 0 ? totalBytes : receivedBytes);
      return targetFile.path;
    } catch (e) {
      await sink?.close();
      if (partFile != null && partFile.existsSync()) {
        try {
          partFile.deleteSync();
        } catch (_) {}
      }
      if (cancelToken.isCancelled || e is _DownloadCancelledException) {
        throw const _DownloadCancelledException();
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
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

class _DownloadCancelledException implements Exception {
  const _DownloadCancelledException();
}
