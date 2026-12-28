import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/iptv_channel.dart';
import '../core/services/m3u_parser.dart';
import '../core/services/platform_actions_service.dart';
import 'settings_provider.dart';

/// IPTV / M3U 频道源管理状态
class IptvState {
  const IptvState({
    this.sources = const [],
    this.selectedSourceId,
    this.channels = const [],
    this.isLoading = false,
    this.errorMessage,
  });

  final List<IptvPlaylistSource> sources;
  final String? selectedSourceId;
  final List<IptvChannel> channels;
  final bool isLoading;
  final String? errorMessage;

  IptvPlaylistSource? get selectedSource {
    if (selectedSourceId == null) return null;
    for (final s in sources) {
      if (s.id == selectedSourceId) return s;
    }
    return null;
  }

  IptvState copyWith({
    List<IptvPlaylistSource>? sources,
    String? selectedSourceId,
    bool clearSelectedSource = false,
    List<IptvChannel>? channels,
    bool? isLoading,
    String? errorMessage,
    bool clearError = false,
  }) {
    return IptvState(
      sources: sources ?? this.sources,
      selectedSourceId: clearSelectedSource
          ? null
          : (selectedSourceId ?? this.selectedSourceId),
      channels: channels ?? this.channels,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// 管理 IPTV / M3U 订阅源（元数据存 SharedPreferences，频道大缓存落盘本地独立文件）
class IptvNotifier extends Notifier<IptvState> {
  bool _loaded = false;

  @override
  IptvState build() => const IptvState();

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    final sources = await ref.read(storageServiceProvider).loadIptvSources();
    if (sources.isEmpty) {
      state = const IptvState();
      return;
    }
    final first = sources.first;
    state = state.copyWith(
      sources: List<IptvPlaylistSource>.unmodifiable(sources),
      selectedSourceId: first.id,
      clearError: true,
    );
    await _loadChannelsForSource(first);
  }

  Future<void> addSource({
    required String uri,
    required bool isLocalFile,
    String? name,
  }) async {
    final trimmed = uri.trim();
    if (trimmed.isEmpty) return;

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final channels = await M3uParser.loadFromUri(
        trimmed,
        isLocalFile: isLocalFile,
      );
      if (channels.isEmpty) {
        state = state.copyWith(
          isLoading: false,
          errorMessage: '未在该 M3U / TXT 源中解析到有效直播频道',
        );
        return;
      }

      final id = DateTime.now().microsecondsSinceEpoch.toString();
      final sourceName = (name != null && name.trim().isNotEmpty)
          ? name.trim()
          : _inferSourceName(trimmed, isLocalFile);

      final source = IptvPlaylistSource(
        id: id,
        name: sourceName,
        uri: trimmed,
        isLocalFile: isLocalFile,
        channelCount: channels.length,
        updatedAt: DateTime.now(),
      );

      final nextSources = List<IptvPlaylistSource>.unmodifiable([
        source,
        ...state.sources.where((s) => s.uri != trimmed),
      ]);

      await ref.read(storageServiceProvider).saveIptvSources(nextSources);
      await _writeCache(source.id, channels);

      state = state.copyWith(
        sources: nextSources,
        selectedSourceId: source.id,
        channels: channels,
        isLoading: false,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: '导入频道源失败：$e',
      );
    }
  }

  Future<void> selectSource(String sourceId) async {
    if (state.selectedSourceId == sourceId && state.channels.isNotEmpty) return;
    final target = state.sources.where((s) => s.id == sourceId).firstOrNull;
    if (target == null) return;
    state = state.copyWith(selectedSourceId: sourceId, clearError: true);
    await _loadChannelsForSource(target);
  }

  Future<void> refreshSelectedSource() async {
    final source = state.selectedSource;
    if (source == null) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final channels = await M3uParser.loadFromUri(
        source.uri,
        isLocalFile: source.isLocalFile,
      );
      final updated = source.copyWith(
        channelCount: channels.length,
        updatedAt: DateTime.now(),
      );
      final nextSources = List<IptvPlaylistSource>.unmodifiable([
        for (final s in state.sources) s.id == updated.id ? updated : s,
      ]);
      await ref.read(storageServiceProvider).saveIptvSources(nextSources);
      await _writeCache(updated.id, channels);

      state = state.copyWith(
        sources: nextSources,
        channels: channels,
        isLoading: false,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: '刷新频道列表失败：$e',
      );
    }
  }

  Future<void> deleteSource(String sourceId) async {
    final nextSources = List<IptvPlaylistSource>.unmodifiable(
      state.sources.where((s) => s.id != sourceId),
    );
    await ref.read(storageServiceProvider).saveIptvSources(nextSources);
    await _deleteCache(sourceId);

    if (nextSources.isEmpty) {
      state = const IptvState();
      return;
    }

    final nextSelected = state.selectedSourceId == sourceId
        ? nextSources.first
        : (state.selectedSource ?? nextSources.first);

    state = state.copyWith(
      sources: nextSources,
      selectedSourceId: nextSelected.id,
      clearError: true,
    );
    await _loadChannelsForSource(nextSelected);
  }

  Future<void> _loadChannelsForSource(IptvPlaylistSource source) async {
    final cached = await _readCache(source.id);
    if (cached != null) {
      state = state.copyWith(channels: cached, isLoading: false);
      return;
    }
    await refreshSelectedSource();
  }

  String _inferSourceName(String uri, bool isLocalFile) {
    if (isLocalFile) {
      final normalized = uri.replaceAll('\\', '/');
      final last = normalized.split('/').last;
      return last.isNotEmpty ? last : '本地频道表';
    }
    final parsed = Uri.tryParse(uri);
    final seg = parsed?.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    if (seg != null && seg.isNotEmpty) return seg;
    return parsed?.host ?? '在线 IPTV 订阅';
  }

  Directory _cacheDirectory() =>
      PlatformActionsService.resolveCacheSubdirectory('iptv_cache');

  File _cacheFile(String sourceId) {
    final safeId = sourceId.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '_');
    return File(
      '${_cacheDirectory().path}${Platform.pathSeparator}$safeId.json',
    );
  }

  Future<void> _writeCache(String sourceId, List<IptvChannel> channels) async {
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final dir = _cacheDirectory();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = _cacheFile(sourceId);
      await file.writeAsString(
        jsonEncode(channels.map((e) => e.toJson()).toList()),
        flush: true,
      );
    } catch (_) {
      // 忽略缓存写入异常，不影响内存态播放
    }
  }

  Future<List<IptvChannel>?> _readCache(String sourceId) async {
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return null;
    try {
      final file = _cacheFile(sourceId);
      if (!file.existsSync()) return null;
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(IptvChannel.fromJson)
            .where((c) => c.url.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      // 缓存损坏时回退重新拉取
    }
    return null;
  }

  Future<void> _deleteCache(String sourceId) async {
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final file = _cacheFile(sourceId);
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }
}

final iptvProvider =
    NotifierProvider<IptvNotifier, IptvState>(IptvNotifier.new);
