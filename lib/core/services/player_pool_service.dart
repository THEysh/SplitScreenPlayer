import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'platform_actions_service.dart';
import 'resolvers/video_source_resolver.dart';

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

  /// 当前生效的 libmpv HTTP 代理（null 表示直连 / 跟随 http_proxy 环境变量）
  String? _httpProxy;

  bool get _isMobile => PlatformActionsService.isMobile;

  /// 更新所有播放器（含后续新建）的 mpv `http-proxy` 属性；
  /// 非 http:// 协议（如 socks5）libmpv 不支持，自动忽略
  void setHttpProxy(String? proxy) {
    final effective =
        ResolverHttpHelper.isHttpProxy(proxy) ? proxy!.trim() : null;
    if (effective == _httpProxy) return;
    _httpProxy = effective;
    for (final instance in _instances.values) {
      _applyHttpProxy(instance.player);
    }
  }

  void _applyHttpProxy(Player player) {
    final platform = player.platform;
    if (platform is NativePlayer) {
      platform.setProperty('http-proxy', _httpProxy ?? '');
    }
  }

  /// 按需获取或创建指定槽位的播放器实例（针对 iOS / Android / 桌面分别调优硬解与渲染）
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
          // Apple 平台优先零拷贝 VideoToolbox 硬解，并限制单路解码线程防止多路争抢发热
          platform.setProperty('hwdec', 'videotoolbox,videotoolbox-copy');
          platform.setProperty('hwdec-codecs', 'all');
          platform.setProperty('profile', 'fast');
          platform.setProperty('scale', 'bilinear');
          platform.setProperty('cscale', 'bilinear');
          platform.setProperty('dscale', 'bilinear');
          platform.setProperty('framedrop', 'decoder+vo');
          platform.setProperty('vd-lavc-fast', 'yes');
          platform.setProperty('vd-lavc-threads', '4');
          platform.setProperty('demuxer-max-bytes', '8MiB');
          platform.setProperty('demuxer-max-back-bytes', '2MiB');
        } else if (!kIsWeb && Platform.isAndroid) {
          // Android 优先零拷贝 MediaCodec Surface 硬解，失败时自动回退 mediacodec-copy
          platform.setProperty('hwdec', 'mediacodec,mediacodec-copy');
          platform.setProperty('hwdec-codecs', 'all');
          platform.setProperty('profile', 'fast');
          platform.setProperty('scale', 'bilinear');
          platform.setProperty('cscale', 'bilinear');
          platform.setProperty('dscale', 'bilinear');
          platform.setProperty('framedrop', 'decoder+vo');
          platform.setProperty('vd-lavc-fast', 'yes');
          platform.setProperty('vd-lavc-threads', '4');
          platform.setProperty('demuxer-max-bytes', '8MiB');
          platform.setProperty('demuxer-max-back-bytes', '2MiB');
        } else {
          platform.setProperty('hwdec', 'auto-safe');
          platform.setProperty('hwdec-codecs', 'all');
          platform.setProperty('framedrop', 'vo');
          // 桌面端放宽预读缓存（默认仅 10s），给 HLS / 渐进 MP4 更高的抗抖动余量
          platform.setProperty('cache-secs', '30');
        }
        platform.setProperty('video-sync', 'audio');
        // 兼容 Jellyfin / HTTP 1.0 Connection: close 直链，避免大文件 MKV 断流与文件缓存警告
        platform.setProperty('cache', 'yes');
        platform.setProperty('network-timeout', '15');
        // reconnect* 是 libavformat 协议层选项，须放在 stream-lavf-o；
        // 之前写在 demuxer-lavf-o 里不会作用于 HTTP 连接。
        platform.setProperty(
          'stream-lavf-o',
          'reconnect=1,reconnect_streamed=1,reconnect_delay_max=3,multiple_requests=0',
        );
        if (_httpProxy != null) _applyHttpProxy(player);
      }

      final controller = VideoController(
        player,
        configuration: const VideoControllerConfiguration(
          enableHardwareAcceleration: true,
          androidAttachSurfaceAfterVideoParameters: false,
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

  /// 释放单个空闲槽位的播放器实例与 GPU 纹理（仅在主动关闭槽位时调用，切布局/换位不调用）
  Future<void> disposeSlot(int slotId) async {
    final instance = _instances.remove(slotId);
    if (instance != null) {
      await instance.dispose();
    }
  }

  /// 释放所有已创建的播放器实例
  Future<void> disposeAll() async {
    final instances = _instances.values.toList(growable: false);
    _instances.clear();
    for (final instance in instances) {
      await instance.dispose();
    }
  }
}
