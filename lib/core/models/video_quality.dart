/// 全局视频清晰度上限设置（跨端共用）：传给 Cobalt 与内置解析器。
/// `max` 表示请求站点可提供的最高清晰度（Cobalt 官方值 max；B站单文件最高 1080P）。
enum VideoQualityPreference {
  max('max', '最高可用', null),
  uhd4320('4320', '8K (4320p)', 4320),
  uhd2160('2160', '4K (2160p)', 2160),
  qhd1440('1440', '2K (1440p)', 1440),
  fhd1080('1080', '1080p', 1080),
  hd720('720', '720p', 720),
  sd480('480', '480p', 480),
  sd360('360', '360p', 360),
  low240('240', '240p', 240),
  low144('144', '144p', 144);

  const VideoQualityPreference(this.id, this.label, this.maxHeight);

  /// Cobalt `videoQuality` 参数值（v11 官方枚举）
  final String id;
  final String label;

  /// 清晰度上限（像素高度）；null 表示不限制
  final int? maxHeight;

  String get cobaltValue => id;

  static VideoQualityPreference fromId(String? raw) {
    final value = raw?.trim().toLowerCase();
    for (final item in values) {
      if (item.id == value) return item;
    }
    return VideoQualityPreference.max;
  }
}
