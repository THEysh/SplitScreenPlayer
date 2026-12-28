import 'package:file_picker/file_picker.dart';

import '../models/media_item.dart';

/// 统一封装本地视频文件、网络 URL 及外挂字幕文件的选取与构造
class MediaPickerService {
  Future<MediaItem?> pickLocalVideo() async {
    final items = await pickLocalVideos(allowMultiple: false);
    return items.firstOrNull;
  }

  Future<List<MediaItem>> pickLocalVideos({bool allowMultiple = true}) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.video,
      allowMultiple: allowMultiple,
    );
    if (result == null || result.files.isEmpty) return const [];
    final items = <MediaItem>[];
    for (final file in result.files) {
      final path = file.path;
      if (path == null || path.isEmpty) continue;
      items.add(fromLocalPath(path, title: file.name));
    }
    return items;
  }

  Future<({String path, String name})?> pickSubtitleFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['srt', 'ass', 'ssa', 'vtt', 'sub'],
      allowMultiple: false,
    );
    final file = result?.files.singleOrNull;
    final path = file?.path;
    if (path == null || path.isEmpty) return null;
    return (
      path: path,
      name: file?.name.isNotEmpty == true ? file!.name : extractBasename(path),
    );
  }

  /// 选择本地 M3U / M3U8 频道列表文件
  Future<({String path, String name})?> pickM3uFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['m3u', 'm3u8', 'txt'],
      allowMultiple: false,
    );
    final file = result?.files.singleOrNull;
    final path = file?.path;
    if (path == null || path.isEmpty) return null;
    return (
      path: path,
      name: file?.name.isNotEmpty == true ? file!.name : extractBasename(path),
    );
  }

  /// 桌面端选择默认下载目录
  Future<String?> pickDirectory() {
    return FilePicker.platform.getDirectoryPath(
      dialogTitle: '选择默认下载目录',
    );
  }

  MediaItem fromLocalPath(String path, {String? title}) {
    return MediaItem(
      id: _generateId(),
      title: (title != null && title.isNotEmpty)
          ? title
          : extractBasename(path),
      uri: path,
      sourceType: MediaSourceType.localFile,
    );
  }

  MediaItem fromNetworkUrl(
    String rawUrl, {
    String? title,
    Map<String, String> httpHeaders = const {},
    bool isLive = false,
  }) {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    final fallbackTitle = (uri != null && uri.pathSegments.isNotEmpty)
        ? uri.pathSegments.last
        : trimmed;
    return MediaItem(
      id: _generateId(),
      title: (title != null && title.trim().isNotEmpty)
          ? title.trim()
          : (fallbackTitle.isNotEmpty ? fallbackTitle : '网络视频'),
      uri: trimmed,
      sourceType: MediaSourceType.networkUrl,
      httpHeaders: httpHeaders,
      isLive: isLive,
    );
  }

  static String extractBasename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 && idx < normalized.length - 1
        ? normalized.substring(idx + 1)
        : normalized;
  }

  static int _idCounter = 0;

  String _generateId() {
    _idCounter += 1;
    return '${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }
}
