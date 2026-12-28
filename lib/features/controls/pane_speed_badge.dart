import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/services/player_pool_service.dart';

/// 将字节/秒格式化为易读网速文案（纯函数，便于单测）
String formatTransferSpeed(int bytesPerSec) {
  if (bytesPerSec <= 0) return '';
  if (bytesPerSec < 1024) return '$bytesPerSec B/s';
  if (bytesPerSec < 1024 * 1024) {
    return '${(bytesPerSec / 1024).round()} KB/s';
  }
  return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
}

/// 实时网络拉流速率徽章：每秒读取一次 libmpv 原生 `cache-speed`（零额外网络请求），
/// 独立包裹在 `RepaintBoundary` 中避免触发父级控制栏重绘。
class PaneSpeedBadge extends StatefulWidget {
  const PaneSpeedBadge({
    super.key,
    required this.player,
    required this.isNetwork,
    this.enabled = true,
    this.prefix,
  });

  final Player player;
  final bool isNetwork;

  /// 控制栏隐藏时置为 false，自动暂停 1s 轮询以节省主线程与电量
  final bool enabled;

  /// 可选前缀（例如缓冲态传入 `'缓冲中'`，显示为 `缓冲中 · 1.2 MB/s`）
  final String? prefix;

  @override
  State<PaneSpeedBadge> createState() => _PaneSpeedBadgeState();
}

class _PaneSpeedBadgeState extends State<PaneSpeedBadge> {
  Timer? _timer;
  int _bytesPerSec = 0;

  @override
  void initState() {
    super.initState();
    _restartTimer();
  }

  @override
  void didUpdateWidget(covariant PaneSpeedBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player ||
        oldWidget.isNetwork != widget.isNetwork ||
        oldWidget.enabled != widget.enabled) {
      if (oldWidget.player != widget.player ||
          oldWidget.isNetwork != widget.isNetwork) {
        _bytesPerSec = 0;
      }
      _restartTimer();
    }
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    if (!widget.isNetwork || !widget.enabled) return;
    _pollSpeed();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _pollSpeed());
  }

  Future<void> _pollSpeed() async {
    final speed = (await PlayerPoolService.readCacheSpeed(widget.player)).round();
    if (!mounted || speed == _bytesPerSec) return;
    setState(() => _bytesPerSec = speed);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final formatted = widget.isNetwork ? formatTransferSpeed(_bytesPerSec) : '';
    final text = widget.prefix != null
        ? (formatted.isNotEmpty ? '${widget.prefix} · $formatted' : widget.prefix!)
        : formatted;
    if (text.isEmpty) return const SizedBox.shrink();

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 10.5,
            color: widget.prefix != null ? Colors.white : Colors.white70,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
