/// 下载任务状态
enum DownloadStatus {
  resolving,
  downloading,
  completed,
  failed,
  cancelled;

  bool get isActive =>
      this == DownloadStatus.resolving || this == DownloadStatus.downloading;

  String get label => switch (this) {
        DownloadStatus.resolving => '正在解析地址...',
        DownloadStatus.downloading => '下载中',
        DownloadStatus.completed => '已完成',
        DownloadStatus.failed => '下载失败',
        DownloadStatus.cancelled => '已取消',
      };
}

/// 单个视频下载任务模型
class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.title,
    required this.sourceUrl,
    required this.createdAt,
    this.savePath,
    this.partFilePath,
    this.receivedBytes = 0,
    this.totalBytes = -1,
    this.status = DownloadStatus.resolving,
    this.statusHint,
    this.errorMessage,
  });

  final String id;
  final String title;
  final String sourceUrl;
  final DateTime createdAt;
  final String? savePath;

  /// 未完成的 .part 临时文件路径（失败时保留，供手动重试无缝断点续传）
  final String? partFilePath;
  final int receivedBytes;
  final int totalBytes;
  final DownloadStatus status;

  /// 活动态辅助提示（如「连接中断，正在自动重连续传（1/3）...」）
  final String? statusHint;
  final String? errorMessage;

  double? get progress {
    if (status == DownloadStatus.completed) return 1.0;
    if (totalBytes <= 0) return null;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  String get formattedProgress {
    final received = formatBytes(receivedBytes);
    final base = totalBytes > 0
        ? '$received / ${formatBytes(totalBytes)} (${((receivedBytes / totalBytes) * 100).clamp(0, 100).round()}%)'
        : (receivedBytes > 0 ? received : status.label);
    if (statusHint != null && statusHint!.isNotEmpty) {
      return '$base · $statusHint';
    }
    return base;
  }

  DownloadTask copyWith({
    String? title,
    String? savePath,
    String? partFilePath,
    bool clearPartFile = false,
    int? receivedBytes,
    int? totalBytes,
    DownloadStatus? status,
    String? statusHint,
    bool clearStatusHint = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DownloadTask(
      id: id,
      title: title ?? this.title,
      sourceUrl: sourceUrl,
      createdAt: createdAt,
      savePath: savePath ?? this.savePath,
      partFilePath:
          clearPartFile ? null : (partFilePath ?? this.partFilePath),
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      status: status ?? this.status,
      statusHint: clearStatusHint ? null : (statusHint ?? this.statusHint),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
