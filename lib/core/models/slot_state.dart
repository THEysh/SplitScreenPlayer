import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'media_item.dart';
import 'media_quality_option.dart';

/// 播放列表循环模式
enum PlaylistLoopMode {
  none,
  single,
  sequentialLoop;

  String get label => switch (this) {
        PlaylistLoopMode.none => '顺序播完停止',
        PlaylistLoopMode.single => '单曲循环',
        PlaylistLoopMode.sequentialLoop => '列表循环',
      };

  PlaylistLoopMode get next => switch (this) {
        PlaylistLoopMode.none => PlaylistLoopMode.single,
        PlaylistLoopMode.single => PlaylistLoopMode.sequentialLoop,
        PlaylistLoopMode.sequentialLoop => PlaylistLoopMode.none,
      };

  static PlaylistLoopMode fromName(String? value) {
    return PlaylistLoopMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PlaylistLoopMode.none,
    );
  }
}

/// 画面比例适配模式
enum VideoAspectFit {
  contain,
  cover,
  fill;

  BoxFit get boxFit => switch (this) {
        VideoAspectFit.contain => BoxFit.contain,
        VideoAspectFit.cover => BoxFit.cover,
        VideoAspectFit.fill => BoxFit.fill,
      };

  String get label => switch (this) {
        VideoAspectFit.contain => '适应',
        VideoAspectFit.cover => '裁剪',
        VideoAspectFit.fill => '拉伸',
      };

  VideoAspectFit get next => switch (this) {
        VideoAspectFit.contain => VideoAspectFit.cover,
        VideoAspectFit.cover => VideoAspectFit.fill,
        VideoAspectFit.fill => VideoAspectFit.contain,
      };
}

/// 单个窗口槽位状态（不含高频 position，position 走独立 Stream 避免全树重绘）
class SlotState {
  const SlotState({
    required this.slotId,
    this.playlist = const [],
    this.currentIndex = -1,
    this.loopMode = PlaylistLoopMode.none,
    this.userVolume = 100.0,
    this.isMuted = false,
    this.playbackRate = 1.0,
    this.fit = VideoAspectFit.contain,
    this.rotationQuarterTurns = 0,
    this.isPlaying = false,
    this.isBuffering = false,
    this.subtitleTracks = const [],
    this.activeSubtitleTrack,
    this.externalSubtitleName,
    this.errorMessage,
    this.qualityOptions = const [],
    this.activeQualityLabel,
    this.activeHttpHeaders = const {},
  });

  final int slotId;
  final List<MediaItem> playlist;
  final int currentIndex;
  final PlaylistLoopMode loopMode;
  final double userVolume;
  final bool isMuted;
  final double playbackRate;
  final VideoAspectFit fit;
  /// 顺时针旋转 90° 的次数（0 / 1 / 2 / 3，对应 0° / 90° / 180° / 270°）
  final int rotationQuarterTurns;
  final bool isPlaying;
  final bool isBuffering;
  final List<SubtitleTrack> subtitleTracks;
  final SubtitleTrack? activeSubtitleTrack;
  final String? externalSubtitleName;
  final String? errorMessage;
  final List<MediaQualityOption> qualityOptions;
  final String? activeQualityLabel;
  final Map<String, String> activeHttpHeaders;

  int get rotationDegrees => (rotationQuarterTurns % 4) * 90;

  bool get hasMedia => currentIndex >= 0 && currentIndex < playlist.length;

  MediaItem? get currentMedia => hasMedia ? playlist[currentIndex] : null;

  bool get hasNext =>
      playlist.isNotEmpty &&
      (currentIndex + 1 < playlist.length ||
          loopMode == PlaylistLoopMode.sequentialLoop);

  bool get hasPrevious =>
      playlist.isNotEmpty &&
      (currentIndex > 0 || loopMode == PlaylistLoopMode.sequentialLoop);

  SlotState copyWith({
    List<MediaItem>? playlist,
    int? currentIndex,
    PlaylistLoopMode? loopMode,
    double? userVolume,
    bool? isMuted,
    double? playbackRate,
    VideoAspectFit? fit,
    int? rotationQuarterTurns,
    bool? isPlaying,
    bool? isBuffering,
    List<SubtitleTrack>? subtitleTracks,
    SubtitleTrack? activeSubtitleTrack,
    bool clearActiveSubtitle = false,
    String? externalSubtitleName,
    bool clearExternalSubtitle = false,
    String? errorMessage,
    bool clearError = false,
    List<MediaQualityOption>? qualityOptions,
    String? activeQualityLabel,
    bool clearActiveQuality = false,
    Map<String, String>? activeHttpHeaders,
  }) {
    return SlotState(
      slotId: slotId,
      playlist: playlist ?? this.playlist,
      currentIndex: currentIndex ?? this.currentIndex,
      loopMode: loopMode ?? this.loopMode,
      userVolume: userVolume ?? this.userVolume,
      isMuted: isMuted ?? this.isMuted,
      playbackRate: playbackRate ?? this.playbackRate,
      fit: fit ?? this.fit,
      rotationQuarterTurns:
          (rotationQuarterTurns ?? this.rotationQuarterTurns) % 4,
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      subtitleTracks: subtitleTracks ?? this.subtitleTracks,
      activeSubtitleTrack: clearActiveSubtitle
          ? null
          : (activeSubtitleTrack ?? this.activeSubtitleTrack),
      externalSubtitleName: clearExternalSubtitle
          ? null
          : (externalSubtitleName ?? this.externalSubtitleName),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      qualityOptions: qualityOptions ?? this.qualityOptions,
      activeQualityLabel: clearActiveQuality
          ? null
          : (activeQualityLabel ?? this.activeQualityLabel),
      activeHttpHeaders: activeHttpHeaders ?? this.activeHttpHeaders,
    );
  }
}
