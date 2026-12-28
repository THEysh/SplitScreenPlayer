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

    try {
      var downloadUrl = trimmed;
      var headers = httpHeaders;
      var resolvedTitle = initialTitle;

      final resolver = ref.read(webVideoResolverProvider);
      if (resolver.canResolve(trimmed)) {
        final resolved = await resolver.resolve(trimmed);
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
        ),
      );

      final customDir = ref.read(settingsProvider).downloadDirectory;
      final savedPath = await ref.read(downloadServiceProvider).downloadToFile(
            url: downloadUrl,
            preferredTitle: resolvedTitle,
            customDirectory: customDir,
            httpHeaders: headers,
            cancelToken: cancelToken,
            onProgress: (received, total) {
              _updateTask(
                taskId,
                (t) => t.copyWith(
                  receivedBytes: received,
                  totalBytes: total,
                ),
              );
            },
          );

      _updateTask(
        taskId,
        (t) => t.copyWith(
          savePath: savedPath,
          status: DownloadStatus.completed,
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
            errorMessage: e.toString(),
          ),
        );
      }
    } finally {
      _cancelTokens.remove(taskId);
    }
  }

  void cancelDownload(String taskId) {
    _cancelTokens[taskId]?.cancel();
    _markCancelled(taskId);
  }

  void removeTask(String taskId) {
    _cancelTokens[taskId]?.cancel();
    _cancelTokens.remove(taskId);
    state = List<DownloadTask>.unmodifiable(
      state.where((t) => t.id != taskId),
    );
  }

  void clearFinished() {
    state = List<DownloadTask>.unmodifiable(
      state.where((t) => t.status.isActive),
    );
  }

  void _markCancelled(String taskId) {
    _updateTask(
      taskId,
      (t) => t.copyWith(status: DownloadStatus.cancelled),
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
