import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/app_update_info.dart';
import '../core/services/app_update_service.dart';
import '../core/services/download_service.dart';
import 'settings_provider.dart';

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  return AppUpdateService();
});

/// 应用更新完整状态快照
class UpdateState {
  const UpdateState({
    this.currentVersion,
    this.status = UpdateStatus.idle,
    this.updateInfo,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.downloadedFilePath,
    this.downloadRouteUsed,
    this.statusMessage,
    this.errorMessage,
  });

  final SemVer? currentVersion;
  final UpdateStatus status;
  final AppUpdateInfo? updateInfo;
  final int downloadedBytes;
  final int totalBytes;
  final String? downloadedFilePath;
  final UpdateRoute? downloadRouteUsed;
  final String? statusMessage;
  final String? errorMessage;

  double? get downloadProgress {
    if (totalBytes <= 0) return null;
    return (downloadedBytes / totalBytes).clamp(0.0, 1.0);
  }

  UpdateState copyWith({
    SemVer? currentVersion,
    UpdateStatus? status,
    AppUpdateInfo? updateInfo,
    int? downloadedBytes,
    int? totalBytes,
    String? downloadedFilePath,
    bool clearDownloadedFile = false,
    UpdateRoute? downloadRouteUsed,
    String? statusMessage,
    bool clearStatusMessage = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return UpdateState(
      currentVersion: currentVersion ?? this.currentVersion,
      status: status ?? this.status,
      updateInfo: updateInfo ?? this.updateInfo,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedFilePath: clearDownloadedFile
          ? null
          : (downloadedFilePath ?? this.downloadedFilePath),
      downloadRouteUsed: downloadRouteUsed ?? this.downloadRouteUsed,
      statusMessage: clearStatusMessage
          ? null
          : (statusMessage ?? this.statusMessage),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// 应用版本读取、网络自适应更新检查与下载安装状态机
class UpdateNotifier extends Notifier<UpdateState> {
  DownloadCancelToken? _cancelToken;

  @override
  UpdateState build() {
    ref.onDispose(() {
      _cancelToken?.cancel();
      _cancelToken = null;
    });
    return const UpdateState();
  }

  AppUpdateService get _service => ref.read(appUpdateServiceProvider);

  AppUpdateConfig _currentConfig() {
    final settings = ref.read(settingsProvider);
    return AppUpdateConfig(
      mirrorBaseUrl: settings.updateMirrorBaseUrl,
      probeTimeoutMs: settings.updateProbeTimeoutMs,
      probeMode: settings.updateProbeMode,
    );
  }

  Future<SemVer> ensureCurrentVersionLoaded() async {
    final existing = state.currentVersion;
    if (existing != null) return existing;
    final ver = await _service.getCurrentVersion();
    state = state.copyWith(currentVersion: ver);
    return ver;
  }

  Future<void> checkForUpdates() async {
    if (state.status == UpdateStatus.checking ||
        state.status == UpdateStatus.downloading) {
      return;
    }

    final current = await ensureCurrentVersionLoaded();
    state = state.copyWith(
      status: UpdateStatus.checking,
      clearError: true,
      clearStatusMessage: true,
    );

    try {
      final info = await _service.checkForUpdates(
        currentVersion: current,
        config: _currentConfig(),
      );
      state = state.copyWith(
        status: info.hasUpdate ? UpdateStatus.available : UpdateStatus.upToDate,
        updateInfo: info,
        clearError: true,
        clearDownloadedFile: true,
      );
    } catch (e) {
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> downloadUpdate() async {
    final info = state.updateInfo;
    final asset = info?.platformAsset;
    if (info == null || asset == null) {
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: '当前平台未找到可直接下载的安装产物，请打开 Release 页面手动获取',
      );
      return;
    }

    _cancelToken?.cancel();
    final token = DownloadCancelToken();
    _cancelToken = token;

    state = state.copyWith(
      status: UpdateStatus.downloading,
      downloadedBytes: 0,
      totalBytes: asset.sizeBytes,
      clearError: true,
      clearStatusMessage: true,
    );

    try {
      final result = await _service.downloadAsset(
        asset: asset,
        config: _currentConfig(),
        preferredRoute: info.routeUsed,
        cancelToken: token,
        onProgress: (received, total) {
          state = state.copyWith(
            downloadedBytes: received,
            totalBytes: total,
          );
        },
      );
      state = state.copyWith(
        status: UpdateStatus.readyToInstall,
        downloadedFilePath: result.filePath,
        downloadRouteUsed: result.routeUsed,
        statusMessage: '下载完成（通过${result.routeUsed.label}）',
        clearError: true,
      );
    } catch (e) {
      if (token.isCancelled) {
        state = state.copyWith(
          status: UpdateStatus.available,
          statusMessage: '已取消下载',
          clearError: true,
        );
      } else {
        state = state.copyWith(
          status: UpdateStatus.error,
          errorMessage: e.toString(),
        );
      }
    } finally {
      if (identical(_cancelToken, token)) {
        _cancelToken = null;
      }
    }
  }

  void cancelDownload() {
    _cancelToken?.cancel();
  }

  Future<void> installDownloadedUpdate() async {
    final path = state.downloadedFilePath;
    if (path == null) return;
    state = state.copyWith(status: UpdateStatus.installing, clearError: true);
    final res = await _service.installDownloadedFile(path);
    if (res.launched) {
      state = state.copyWith(
        status: UpdateStatus.readyToInstall,
        statusMessage: res.message,
      );
    } else {
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: res.message,
      );
    }
  }

  Future<bool> openReleasePage() async {
    final url = state.updateInfo?.htmlUrl ?? _currentConfig().releasesPageUrl;
    return _service.openExternalUrl(url);
  }

  /// 生成当前平台下载直链（iOS 可复制供 Sideloadly / AltStore 下载）
  String? resolveAssetDownloadUrl() {
    final info = state.updateInfo;
    final asset = info?.platformAsset;
    if (info == null || asset == null) return null;
    if (info.routeUsed == UpdateRoute.mirror) {
      return AppUpdateService.buildMirrorUrl(
        asset.downloadUrl,
        _currentConfig().mirrorBaseUrl,
      );
    }
    return asset.downloadUrl;
  }
}

final updateProvider =
    NotifierProvider<UpdateNotifier, UpdateState>(UpdateNotifier.new);
