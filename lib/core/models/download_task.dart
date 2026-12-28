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
    this.receivedBytes = 0,
    this.totalBytes = -1,
    this.status = DownloadStatus.resolving,
    this.errorMessage,
  });

  final String id;
  final String title;
  final String sourceUrl;
  final DateTime createdAt;
  final String? savePath;
  final int receivedBytes;
  final int totalBytes;
  final DownloadStatus status;
  final String? errorMessage;

  double? get progress {
    if (status == DownloadStatus.completed) return 1.0;
    if (totalBytes <= 0) return null;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  String get formattedProgress {
    final received = formatBytes(receivedBytes);
    if (totalBytes > 0) {
      final percent = ((receivedBytes / totalBytes) * 100).clamp(0, 100).round();
      return '$received / ${formatBytes(totalBytes)} ($percent%)';
    }
    if (receivedBytes > 0) return received;
    return status.label;
  }

  DownloadTask copyWith({
    String? title,
    String? savePath,
    int? receivedBytes,
    int? totalBytes,
    DownloadStatus? status,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DownloadTask(
      id: id,
      title: title ?? this.title,
      sourceUrl: sourceUrl,
      createdAt: createdAt,
      savePath: savePath ?? this.savePath,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      status: status ?? this.status,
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
