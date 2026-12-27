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

  /// 按需获取或创建指定槽位的播放器实例（显式开启硬件加速纹理渲染）
  PlayerSlotInstance ensureSlot(int slotId) {
    RangeError.checkValueInInterval(slotId, 0, slotCount - 1, 'slotId');
    return _instances.putIfAbsent(slotId, () {
      final player = Player(
        configuration: const PlayerConfiguration(
          title: 'SplitScreenPlayer',
          bufferSize: 32 * 1024 * 1024,
        ),
      );

      // 优先使用硬解，遇到异常编码时自动回退软解，并限制多路并发时的帧丢弃策略减少卡顿
      final platform = player.platform;
      if (platform is NativePlayer) {
        platform.setProperty('hwdec', 'auto-safe');
        platform.setProperty('framedrop', 'vo');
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
