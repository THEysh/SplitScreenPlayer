import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// 单个常驻播放器槽位实例（Player + VideoController 绑定）
class PlayerSlotInstance {
  PlayerSlotInstance({
    required this.slotId,
    required this.player,
    required this.controller,
  });

  final int slotId;
  final Player player;
  final VideoController controller;

  Future<void> dispose() => player.dispose();
}

/// 固定槽位播放器池（最多支持 4×4 = 16 路，按需懒创建，切布局/全屏/换位/改网格时不销毁实例）
class PlayerPoolService {
  static const int slotCount = 16;

  final Map<int, PlayerSlotInstance> _instances = {};

  bool get _isMobile => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// 按需获取或创建指定槽位的播放器实例（按平台启用硬解与低开销渲染参数）
  PlayerSlotInstance ensureSlot(int slotId) {
    RangeError.checkValueInInterval(slotId, 0, slotCount - 1, 'slotId');
    return _instances.putIfAbsent(slotId, () {
      final player = Player(
        configuration: PlayerConfiguration(
          title: 'SplitScreenPlayer',
          // 移动端限制单路缓存为 8MB，避免多路并发时触发 iOS/Android 内存压力与掉帧
          bufferSize: _isMobile ? 8 * 1024 * 1024 : 32 * 1024 * 1024,
        ),
      );

      final platform = player.platform;
      if (platform is NativePlayer) {
        if (!kIsWeb && (Platform.isIOS || Platform.isMacOS)) {
          // Apple 平台优先强制 VideoToolbox 硬解并开启全编码硬解支持（H.264 / HEVC / VP9）
          platform.setProperty('hwdec', 'videotoolbox');
          platform.setProperty('hwdec-codecs', 'all');
          platform.setProperty('profile', 'fast');
          platform.setProperty('scale', 'bilinear');
          platform.setProperty('cscale', 'bilinear');
          platform.setProperty('dscale', 'bilinear');
          platform.setProperty('framedrop', 'decoder+vo');
          platform.setProperty('vd-lavc-fast', 'yes');
          platform.setProperty('demuxer-max-bytes', '8MiB');
          platform.setProperty('demuxer-max-back-bytes', '2MiB');
        } else if (!kIsWeb && Platform.isAndroid) {
          platform.setProperty('hwdec', 'mediacodec-copy');
          platform.setProperty('hwdec-codecs', 'all');
          platform.setProperty('profile', 'fast');
          platform.setProperty('framedrop', 'decoder+vo');
          platform.setProperty('demuxer-max-bytes', '8MiB');
          platform.setProperty('demuxer-max-back-bytes', '2MiB');
        } else {
          platform.setProperty('hwdec', 'auto-safe');
          platform.setProperty('hwdec-codecs', 'all');
          platform.setProperty('framedrop', 'vo');
        }
        platform.setProperty('video-sync', 'audio');
      }

      final controller = VideoController(
        player,
        configuration: const VideoControllerConfiguration(
          enableHardwareAcceleration: true,
        ),
      );
      return PlayerSlotInstance(
        slotId: slotId,
        player: player,
        controller: controller,
      );
    });
  }

  /// 获取已创建的槽位实例（尚未加载视频时为 null）
  PlayerSlotInstance? getSlotOrNull(int slotId) => _instances[slotId];

  /// 释放所有已创建的播放器实例
  Future<void> disposeAll() async {
    final instances = _instances.values.toList(growable: false);
    _instances.clear();
    for (final instance in instances) {
      await instance.dispose();
    }
  }
}
