import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/app_settings.dart';
import '../core/models/app_update_info.dart';
import '../core/models/layout_state.dart';
import '../core/models/media_item.dart';
import '../core/models/video_quality.dart';
import '../core/services/media_picker_service.dart';
import '../core/services/cookie_store.dart';
import '../core/services/player_pool_service.dart';
import '../core/services/resolvers/video_source_resolver.dart';
import '../core/services/storage_service.dart';
import '../core/services/system_proxy_service.dart';
import '../core/services/web_video_resolver.dart';

/// 全局常驻播放器池（代理配置变更时就地更新 mpv 属性，不重建播放器实例）
final playerPoolProvider = Provider<PlayerPoolService>((ref) {
  final pool = PlayerPoolService();
  ref.listen(
    settingsProvider.select(
      (s) => (manual: s.networkProxy, followSystem: s.followSystemProxy),
    ),
    (_, next) async {
      pool.setHttpProxy(
        await SystemProxyService.resolveEffective(
          manualProxy: next.manual,
          followSystem: next.followSystem,
        ),
      );
    },
    fireImmediately: true,
  );
  ref.onDispose(pool.disposeAll);
  return pool;
});

/// 开流前刷新播放器代理（系统代理可能在运行中被 Clash / v2rayN 开关）
Future<void> refreshPlayerProxy(Ref ref) async {
  final settings = ref.read(settingsProvider);
  final proxy = await SystemProxyService.resolveEffective(
    manualProxy: settings.networkProxy,
    followSystem: settings.followSystemProxy,
  );
  ref.read(playerPoolProvider).setHttpProxy(proxy);
}

/// 媒体选择器服务
final mediaPickerProvider = Provider<MediaPickerService>((ref) {
  return MediaPickerService();
});

/// 网页视频解析服务（精准订阅解析器配置，修改收藏/布局/更新源等无关设置时不重建）
final webVideoResolverProvider = Provider<WebVideoResolver>((ref) {
  final cfg = ref.watch(
    settingsProvider.select(
      (s) => (
        enableYtDlp: s.enableYtDlp,
        ytDlpPath: s.ytDlpPath,
        cobaltApiUrl: s.cobaltApiUrl,
        cobaltApiKey: s.cobaltApiKey,
        videoQuality: s.videoQuality,
        preferOpenSourceResolvers: s.preferOpenSourceResolvers,
        networkProxy: s.networkProxy,
        followSystemProxy: s.followSystemProxy,
        ytDlpCookies: s.ytDlpCookies,
        cookieFilePath: s.cookieFilePath,
        pastedCookies: s.pastedCookies,
      ),
    ),
  );
  return WebVideoResolver.fromConfig(
    enableYtDlp: cfg.enableYtDlp,
    ytDlpPath: cfg.ytDlpPath,
    cobaltApiUrl: cfg.cobaltApiUrl,
    cobaltApiKey: cfg.cobaltApiKey,
    videoQuality: cfg.videoQuality,
    preferOpenSourceResolvers: cfg.preferOpenSourceResolvers,
    proxy: cfg.networkProxy,
    followSystemProxy: cfg.followSystemProxy,
    ytDlpCookies: cfg.ytDlpCookies,
    cookieFilePath: cfg.cookieFilePath,
    cookies: CookieStore.fromSources(
      filePath: cfg.cookieFilePath,
      fallbackYtDlpCookies: cfg.ytDlpCookies,
      pasted: cfg.pastedCookies,
    ),
  );
});

/// 持久化存储服务
final storageServiceProvider = Provider<StorageService>((ref) {
  return StorageService();
});

/// 全局音频策略管理
class AudioPolicyNotifier extends Notifier<AudioPolicy> {
  @override
  AudioPolicy build() => AudioPolicy.allActive;

  void setPolicy(AudioPolicy policy) {
    state = policy;
  }

  void togglePolicy() {
    state = state == AudioPolicy.allActive
        ? AudioPolicy.activeOnly
        : AudioPolicy.allActive;
  }
}

final audioPolicyProvider =
    NotifierProvider<AudioPolicyNotifier, AudioPolicy>(AudioPolicyNotifier.new);

/// 应用设置与收藏源状态管理
class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => const AppSettings();

  StorageService get _storage => ref.read(storageServiceProvider);

  Future<AppSettings> loadFromStorage() async {
    final loaded = await _storage.loadSettings();
    state = loaded;
    ref.read(audioPolicyProvider.notifier).setPolicy(loaded.defaultAudioPolicy);
    return loaded;
  }

  Future<void> setDefaultLayout(SplitLayoutType layout) async {
    state = state.copyWith(defaultLayout: layout);
    await _storage.saveSettings(state);
  }

  Future<void> setDefaultAudioPolicy(AudioPolicy policy) async {
    state = state.copyWith(defaultAudioPolicy: policy);
    ref.read(audioPolicyProvider.notifier).setPolicy(policy);
    await _storage.saveSettings(state);
  }

  Future<void> setBackgroundPolicy(BackgroundPolicy policy) async {
    state = state.copyWith(backgroundPolicy: policy);
    await _storage.saveSettings(state);
  }

  Future<void> setRememberLastSession(bool value) async {
    state = state.copyWith(rememberLastSession: value);
    await _storage.saveSettings(state);
    if (!value) {
      await _storage.clearSession();
    }
  }

  Future<void> addFavoriteSource(MediaItem item) async {
    final exists = state.favoriteSources.any((e) => e.uri == item.uri);
    if (exists) return;
    state = state.copyWith(
      favoriteSources: List<MediaItem>.unmodifiable([
        item,
        ...state.favoriteSources,
      ]),
    );
    await _storage.saveSettings(state);
  }

  Future<void> removeFavoriteSource(String uri) async {
    state = state.copyWith(
      favoriteSources: List<MediaItem>.unmodifiable(
        state.favoriteSources.where((e) => e.uri != uri),
      ),
    );
    await _storage.saveSettings(state);
  }

  Future<void> saveCustomGridTemplate(SavedGridTemplate template) async {
    state = state.copyWith(
      customGridTemplates: List<SavedGridTemplate>.unmodifiable([
        template,
        ...state.customGridTemplates.where((e) => e.id != template.id),
      ]),
    );
    await _storage.saveSettings(state);
  }

  Future<void> deleteCustomGridTemplate(String id) async {
    state = state.copyWith(
      customGridTemplates: List<SavedGridTemplate>.unmodifiable(
        state.customGridTemplates.where((e) => e.id != id),
      ),
    );
    await _storage.saveSettings(state);
  }

  Future<void> setDownloadDirectory(String? path) async {
    final trimmed = path?.trim();
    state = (trimmed == null || trimmed.isEmpty)
        ? state.copyWith(clearDownloadDirectory: true)
        : state.copyWith(downloadDirectory: trimmed);
    await _storage.saveSettings(state);
  }

  Future<void> setMaxConcurrentMobilePlayers(int limit) async {
    final normalized = limit == 0 ? 0 : limit.clamp(2, 6);
    state = state.copyWith(maxConcurrentMobilePlayers: normalized);
    await _storage.saveSettings(state);
  }

  Future<void> setEnableYtDlp(bool enabled) async {
    state = state.copyWith(enableYtDlp: enabled);
    await _storage.saveSettings(state);
  }

  Future<void> setYtDlpPath(String? path) async {
    final trimmed = path?.trim();
    state = (trimmed == null || trimmed.isEmpty)
        ? state.copyWith(clearYtDlpPath: true)
        : state.copyWith(ytDlpPath: trimmed);
    await _storage.saveSettings(state);
  }

  Future<void> setCobaltConfig({String? apiUrl, String? apiKey}) async {
    final trimmedUrl = apiUrl?.trim();
    final trimmedKey = apiKey?.trim();
    state = state.copyWith(
      cobaltApiUrl: (trimmedUrl != null && trimmedUrl.isNotEmpty)
          ? trimmedUrl
          : null,
      clearCobaltApiUrl: trimmedUrl == null || trimmedUrl.isEmpty,
      cobaltApiKey: (trimmedKey != null && trimmedKey.isNotEmpty)
          ? trimmedKey
          : null,
      clearCobaltApiKey: trimmedKey == null || trimmedKey.isEmpty,
    );
    await _storage.saveSettings(state);
  }

  Future<void> setPreferOpenSourceResolvers(bool prefer) async {
    state = state.copyWith(preferOpenSourceResolvers: prefer);
    await _storage.saveSettings(state);
  }

  /// 设置全局视频清晰度上限（默认 max = 最高可用）
  Future<void> setVideoQuality(VideoQualityPreference quality) async {
    if (state.videoQuality == quality) return;
    state = state.copyWith(videoQuality: quality);
    await _storage.saveSettings(state);
  }

  /// 设置网络代理（留空清除）；返回 false 表示格式非法未保存
  Future<bool> setNetworkProxy(String? proxy) async {
    final trimmed = proxy?.trim() ?? '';
    if (trimmed.isEmpty) {
      state = state.copyWith(clearNetworkProxy: true);
      await _storage.saveSettings(state);
      return true;
    }
    final normalized = ResolverHttpHelper.normalizeProxy(trimmed);
    if (normalized == null) return false;
    state = state.copyWith(networkProxy: normalized);
    await _storage.saveSettings(state);
    return true;
  }

  Future<void> setFollowSystemProxy(bool follow) async {
    state = state.copyWith(followSystemProxy: follow);
    await _storage.saveSettings(state);
  }

  Future<void> setYtDlpCookies(String? cookies) async {
    final trimmed = cookies?.trim();
    state = (trimmed == null || trimmed.isEmpty)
        ? state.copyWith(clearYtDlpCookies: true)
        : state.copyWith(ytDlpCookies: trimmed);
    await _storage.saveSettings(state);
  }

  Future<void> setCookieFilePath(String? path) async {
    final trimmed = path?.trim();
    state = (trimmed == null || trimmed.isEmpty)
        ? state.copyWith(clearCookieFilePath: true)
        : state.copyWith(cookieFilePath: trimmed);
    await _storage.saveSettings(state);
  }

  /// 新增 / 修改某个站点的粘贴 Cookie（domain 如 bilibili.com，raw 如 SESSDATA=...; bili_jct=...）
  Future<void> setPastedCookie(String domain, String rawCookie) async {
    final normalized = domain
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^\.+'), '');
    final raw = rawCookie.trim();
    if (normalized.isEmpty || raw.isEmpty) return;
    final next = Map<String, String>.from(state.pastedCookies);
    next[normalized] = raw;
    state = state.copyWith(pastedCookies: Map<String, String>.unmodifiable(next));
    await _storage.saveSettings(state);
  }

  Future<void> removePastedCookie(String domain) async {
    final normalized = domain
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^\.+'), '');
    if (!state.pastedCookies.containsKey(normalized)) return;
    final next = Map<String, String>.from(state.pastedCookies)..remove(normalized);
    state = state.copyWith(pastedCookies: Map<String, String>.unmodifiable(next));
    await _storage.saveSettings(state);
  }

  Future<void> clearCookies() async {
    state = state.copyWith(
      clearCookieFilePath: true,
      pastedCookies: const {},
    );
    await _storage.saveSettings(state);
  }

  Future<void> setUpdateConfig({
    String? mirrorBaseUrl,
    int? probeTimeoutMs,
    UpdateProbeMode? probeMode,
  }) async {
    final trimmedMirror = mirrorBaseUrl?.trim();
    state = state.copyWith(
      updateMirrorBaseUrl: (trimmedMirror != null && trimmedMirror.isNotEmpty)
          ? trimmedMirror
          : AppUpdateConfig.defaultMirrorBaseUrl,
      updateProbeTimeoutMs: probeTimeoutMs?.clamp(1000, 15000),
      updateProbeMode: probeMode,
    );
    await _storage.saveSettings(state);
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
