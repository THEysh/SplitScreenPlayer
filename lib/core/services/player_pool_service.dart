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
          // 桌面端放宽预读与缓存（追平浏览器流畅度，减少代理网络抖动转圈）
          platform.setProperty('cache-secs', '45');
          platform.setProperty('demuxer-readahead-secs', '30');
        }
        platform.setProperty('video-sync', 'audio');
        platform.setProperty('cache', 'yes');
        platform.setProperty('network-timeout', '15');
        // 开启 HTTP Keep-Alive 长连接复用（含 HLS 分片复用 TCP/TLS），减少代理下重复握手卡顿
        platform.setProperty(
          'stream-lavf-o',
          'reconnect=1,reconnect_streamed=1,reconnect_delay_max=3,http_persistent=1',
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

  /// 释放所有播放器资源
  Future<void> disposeAll() async {
    final instances = _instances.values.toList(growable: false);
    _instances.clear();
    for (final instance in instances) {
      await instance.dispose();
    }
  }

  /// 开关 libmpv 视频轨渲染（iOS 切后台保活音频时置为 false 避免 Metal/GPU 挂起，回前台置为 true 恢复画面）
  static Future<void> setVideoTrackEnabled(
    Player player, {
    required bool enabled,
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('vid', enabled ? 'auto' : 'no');
    } catch (_) {
      // 忽略已销毁实例或测试环境异常
    }
  }

  /// 读取 libmpv 实时拉流速率（字节/秒，由底层 demuxer 统计，零额外网络开销）
  static Future<double> readCacheSpeed(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return 0;
    try {
      final raw = await platform.getProperty('cache-speed');
      return double.tryParse(raw) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 为音画分离流（DASH）设置或清空外挂音轨（需在 player.open 之前调用，自动共用 httpHeaders）
  static Future<void> setExternalAudio(Player player, String? audioUrl) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      final trimmed = audioUrl?.trim() ?? '';
      if (trimmed.isEmpty) {
        // libmpv 的 audio-files 为列表属性，直接设空串会触发 "Can not open external file ."；
        // 必须用 change-list clr 清空列表。
        await platform.command(['change-list', 'audio-files', 'clr', '']);
      } else {
        await platform.setProperty('audio-files', trimmed);
      }
    } catch (_) {}
  }
}
