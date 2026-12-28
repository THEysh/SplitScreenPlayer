/// 单个 IPTV / M3U 直播频道
class IptvChannel {
  const IptvChannel({
    required this.name,
    required this.url,
    this.group = '默认分组',
    this.logoUrl,
    this.httpHeaders = const {},
  });

  final String name;
  final String url;
  final String group;
  final String? logoUrl;
  final Map<String, String> httpHeaders;

  Map<String, dynamic> toJson() => {
        'name': name,
        'url': url,
        'group': group,
        if (logoUrl != null && logoUrl!.isNotEmpty) 'logoUrl': logoUrl,
        if (httpHeaders.isNotEmpty) 'httpHeaders': httpHeaders,
      };

  factory IptvChannel.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['httpHeaders'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        if (entry.key is String && entry.value is String) {
          headers[entry.key as String] = entry.value as String;
        }
      }
    }
    return IptvChannel(
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : '未命名频道',
      url: (json['url'] as String?)?.trim() ?? '',
      group: (json['group'] as String?)?.trim().isNotEmpty == true
          ? (json['group'] as String).trim()
          : '默认分组',
      logoUrl: (json['logoUrl'] as String?)?.trim(),
      httpHeaders: headers.isEmpty ? const {} : Map.unmodifiable(headers),
    );
  }
}

/// IPTV / M3U 订阅源或本地频道表元数据
class IptvPlaylistSource {
  const IptvPlaylistSource({
    required this.id,
    required this.name,
    required this.uri,
    required this.isLocalFile,
    required this.channelCount,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String uri;
  final bool isLocalFile;
  final int channelCount;
  final DateTime updatedAt;

  IptvPlaylistSource copyWith({
    String? name,
    int? channelCount,
    DateTime? updatedAt,
  }) {
    return IptvPlaylistSource(
      id: id,
      name: name ?? this.name,
      uri: uri,
      isLocalFile: isLocalFile,
      channelCount: channelCount ?? this.channelCount,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'uri': uri,
        'isLocalFile': isLocalFile,
        'channelCount': channelCount,
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory IptvPlaylistSource.fromJson(Map<String, dynamic> json) {
    return IptvPlaylistSource(
      id: (json['id'] as String?) ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      name: (json['name'] as String?) ?? 'IPTV 频道表',
      uri: (json['uri'] as String?) ?? '',
      isLocalFile: (json['isLocalFile'] as bool?) ?? false,
      channelCount: (json['channelCount'] as num?)?.toInt() ?? 0,
      updatedAt: DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
