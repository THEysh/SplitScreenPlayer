import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/models/app_settings.dart';
import '../core/models/layout_state.dart';
import '../core/models/media_item.dart';
import '../core/models/media_quality_option.dart';
import '../core/models/slot_state.dart';
import '../core/services/platform_actions_service.dart';
import '../core/services/player_pool_service.dart';
import 'layout_provider.dart';
import 'settings_provider.dart';

/// 当移动端同时播放路数超出上限时，返回应自动暂停的最早非激活槽位；未超限返回 null
int? findSlotToPauseForConcurrencyLimit({
  required List<int> playingOrder,
  required int activeSlotId,
  required int maxConcurrent,
}) {
  if (maxConcurrent <= 0 || playingOrder.length <= maxConcurrent) {
    return null;
  }
  for (final slotId in playingOrder) {
    if (slotId != activeSlotId) return slotId;
  }
  return playingOrder.first;
}

/// 计算指定槽位实际下发给 libmpv 的音量值（0.0 ~ 100.0）
double calculateEffectiveVolume({
  required SlotState slot,
  required AudioPolicy audioPolicy,
  required int activeSlotId,
}) {
  if (audioPolicy == AudioPolicy.activeOnly && slot.slotId != activeSlotId) {
    return 0.0;
  }
  if (slot.isMuted) {
    return 0.0;
  }
  return slot.userVolume.clamp(0.0, 100.0);
}

/// 播放完成时计算下一首目标索引；返回 null 表示播完停止，返回 currentIndex 表示重播当前项
int? resolveNextIndexAfterCompletion(SlotState slot) {
  if (slot.playlist.isEmpty || slot.currentIndex < 0) return null;
  return switch (slot.loopMode) {
    PlaylistLoopMode.single => slot.currentIndex,
    PlaylistLoopMode.sequentialLoop =>
      (slot.currentIndex + 1) % slot.playlist.length,
    PlaylistLoopMode.none =>
      slot.currentIndex + 1 < slot.playlist.length ? slot.currentIndex + 1 : null,
  };
}

/// 统一管理多路固定槽位的播放状态、队列调度、字幕/倍速/截图、事件订阅与多路音频混音
class SlotsNotifier extends Notifier<List<SlotState>> {
  final Map<int, List<StreamSubscription<dynamic>>> _subscriptions = {};
  final Map<int, int> _openGeneration = {};
  final Map<int, String?> _lastResolverName = {};
  final Map<int, bool> _stageCFallbackUsed = {};
  final Set<int> _iosBgVideoDisabledSlots = {};
  final List<int> _playingLruOrder = [];
  Timer? _sessionSaveTimer;
  bool _initialized = false;

  int _bumpGeneration(int slotId) {
    final next = (_openGeneration[slotId] ?? 0) + 1;
    _openGeneration[slotId] = next;
    return next;
  }

  @override
  List<SlotState> build() {
    ref.onDispose(() {
      _sessionSaveTimer?.cancel();
      _cancelAllSubscriptions();
      PlatformActionsService.setRemoteAudioCommandHandler(null);
    });
    PlatformActionsService.setRemoteAudioCommandHandler(_handleRemoteAudioCommand);

    // 音频策略切换时，立即重新计算并下发所有槽位音量
    ref.listen<AudioPolicy>(audioPolicyProvider, (_, _) {
      _syncAllVolumes();
    });

    // 激活窗口或布局变更时，同步音频、彻底销毁因缩窗而被移除的槽位并持久化会话（单窗全屏不触发销毁）
    ref.listen<LayoutState>(layoutProvider, (previous, next) {
      if (previous?.activeSlotId != next.activeSlotId) {
        _syncAllVolumes();
      }
      if (previous != null &&
          (previous.layoutType != next.layoutType ||
              previous.gridCells != next.gridCells)) {
        final nextLayoutSlots = next.layoutSlotIds.toSet();
        for (final prevSlot in previous.layoutSlotIds) {
          if (!nextLayoutSlots.contains(prevSlot) &&
              (state[prevSlot].hasMedia || _pool.getSlotOrNull(prevSlot) != null)) {
            clearSlot(prevSlot);
          }
        }
      }
      _scheduleSessionSave();
    });

    return List<SlotState>.unmodifiable(
      List<SlotState>.generate(
        PlayerPoolService.slotCount,
        (index) => SlotState(slotId: index),
      ),
    );
  }

  PlayerPoolService get _pool => ref.read(playerPoolProvider);

  /// 应用启动时加载设置与上次会话（只恢复列表与暂停态，不自动外放声音）
  Future<void> initializeFromStorage() async {
    if (_initialized) return;
    _initialized = true;

    final settings =
        await ref.read(settingsProvider.notifier).loadFromStorage();
    final layoutNotifier = ref.read(layoutProvider.notifier);

    if (!settings.rememberLastSession) {
      layoutNotifier.setLayoutType(settings.defaultLayout);
      return;
    }

    final snapshot = await ref.read(storageServiceProvider).loadSession();
    if (snapshot == null) {
      layoutNotifier.setLayoutType(settings.defaultLayout);
      return;
    }

    layoutNotifier.restoreFromSession(snapshot);

    final restoreFutures = <Future<void>>[];

    for (final saved in snapshot.slots) {
      if (saved.slotId < 0 || saved.slotId >= PlayerPoolService.slotCount) {
        continue;
      }
      final validItems = <MediaItem>[];
      for (final item in saved.playlist) {
        if (item.sourceType == MediaSourceType.localFile ||
            item.sourceType == MediaSourceType.gallery) {
          if (await File(item.uri).exists()) {
            validItems.add(item);
          }
        } else if (item.uri.isNotEmpty) {
          validItems.add(item);
        }
      }

      final nextIndex = validItems.isEmpty
          ? -1
          : saved.currentIndex.clamp(0, validItems.length - 1);

      _updateSlot(
        saved.slotId,
        (slot) => slot.copyWith(
          playlist: List<MediaItem>.unmodifiable(validItems),
          currentIndex: nextIndex,
          loopMode: saved.loopMode,
          userVolume: saved.userVolume,
          isMuted: saved.isMuted,
        ),
      );

      if (nextIndex >= 0) {
        restoreFutures.add(
          _openAtIndex(
            slotId: saved.slotId,
            playlist: List<MediaItem>.unmodifiable(validItems),
            index: nextIndex,
            autoPlay: false,
            activateSlot: false,
          ),
        );
      }
    }

    if (restoreFutures.isNotEmpty) {
      await Future.wait(restoreFutures);
    }
  }

  /// 为指定槽位替换并播放新视频源
  Future<void> openMedia(
    int slotId,
    MediaItem item, {
    bool activateSlot = true,
  }) async {
    await _openAtIndex(
      slotId: slotId,
      playlist: [item],
      index: 0,
      autoPlay: true,
      activateSlot: activateSlot,
    );
  }

  /// 向指定槽位的播放队列追加一个或多个视频
  Future<void> enqueueMedia(
    int slotId,
    List<MediaItem> items, {
    bool playIfEmpty = true,
  }) async {
    if (items.isEmpty) return;
    final slot = state[slotId];
    final nextList = List<MediaItem>.unmodifiable([...slot.playlist, ...items]);

    if (!slot.hasMedia && playIfEmpty) {
      await _openAtIndex(
        slotId: slotId,
        playlist: nextList,
        index: 0,
        autoPlay: true,
      );
    } else {
      _updateSlot(slotId, (s) => s.copyWith(playlist: nextList));
      _scheduleSessionSave();
    }
  }

  /// 手动关闭当前窗口的错误提示框
  void clearError(int slotId) {
    if (state[slotId].errorMessage == null) return;
    _updateSlot(slotId, (slot) => slot.copyWith(clearError: true));
  }

  /// 重新加载当前槽位媒体（直播流直接拉取最新流；点播视频自动记住当前进度断点续播）
  Future<void> reloadCurrent(int slotId) async {
    final slot = state[slotId];
    if (!slot.hasMedia) return;
    final isLive = slot.currentMedia?.isLive ?? false;
    final currentPos = isLive
        ? null
        : _pool.getSlotOrNull(slotId)?.player.state.position;
    await _openAtIndex(
      slotId: slotId,
      playlist: slot.playlist,
      index: slot.currentIndex,
      autoPlay: true,
      activateSlot: false,
      resumePosition: currentPos,
    );
  }

  /// 切换到队列中的指定索引
  Future<void> playIndex(int slotId, int index) async {
    final slot = state[slotId];
    if (index < 0 || index >= slot.playlist.length) return;
    await _openAtIndex(
      slotId: slotId,
      playlist: slot.playlist,
      index: index,
      autoPlay: true,
    );
  }

  /// 播放队列中的下一个视频
  Future<void> playNext(int slotId) async {
    final slot = state[slotId];
    if (slot.playlist.isEmpty) return;
    if (slot.currentIndex + 1 < slot.playlist.length) {
      await playIndex(slotId, slot.currentIndex + 1);
    } else if (slot.loopMode == PlaylistLoopMode.sequentialLoop) {
      await playIndex(slotId, 0);
    }
  }

  /// 播放队列中的上一个视频
  Future<void> playPrevious(int slotId) async {
    final slot = state[slotId];
    if (slot.playlist.isEmpty) return;
    if (slot.currentIndex > 0) {
      await playIndex(slotId, slot.currentIndex - 1);
    } else if (slot.loopMode == PlaylistLoopMode.sequentialLoop) {
      await playIndex(slotId, slot.playlist.length - 1);
    }
  }

  /// 从队列中移除指定项
  Future<void> removeFromPlaylist(int slotId, int index) async {
    final slot = state[slotId];
    if (index < 0 || index >= slot.playlist.length) return;

    final nextList = List<MediaItem>.from(slot.playlist)..removeAt(index);
    if (nextList.isEmpty) {
      await clearSlot(slotId);
      return;
    }

    if (index == slot.currentIndex) {
      final nextIndex = index.clamp(0, nextList.length - 1);
      await _openAtIndex(
        slotId: slotId,
        playlist: List<MediaItem>.unmodifiable(nextList),
        index: nextIndex,
        autoPlay: slot.isPlaying,
      );
    } else {
      final adjustedIndex =
          index < slot.currentIndex ? slot.currentIndex - 1 : slot.currentIndex;
      _updateSlot(
        slotId,
        (s) => s.copyWith(
          playlist: List<MediaItem>.unmodifiable(nextList),
          currentIndex: adjustedIndex,
        ),
      );
      _scheduleSessionSave();
    }
  }

  void cycleLoopMode(int slotId) {
    _updateSlot(slotId, (slot) => slot.copyWith(loopMode: slot.loopMode.next));
    _scheduleSessionSave();
  }

  void setLoopMode(int slotId, PlaylistLoopMode mode) {
    _updateSlot(slotId, (slot) => slot.copyWith(loopMode: mode));
    _scheduleSessionSave();
  }

  Future<void> playOrPause(int slotId) async {
    final slot = state[slotId];
    if (!slot.hasMedia) return;
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null) return;
    await instance.player.playOrPause();
  }

  Future<void> play(int slotId) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null || !state[slotId].hasMedia) return;
    await instance.player.play();
  }

  Future<void> pause(int slotId) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null) return;
    await instance.player.pause();
  }

  Future<void> pauseAll() async {
    for (var i = 0; i < state.length; i++) {
      await pause(i);
    }
  }

  /// 响应 App 切后台策略
  Future<void> handleAppPaused() async {
    final bgPolicy = ref.read(settingsProvider).backgroundPolicy;
    if (bgPolicy == BackgroundPolicy.pauseAll) {
      await pauseAll();
      return;
    }
    // 移动端（iOS / Android）切后台保持播放：
    // 停用视频轨渲染（vid=no）防止 GPU/Surface 销毁挂起，并启动原生后台保活（iOS 音频会话 / Android 前台服务）
    if (PlatformActionsService.isMobile) {
      String? activeTitle;
      final activeSlotId = ref.read(layoutProvider).activeSlotId;
      var newlyDisabled = false;
      for (var i = 0; i < state.length; i++) {
        final slot = state[i];
        if (!slot.isPlaying || !slot.hasMedia) continue;
        if (_iosBgVideoDisabledSlots.contains(i)) continue;
        final instance = _pool.getSlotOrNull(i);
        if (instance == null) continue;
        await PlayerPoolService.setVideoTrackEnabled(
          instance.player,
          enabled: false,
        );
        _iosBgVideoDisabledSlots.add(i);
        newlyDisabled = true;
        if (i == activeSlotId || activeTitle == null) {
          activeTitle = slot.currentMedia?.title;
        }
      }
      if (newlyDisabled) {
        await PlatformActionsService.prepareMobileBackgroundAudio(
          title: activeTitle ?? 'SplitScreenPlayer',
        );
      }
    }
  }

  /// 响应 App 回到前台：恢复此前在移动端后台临时关闭的视频轨渲染并停止保活通知
  Future<void> handleAppResumed() async {
    if (_iosBgVideoDisabledSlots.isEmpty) return;
    final toRestore = _iosBgVideoDisabledSlots.toList(growable: false);
    _iosBgVideoDisabledSlots.clear();
    for (final slotId in toRestore) {
      final instance = _pool.getSlotOrNull(slotId);
      if (instance != null) {
        await PlayerPoolService.setVideoTrackEnabled(
          instance.player,
          enabled: true,
        );
      }
    }
    await PlatformActionsService.clearMobileBackgroundAudio();
  }

  Future<void> _handleRemoteAudioCommand(String command) async {
    final activeSlotId = ref.read(layoutProvider).activeSlotId;
    if (command == 'pause') {
      await pauseAll();
    } else if (command == 'play') {
      final targets = _iosBgVideoDisabledSlots.isNotEmpty
          ? _iosBgVideoDisabledSlots.toList(growable: false)
          : [activeSlotId];
      for (final id in targets) {
        if (state[id].hasMedia) await play(id);
      }
    } else if (command == 'toggle') {
      final anyPlaying = state.any((s) => s.isPlaying);
      if (anyPlaying) {
        await pauseAll();
      } else if (state[activeSlotId].hasMedia) {
        await play(activeSlotId);
      }
    }
  }

  Future<void> seek(int slotId, Duration position) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null || !state[slotId].hasMedia) return;
    final duration = instance.player.state.duration;
    final clamped = position < Duration.zero
        ? Duration.zero
        : (duration > Duration.zero && position > duration
            ? duration
            : position);
    await instance.player.seek(clamped);
  }

  Future<void> seekRelative(int slotId, Duration delta) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null || !state[slotId].hasMedia) return;
    final current = instance.player.state.position;
    await seek(slotId, current + delta);
  }

  /// 调节倍速（0.5x ~ 2.0x）
  Future<void> setPlaybackRate(int slotId, double rate) async {
    final clamped = rate.clamp(0.25, 3.0);
    _updateSlot(slotId, (slot) => slot.copyWith(playbackRate: clamped));
    final instance = _pool.getSlotOrNull(slotId);
    if (instance != null) {
      await instance.player.setRate(clamped);
    }
  }

  /// 临时倍速快进（如长按画面/方向键 2.0x），传 null 时自动恢复槽位原定倍速
  Future<void> setTemporaryRate(int slotId, double? temporaryRate) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null) return;
    final target = temporaryRate != null
        ? temporaryRate.clamp(0.25, 3.0)
        : state[slotId].playbackRate;
    await instance.player.setRate(target);
  }

  /// 切换画面比例适配（适应 / 裁剪 / 拉伸）
  void cycleAspectFit(int slotId) {
    _updateSlot(slotId, (slot) => slot.copyWith(fit: slot.fit.next));
  }

  /// 顺时针旋转当前窗口画面 90°（0° → 90° → 180° → 270° → 0°）
  void rotateClockwise(int slotId) {
    _updateSlot(
      slotId,
      (slot) => slot.copyWith(
        rotationQuarterTurns: (slot.rotationQuarterTurns + 1) % 4,
      ),
    );
  }

  void setAspectFit(int slotId, VideoAspectFit fit) {
    _updateSlot(slotId, (slot) => slot.copyWith(fit: fit));
  }

  /// 选择内嵌字幕轨
  Future<void> selectSubtitleTrack(int slotId, SubtitleTrack track) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null) return;
    await instance.player.setSubtitleTrack(track);
    _updateSlot(
      slotId,
      (slot) => slot.copyWith(
        activeSubtitleTrack: track,
        clearExternalSubtitle: true,
      ),
    );
  }

  /// 关闭字幕
  Future<void> disableSubtitle(int slotId) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null) return;
    await instance.player.setSubtitleTrack(SubtitleTrack.no());
    _updateSlot(
      slotId,
      (slot) => slot.copyWith(
        clearActiveSubtitle: true,
        clearExternalSubtitle: true,
      ),
    );
  }

  /// 加载外挂字幕文件（.srt / .ass / .vtt 等）
  Future<void> loadExternalSubtitle(
    int slotId,
    String path,
    String displayName,
  ) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null) return;
    final track = SubtitleTrack.uri(path, title: displayName);
    await instance.player.setSubtitleTrack(track);
    _updateSlot(
      slotId,
      (slot) => slot.copyWith(
        activeSubtitleTrack: track,
        externalSubtitleName: displayName,
      ),
    );
  }

  /// 对指定窗口执行视频帧截图并保存为 PNG 文件，返回保存路径
  Future<String?> captureScreenshot(int slotId) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null || !state[slotId].hasMedia) return null;
    try {
      final bytes = await instance.player.screenshot();
      if (bytes == null || bytes.isEmpty) return null;

      final dir = _resolveScreenshotDirectory();
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final ts = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final file = File(
        '${dir.path}${Platform.pathSeparator}slot${slotId + 1}_$ts.png',
      );
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// 调节单个窗口的独立音量（0 ~ 100）
  Future<void> setVolume(int slotId, double volume) async {
    final clamped = volume.clamp(0.0, 100.0);
    _updateSlot(
      slotId,
      (slot) => slot.copyWith(
        userVolume: clamped,
        isMuted: clamped == 0.0,
      ),
    );
    await _applyEffectiveVolume(slotId);
    _scheduleSessionSave();
  }

  /// 切换单个窗口的独立静音状态
  Future<void> toggleMute(int slotId) async {
    _updateSlot(
      slotId,
      (slot) => slot.copyWith(isMuted: !slot.isMuted),
    );
    await _applyEffectiveVolume(slotId);
    _scheduleSessionSave();
  }

  /// 一键静音其他窗口（Solo 当前激活窗口）
  Future<void> soloSlot(int targetSlotId) async {
    state = List<SlotState>.unmodifiable([
      for (final slot in state)
        slot.copyWith(isMuted: slot.slotId != targetSlotId),
    ]);
    await _syncAllVolumes();
    _scheduleSessionSave();
  }

  /// 取消所有窗口静音
  Future<void> unmuteAll() async {
    state = List<SlotState>.unmodifiable([
      for (final slot in state) slot.copyWith(isMuted: false),
    ]);
    await _syncAllVolumes();
    _scheduleSessionSave();
  }

  /// 关闭并清空某个窗口的视频源（同时使进行中的异步解析失效并释放底层 libmpv 与 GPU 纹理）
  Future<void> clearSlot(int slotId) async {
    _bumpGeneration(slotId);
    _playingLruOrder.remove(slotId);
    final subs = _subscriptions.remove(slotId);
    if (subs != null) {
      for (final sub in subs) {
        await sub.cancel();
      }
    }
    await _pool.disposeSlot(slotId);
    _updateSlot(
      slotId,
      (slot) => slot.copyWith(
        playlist: const [],
        currentIndex: -1,
        isPlaying: false,
        isBuffering: false,
        subtitleTracks: const [],
        clearActiveSubtitle: true,
        clearExternalSubtitle: true,
        clearError: true,
      ),
    );
    _syncWakelock();
    _scheduleSessionSave();
  }

  Future<void> _openAtIndex({
    required int slotId,
    required List<MediaItem> playlist,
    required int index,
    required bool autoPlay,
    bool activateSlot = true,
    Duration? resumePosition,
    Set<String> excludeResolvers = const {},
  }) async {
    final generation = _bumpGeneration(slotId);
    _stageCFallbackUsed[slotId] = excludeResolvers.isNotEmpty;
    _lastResolverName[slotId] = null;
    // 开流前刷新播放器代理：系统代理可能刚被 Clash / v2rayN 开关，且探测结果有短缓存
    await refreshPlayerProxy(ref);
    if (_openGeneration[slotId] != generation) return;
    final item = playlist[index];
    final instance = _pool.ensureSlot(slotId);
    _bindPlayerStreamsIfNeeded(slotId, instance);

    _updateSlot(
      slotId,
      (slot) => slot.copyWith(
        playlist: List<MediaItem>.unmodifiable(playlist),
        currentIndex: index,
        isBuffering: true,
        subtitleTracks: const [],
        clearActiveSubtitle: true,
        clearExternalSubtitle: true,
        clearError: true,
      ),
    );

    if (activateSlot) {
      ref.read(layoutProvider.notifier).setActiveSlot(slotId);
    }

    var playUrl = item.uri;
    var headers = item.httpHeaders;
    final resolver = ref.read(webVideoResolverProvider);
    String? audioUrl;
    var qualities = const <MediaQualityOption>[];
    String? activeQualityLabel;

    if (resolver.canResolve(item.uri)) {
      try {
        final resolved = await resolver.resolve(
          item.uri,
          excludeResolvers: excludeResolvers,
        );
        // 若解析期间该槽位已被切源或关闭，立即丢弃过期结果防止竞态覆盖
        if (_openGeneration[slotId] != generation) return;

        _lastResolverName[slotId] = resolved.resolverName;
        playUrl = resolved.url;
        headers = resolved.httpHeaders;
        audioUrl = resolved.audioUrl;
        qualities = resolved.qualities;
        activeQualityLabel = resolved.activeQualityLabel;

        // 用解析出的真实标题与直播状态更新展示（保留原始网页链接以便收藏/重启时重新获取未过期直链）
        if ((resolved.title.isNotEmpty || resolved.isLive) &&
            index < state[slotId].playlist.length &&
            state[slotId].playlist[index].id == item.id) {
          final updatedList = List<MediaItem>.from(state[slotId].playlist);
          updatedList[index] = updatedList[index].copyWith(
            title: resolved.title.isNotEmpty ? resolved.title : null,
            isLive: resolved.isLive || updatedList[index].isLive,
          );
          _updateSlot(
            slotId,
            (slot) => slot.copyWith(
              playlist: List<MediaItem>.unmodifiable(updatedList),
            ),
          );
        }
      } catch (e) {
        if (_openGeneration[slotId] != generation) return;
        _updateSlot(
          slotId,
          (slot) => slot.copyWith(
            isBuffering: false,
            errorMessage: '链接解析失败：$e',
          ),
        );
        return;
      }
    }

    if (_openGeneration[slotId] != generation) return;

    _updateSlot(
      slotId,
      (slot) => slot.copyWith(
        qualityOptions: List<MediaQualityOption>.unmodifiable(qualities),
        activeQualityLabel: activeQualityLabel,
        clearActiveQuality: activeQualityLabel == null,
        activeHttpHeaders: headers,
      ),
    );

    await _applyEffectiveVolume(slotId);
    await instance.player.setRate(state[slotId].playbackRate);
    await PlayerPoolService.setExternalAudio(instance.player, audioUrl);
    final startPos = (resumePosition != null &&
            resumePosition > const Duration(seconds: 2) &&
            !(state[slotId].currentMedia?.isLive ?? false))
        ? resumePosition
        : null;
    await instance.player.open(
      Media(
        playUrl,
        httpHeaders: headers.isEmpty ? null : headers,
        start: startPos,
      ),
      play: autoPlay,
    );
    if (_openGeneration[slotId] != generation) return;
    await _applyEffectiveVolume(slotId);
    _scheduleSessionSave();
  }

  /// 在播放器右下角无缝切换清晰度（第一类源直接秒切，第二类源按需重签；点播自动保留进度续播）
  Future<void> switchQuality(int slotId, MediaQualityOption option) async {
    final slot = state[slotId];
    final current = slot.currentMedia;
    final instance = _pool.getSlotOrNull(slotId);
    if (current == null || instance == null) return;

    final generation = (_openGeneration[slotId] ?? 0) + 1;
    _openGeneration[slotId] = generation;
    final resumePos = current.isLive ? Duration.zero : instance.player.state.position;
    final wasPlaying = slot.isPlaying;

    _updateSlot(
      slotId,
      (s) => s.copyWith(
        isBuffering: true,
        activeQualityLabel: option.label,
        clearError: true,
      ),
    );

    var targetUrl = option.videoUrl;
    var targetAudio = option.audioUrl;
    var headers = slot.activeHttpHeaders;

    if (!option.hasDirectStream && option.qualityKey != null) {
      try {
        final resolved = await ref.read(webVideoResolverProvider).resolve(
              current.uri,
              preferredQualityKey: option.qualityKey,
            );
        if (_openGeneration[slotId] != generation) return;
        targetUrl = resolved.url;
        targetAudio = resolved.audioUrl;
        headers = resolved.httpHeaders;
      } catch (e) {
        if (_openGeneration[slotId] != generation) return;
        _updateSlot(
          slotId,
          (s) => s.copyWith(isBuffering: false, errorMessage: '切换清晰度失败：$e'),
        );
        return;
      }
    }

    if (targetUrl == null || targetUrl.isEmpty) return;
    if (_openGeneration[slotId] != generation) return;

    await PlayerPoolService.setExternalAudio(instance.player, targetAudio);
    await instance.player.open(
      Media(
        targetUrl,
        httpHeaders: headers.isEmpty ? null : headers,
        start: resumePos > const Duration(seconds: 1) ? resumePos : null,
      ),
      play: wasPlaying,
    );
    if (_openGeneration[slotId] != generation) return;
    await instance.player.setRate(state[slotId].playbackRate);
    await _applyEffectiveVolume(slotId);
  }

  void _bindPlayerStreamsIfNeeded(int slotId, PlayerSlotInstance instance) {
    if (_subscriptions.containsKey(slotId)) return;
    final player = instance.player;
    Duration? errorRecordedPos;
    _subscriptions[slotId] = [
      player.stream.playing.listen((playing) {
        final current = state[slotId];
        if (current.isPlaying == playing &&
            (!playing || current.errorMessage == null)) {
          return;
        }
        if (playing) errorRecordedPos = null;
        _updateSlot(
          slotId,
          (slot) => slot.copyWith(
            isPlaying: playing,
            clearError: playing,
          ),
        );
        _onSlotPlayingChanged(slotId, playing);
        _syncWakelock();
      }),
      player.stream.position.listen((pos) {
        // 仅在存在错误提示时检查：若画面已恢复正常推进 ≥500ms，自动消除残留黑框
        final current = state[slotId];
        if (current.errorMessage == null || !current.isPlaying) return;
        final base = errorRecordedPos ?? Duration.zero;
        if ((pos - base).abs() >= const Duration(milliseconds: 500)) {
          errorRecordedPos = null;
          _updateSlot(slotId, (slot) => slot.copyWith(clearError: true));
        }
      }),
      player.stream.buffering.listen((buffering) {
        if (state[slotId].isBuffering == buffering) return;
        _updateSlot(slotId, (slot) => slot.copyWith(isBuffering: buffering));
      }),
      player.stream.tracks.listen((tracks) {
        final realSubtitles = tracks.subtitle
            .where((t) => t.id != 'auto' && t.id != 'no')
            .toList(growable: false);
        _updateSlot(
          slotId,
          (slot) => slot.copyWith(subtitleTracks: realSubtitles),
        );
      }),
      player.stream.track.listen((track) {
        final sub = track.subtitle;
        if (sub.id == 'no') {
          _updateSlot(slotId, (slot) => slot.copyWith(clearActiveSubtitle: true));
        } else if (sub.id != 'auto') {
          _updateSlot(slotId, (slot) => slot.copyWith(activeSubtitleTrack: sub));
        }
      }),
      player.stream.completed.listen((completed) {
        if (!completed) return;
        _onPlaybackCompleted(slotId);
      }),
      player.stream.error.listen((error) {
        final lower = error.toLowerCase();
        // 忽略 libmpv 非致命日志（大体积网络 MKV 缓存提示、无可用音频设备时降级静音播放），避免误遮挡正常画面
        if (error.isEmpty ||
            lower.contains('failed to create file cache') ||
            lower.contains('property not found') ||
            lower.contains('could not open/initialize audio device') ||
            lower.contains('no audio output driver') ||
            lower.contains('audio: no sound')) {
          return;
        }
        // 阶段 C 起播失败自动降级：尚未出画面前遇拉流/格式报错，自动跳过当前引擎切下一解析器（每槽最多 1 次）
        if (_tryStageCAutoFallback(slotId, lower, player.state.position)) {
          return;
        }
        errorRecordedPos = player.state.position;
        _updateSlot(
          slotId,
          (slot) => slot.copyWith(
            errorMessage: error,
            isBuffering: false,
          ),
        );
      }),
    ];
  }

  bool _tryStageCAutoFallback(int slotId, String lowerError, Duration position) {
    final slot = state[slotId];
    final failedEngine = _lastResolverName[slotId];
    final media = slot.currentMedia;
    if (media == null ||
        failedEngine == null ||
        (_stageCFallbackUsed[slotId] ?? false) ||
        slot.isPlaying ||
        position >= const Duration(seconds: 1)) {
      return false;
    }
    final isStartupOpenError = lowerError.contains('failed to open') ||
        lowerError.contains('403') ||
        lowerError.contains('404') ||
        lowerError.contains('410') ||
        lowerError.contains('failed to recognize file format') ||
        lowerError.contains('connection') ||
        lowerError.contains('timed out');
    if (!isStartupOpenError) return false;
    final resolver = ref.read(webVideoResolverProvider);
    if (!resolver.hasAlternateResolver(
      media.uri,
      excludeResolvers: {failedEngine},
    )) {
      return false;
    }
    _stageCFallbackUsed[slotId] = true;
    unawaited(
      _openAtIndex(
        slotId: slotId,
        playlist: slot.playlist,
        index: slot.currentIndex,
        autoPlay: true,
        activateSlot: false,
        excludeResolvers: {failedEngine},
      ),
    );
    return true;
  }

  Future<void> _onPlaybackCompleted(int slotId) async {
    final slot = state[slotId];
    final nextIndex = resolveNextIndexAfterCompletion(slot);
    if (nextIndex == null) return;

    if (nextIndex == slot.currentIndex) {
      final instance = _pool.getSlotOrNull(slotId);
      if (instance != null) {
        await instance.player.seek(Duration.zero);
        await instance.player.play();
      }
      return;
    }

    await playIndex(slotId, nextIndex);
  }

  void _onSlotPlayingChanged(int slotId, bool playing) {
    _playingLruOrder.remove(slotId);
    if (!playing) return;
    _playingLruOrder.add(slotId);

    if (!PlatformActionsService.isMobile) return;
    final maxConcurrent = ref.read(settingsProvider).maxConcurrentMobilePlayers;
    if (maxConcurrent <= 0) return;

    final activeSlotId = ref.read(layoutProvider).activeSlotId;
    while (_playingLruOrder.length > maxConcurrent) {
      final victim = findSlotToPauseForConcurrencyLimit(
        playingOrder: _playingLruOrder,
        activeSlotId: activeSlotId,
        maxConcurrent: maxConcurrent,
      );
      if (victim == null) break;
      _playingLruOrder.remove(victim);
      unawaited(pause(victim));
    }
  }

  void _syncWakelock() {
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return;
    final anyPlaying = state.any((s) => s.isPlaying);
    try {
      if (anyPlaying) {
        WakelockPlus.enable();
      } else {
        WakelockPlus.disable();
      }
    } catch (_) {
      // 忽略不支持常亮接口的平台异常
    }
  }

  void _scheduleSessionSave() {
    if (!ref.read(settingsProvider).rememberLastSession) return;
    _sessionSaveTimer?.cancel();
    _sessionSaveTimer = Timer(const Duration(milliseconds: 500), () {
      final layout = ref.read(layoutProvider);
      final snapshot = SavedSessionSnapshot(
        layoutType: layout.layoutType,
        slotOrder: layout.slotOrder,
        twoPaneSplitRatio: layout.twoPaneSplitRatio,
        primarySplitRatio: layout.primarySplitRatio,
        secondarySplitRatio: layout.secondarySplitRatio,
        gridRows: layout.gridRows,
        gridColumns: layout.gridColumns,
        gridCells: layout.gridCells,
        slots: [
          for (final slot in state)
            if (slot.playlist.isNotEmpty)
              SavedSlotSnapshot(
                slotId: slot.slotId,
                playlist: slot.playlist,
                currentIndex: slot.currentIndex,
                loopMode: slot.loopMode,
                userVolume: slot.userVolume,
                isMuted: slot.isMuted,
              ),
        ],
      );
      ref.read(storageServiceProvider).saveSession(snapshot);
    });
  }

  Directory _resolveScreenshotDirectory() {
    // 移动端（iOS/Android）沙盒不允许直接写 HOME/Pictures，统一落盘到合法临时目录
    if (PlatformActionsService.isDesktop) {
      final home = Platform.environment['USERPROFILE'] ??
          Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return Directory(
          '$home${Platform.pathSeparator}Pictures${Platform.pathSeparator}SplitScreenPlayer',
        );
      }
    }
    return Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}SplitScreenPlayer',
    );
  }

  Future<void> _syncAllVolumes() async {
    for (var i = 0; i < state.length; i++) {
      await _applyEffectiveVolume(i);
    }
  }

  Future<void> _applyEffectiveVolume(int slotId) async {
    final instance = _pool.getSlotOrNull(slotId);
    if (instance == null) return;
    final policy = ref.read(audioPolicyProvider);
    final activeSlotId = ref.read(layoutProvider).activeSlotId;
    final volume = calculateEffectiveVolume(
      slot: state[slotId],
      audioPolicy: policy,
      activeSlotId: activeSlotId,
    );
    await instance.player.setVolume(volume);
  }

  void _updateSlot(int slotId, SlotState Function(SlotState) updater) {
    final next = List<SlotState>.from(state);
    next[slotId] = updater(next[slotId]);
    state = List<SlotState>.unmodifiable(next);
  }

  void _cancelAllSubscriptions() {
    for (final subs in _subscriptions.values) {
      for (final sub in subs) {
        sub.cancel();
      }
    }
    _subscriptions.clear();
  }
}

final slotsProvider =
    NotifierProvider<SlotsNotifier, List<SlotState>>(SlotsNotifier.new);
