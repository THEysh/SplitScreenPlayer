import 'package:flutter/foundation.dart';

/// 单个视频清晰度档位（统一覆盖一次解析直出、音画分离 DASH、直播多码率与按需重签）
@immutable
class MediaQualityOption {
  const MediaQualityOption({
    required this.label,
    this.height = 0,
    this.videoUrl,
    this.audioUrl,
    this.qualityKey,
    this.bitrate = 0,
  });

  /// 展示标签（如 `4K (2160p)` / `1080p` / `720p` / `原画` / `蓝光`）
  final String label;

  /// 视频垂直像素高度（未知时为 0）
  final int height;

  /// 预解析好的视频流地址（第一类源直接秒切；第二类按需重签源可为 null）
  final String? videoUrl;

  /// 可选独立音轨地址（YouTube / B站 DASH 音画分离时由 libmpv 原生挂载）
  final String? audioUrl;

  /// 第二类按需重签源使用的平台档位参数（如斗鱼 `rate` / B站直播 `qn` / Cobalt `videoQuality`）
  final String? qualityKey;

  /// 估算码率（bps，用于同分辨率优选或展示）
  final int bitrate;

  bool get hasDirectStream => videoUrl != null && videoUrl!.trim().isNotEmpty;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaQualityOption &&
        other.label == label &&
        other.height == height &&
        other.videoUrl == videoUrl &&
        other.audioUrl == audioUrl &&
        other.qualityKey == qualityKey;
  }

  @override
  int get hashCode =>
      Object.hash(label, height, videoUrl, audioUrl, qualityKey);
}

/// 标准化清晰度标签（如 2160 -> `4K (2160p)`，1080 -> `1080p`）
String formatQualityLabel(int height, {int? fps}) {
  final fpsTag = (fps != null && fps >= 50) ? ' ${fps}fps' : '';
  if (height >= 4320) return '8K$fpsTag';
  if (height >= 2160) return '4K$fpsTag';
  if (height >= 1440) return '2K$fpsTag';
  if (height > 0) return '${height}p$fpsTag';
  return '默认';
}
