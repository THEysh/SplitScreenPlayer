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
    this.httpHeaders = const {},
    this.isLive = false,
  });

  final String id;
  final String title;
  final String uri;
  final MediaSourceType sourceType;
  final Map<String, String> httpHeaders;
  final bool isLive;

  MediaItem copyWith({
    String? title,
    String? uri,
    Map<String, String>? httpHeaders,
    bool? isLive,
  }) {
    return MediaItem(
      id: id,
      title: title ?? this.title,
      uri: uri ?? this.uri,
      sourceType: sourceType,
      httpHeaders: httpHeaders ?? this.httpHeaders,
      isLive: isLive ?? this.isLive,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'uri': uri,
        'sourceType': sourceType.name,
        if (httpHeaders.isNotEmpty) 'httpHeaders': httpHeaders,
        if (isLive) 'isLive': true,
      };

  factory MediaItem.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['httpHeaders'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        if (entry.key is String && entry.value is String) {
          headers[entry.key as String] = entry.value as String;
        }
      }
    }

    return MediaItem(
      id: (json['id'] as String?) ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      title: (json['title'] as String?) ?? '未命名视频',
      uri: (json['uri'] as String?) ?? '',
      sourceType: MediaSourceType.fromName(json['sourceType'] as String?),
      httpHeaders: headers.isEmpty ? const {} : Map.unmodifiable(headers),
      isLive: (json['isLive'] as bool?) ?? false,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaItem &&
        other.id == id &&
        other.title == title &&
        other.uri == uri &&
        other.sourceType == sourceType &&
        other.isLive == isLive;
  }

  @override
  int get hashCode => Object.hash(id, title, uri, sourceType, isLive);
}
