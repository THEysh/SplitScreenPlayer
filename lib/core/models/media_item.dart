/// 视频来源类型
enum MediaSourceType {
  localFile,
  gallery,
  networkUrl;

  static MediaSourceType fromName(String? value) {
    return MediaSourceType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => MediaSourceType.networkUrl,
    );
  }
}

/// 单个媒体项
class MediaItem {
  const MediaItem({
    required this.id,
    required this.title,
    required this.uri,
    required this.sourceType,
  });

  final String id;
  final String title;
  final String uri;
  final MediaSourceType sourceType;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'uri': uri,
        'sourceType': sourceType.name,
      };

  factory MediaItem.fromJson(Map<String, dynamic> json) {
    return MediaItem(
      id: (json['id'] as String?) ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      title: (json['title'] as String?) ?? '未命名视频',
      uri: (json['uri'] as String?) ?? '',
      sourceType: MediaSourceType.fromName(json['sourceType'] as String?),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaItem &&
        other.id == id &&
        other.title == title &&
        other.uri == uri &&
        other.sourceType == sourceType;
  }

  @override
  int get hashCode => Object.hash(id, title, uri, sourceType);
}
