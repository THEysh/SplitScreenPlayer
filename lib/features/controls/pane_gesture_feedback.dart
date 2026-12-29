import 'package:material_ui/material_ui.dart';

/// 单窗口视频手势反馈浮层：
/// 1. 顶部居中：长按临时倍速快进胶囊（`▶▶ 2.0x 快进中`）
/// 2. 左/右分区：双击快退/快进累加提示（`⏪ -10s` / `⏩ +10s`）
/// 3. 画面居中：触屏横滑调节进度提示
class PaneGestureFeedback extends StatelessWidget {
  const PaneGestureFeedback({
    super.key,
    this.isLongPressBoosting = false,
    this.boostRate = 2.0,
    this.doubleTapDeltaSeconds,
    this.dragSeekDeltaSeconds,
  });

  final bool isLongPressBoosting;
  final double boostRate;
  final int? doubleTapDeltaSeconds;
  final int? dragSeekDeltaSeconds;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isLongPressBoosting)
            Positioned(
              top: 38,
              left: 0,
              right: 0,
              child: Center(
                child: _pill(
                  icon: Icons.fast_forward_rounded,
                  text: '${boostRate.toStringAsFixed(1)}x 快进中',
                  accent: const Color(0xFF3B82F6),
                ),
              ),
            ),
          if (doubleTapDeltaSeconds != null && doubleTapDeltaSeconds != 0)
            Align(
              alignment: doubleTapDeltaSeconds! < 0
                  ? const Alignment(-0.62, 0)
                  : const Alignment(0.62, 0),
              child: _pill(
                icon: doubleTapDeltaSeconds! < 0
                    ? Icons.fast_rewind_rounded
                    : Icons.fast_forward_rounded,
                text: doubleTapDeltaSeconds! > 0
                    ? '+${doubleTapDeltaSeconds}s'
                    : '${doubleTapDeltaSeconds}s',
                accent: const Color(0xFF3B82F6),
              ),
            ),
          if (dragSeekDeltaSeconds != null)
            Center(
              child: _pill(
                icon: dragSeekDeltaSeconds! >= 0
                    ? Icons.fast_forward_rounded
                    : Icons.fast_rewind_rounded,
                text: dragSeekDeltaSeconds == 0
                    ? '滑动调节进度'
                    : (dragSeekDeltaSeconds! > 0
                        ? '+${dragSeekDeltaSeconds}s'
                        : '${dragSeekDeltaSeconds}s'),
                accent: const Color(0xFF3B82F6),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pill({
    required IconData icon,
    required String text,
    required Color accent,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xCC0D1117),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            text,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
