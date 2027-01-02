import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/download_task.dart';
import '../core/services/download_service.dart';
import 'settings_provider.dart';

final downloadServiceProvider = Provider<DownloadService>((ref) {
  return DownloadService();
});

/// 全局下载队列管理：支持 B站 / Twitter(X) / Jellyfin / 任意网络视频后台流式下载
class DownloadsNotifier extends Notifier<List<DownloadTask>> {
  final Map<String, DownloadCancelToken> _cancelTokens = {};
  int _idSeq = 0;

  @override
  List<DownloadTask> build() {
    ref.onDispose(() {
      for (final token in _cancelTokens.values) {
        token.cancel();
      }
      _cancelTokens.clear();
    });
    return const [];
  }

  /// 创建并启动一个新的下载任务（自动调用 WebVideoResolver 解析网页视频直链）
  Future<void> startDownload({
    required String sourceUrl,
    String? title,
    Map<String, String> httpHeaders = const {},
  }) async {
    final trimmed = sourceUrl.trim();
    if (trimmed.isEmpty) return;

    _idSeq += 1;
    final taskId = '${DateTime.now().microsecondsSinceEpoch}_$_idSeq';
    final cancelToken = DownloadCancelToken();
    _cancelTokens[taskId] = cancelToken;

    final initialTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (Uri.tryParse(trimmed)?.pathSegments.lastOrNull ?? '视频下载');

    final initialTask = DownloadTask(
      id: taskId,
      title: initialTitle,
      sourceUrl: trimmed,
      createdAt: DateTime.now(),
      status: DownloadStatus.resolving,
    );

    state = List<DownloadTask>.unmodifiable([initialTask, ...state]);
    await _executeTask(
      taskId: taskId,
      sourceUrl: trimmed,
      fallbackTitle: initialTitle,
      initialHeaders: httpHeaders,
      cancelToken: cancelToken,
    );
  }

  /// 对失败或已取消的任务原地发起重试（若本地保留有 .part 文件则自动断点续传）
  Future<void> retryDownload(String taskId) async {
    final idx = state.indexWhere((t) => t.id == taskId);
    if (idx == -1) return;
    final existing = state[idx];
    if (existing.status.isActive) return;

    final cancelToken = DownloadCancelToken();
    _cancelTokens[taskId] = cancelToken;
    _updateTask(
      taskId,
      (t) => t.copyWith(
        status: DownloadStatus.resolving,
        clearError: true,
        clearStatusHint: true,
      ),
    );
    await _executeTask(
      taskId: taskId,
      sourceUrl: existing.sourceUrl,
      fallbackTitle: existing.title,
      initialHeaders: const {},
      resumePartPath: existing.partFilePath,
      cancelToken: cancelToken,
    );
  }

  Future<void> _executeTask({
    required String taskId,
    required String sourceUrl,
    required String fallbackTitle,
    required Map<String, String> initialHeaders,
    String? resumePartPath,
    required DownloadCancelToken cancelToken,
  }) async {
    try {
      var downloadUrl = sourceUrl;
      var headers = initialHeaders;
      var resolvedTitle = fallbackTitle;

      final resolver = ref.read(webVideoResolverProvider);
      if (resolver.canResolve(sourceUrl)) {
        final resolved = await resolver.resolve(sourceUrl);
        if (cancelToken.isCancelled) {
          _markCancelled(taskId);
          return;
        }
        if (resolved.isLive) {
          throw const FormatException('直播流暂不支持离线整片下载');
        }
        downloadUrl = resolved.url;
        headers = resolved.httpHeaders;
        if (resolved.title.isNotEmpty) {
          resolvedTitle = resolved.title;
        }
      }

      _updateTask(
        taskId,
        (t) => t.copyWith(
          title: resolvedTitle,
          status: DownloadStatus.downloading,
          clearError: true,
          clearStatusHint: true,
        ),
      );

      final settings = ref.read(settingsProvider);
      final savedPath = await ref.read(downloadServiceProvider).downloadToFile(
            url: downloadUrl,
            preferredTitle: resolvedTitle,
            customDirectory: settings.downloadDirectory,
            httpHeaders: headers,
            proxy: settings.networkProxy,
            followSystemProxy: settings.followSystemProxy,
            resumePartPath: resumePartPath,
            onPartFileAllocated: (partPath) {
              _updateTask(taskId, (t) => t.copyWith(partFilePath: partPath));
            },
            onRefreshSource: resolver.canResolve(sourceUrl)
                ? () async {
                    final fresh = await resolver.resolve(sourceUrl);
                    return (url: fresh.url, httpHeaders: fresh.httpHeaders);
                  }
                : null,
            onRetry: (attempt, maxAttempts, reason) {
              _updateTask(
                taskId,
                (t) => t.copyWith(
                  statusHint: '$reason（$attempt/$maxAttempts）...',
                ),
              );
            },
            cancelToken: cancelToken,
            onProgress: (received, total) {
              _updateTask(
                taskId,
                (t) => t.copyWith(
                  receivedBytes: received,
                  totalBytes: total,
                  clearStatusHint: true,
                ),
              );
            },
          );

      _updateTask(
        taskId,
        (t) => t.copyWith(
          savePath: savedPath,
          status: DownloadStatus.completed,
          clearPartFile: true,
          clearStatusHint: true,
          clearError: true,
        ),
      );
    } catch (e) {
      if (cancelToken.isCancelled) {
        _markCancelled(taskId);
      } else {
        _updateTask(
          taskId,
          (t) => t.copyWith(
            status: DownloadStatus.failed,
            clearStatusHint: true,
            errorMessage: e.toString(),
          ),
        );
      }
    } finally {
      _cancelTokens.remove(taskId);
    }
  }

  void cancelDownload(String taskId) {
    final idx = state.indexWhere((t) => t.id == taskId);
    if (idx != -1) {
      DownloadService.deletePartFileIfExists(state[idx].partFilePath);
    }
    _cancelTokens[taskId]?.cancel();
    _markCancelled(taskId);
  }

  void removeTask(String taskId) {
    final idx = state.indexWhere((t) => t.id == taskId);
    if (idx != -1) {
      DownloadService.deletePartFileIfExists(state[idx].partFilePath);
    }
    _cancelTokens[taskId]?.cancel();
    _cancelTokens.remove(taskId);
    state = List<DownloadTask>.unmodifiable(
      state.where((t) => t.id != taskId),
    );
  }

  void clearFinished() {
    for (final t in state) {
      if (!t.status.isActive) {
        DownloadService.deletePartFileIfExists(t.partFilePath);
      }
    }
    state = List<DownloadTask>.unmodifiable(
      state.where((t) => t.status.isActive),
    );
  }

  void _markCancelled(String taskId) {
    _updateTask(
      taskId,
      (t) => t.copyWith(
        status: DownloadStatus.cancelled,
        clearPartFile: true,
        clearStatusHint: true,
      ),
    );
  }

  void _updateTask(String taskId, DownloadTask Function(DownloadTask) updater) {
    final idx = state.indexWhere((t) => t.id == taskId);
    if (idx == -1) return;
    final next = List<DownloadTask>.from(state);
    next[idx] = updater(next[idx]);
    state = List<DownloadTask>.unmodifiable(next);
  }
}

final downloadsProvider =
    NotifierProvider<DownloadsNotifier, List<DownloadTask>>(
  DownloadsNotifier.new,
);
