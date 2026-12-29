import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/services/platform_actions_service.dart';
import '../../core/utils/time_formatter.dart';
import '../../providers/slot_providers.dart';

/// 独立抽离的进度条组件：按 250ms 节流刷新，仅局部重绘不拖累父树；直播流自动展示 LIVE 徽章
class PaneProgressBar extends ConsumerStatefulWidget {
  const PaneProgressBar({
    super.key,
    required this.slotId,
    required this.player,
    this.isLive = false,
    this.onScrubbingChanged,
  });

  final int slotId;
  final Player player;
  final bool isLive;

  /// 拖曳进度条起止回调：通知父级锁定浮层常亮并禁止外层手势抢占，防止拖曳失焦
  final ValueChanged<bool>? onScrubbingChanged;

  @override
  ConsumerState<PaneProgressBar> createState() => _PaneProgressBarState();
}

class _PaneProgressBarState extends ConsumerState<PaneProgressBar> {
  double? _draggingSeconds;
  late Stream<Duration> _throttledPositionStream;
  final FocusNode _noFocusNode = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    _throttledPositionStream = _buildThrottledStream(widget.player);
  }

  @override
  void dispose() {
    if (_draggingSeconds != null) {
      widget.onScrubbingChanged?.call(false);
    }
    _noFocusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PaneProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      _throttledPositionStream = _buildThrottledStream(widget.player);
    }
  }

  Stream<Duration> _buildThrottledStream(Player player) {
    return player.stream.position.distinct(
      (prev, next) =>
          (prev.inMilliseconds ~/ 250) == (next.inMilliseconds ~/ 250),
    );
  }

  @override
  Widget build(BuildContext context) {
    final slotsNotifier = ref.read(slotsProvider.notifier);

    if (widget.isLive) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFDC2626),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.circle, size: 7, color: Colors.white),
                  SizedBox(width: 4),
                  Text(
                    'LIVE 直播中',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: Colors.white70,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                textStyle: const TextStyle(fontSize: 11),
              ),
              onPressed: () => slotsNotifier.reloadCurrent(widget.slotId),
              icon: const Icon(Icons.refresh_rounded, size: 14),
              label: const Text('刷新重连'),
            ),
          ],
        ),
      );
    }

    return StreamBuilder<Duration>(
      stream: widget.player.stream.duration,
      initialData: widget.player.state.duration,
      builder: (context, durationSnap) {
        final duration = durationSnap.data ?? Duration.zero;
        final maxSeconds = duration.inMilliseconds > 0
            ? duration.inMilliseconds / 1000.0
            : 0.0;

        return StreamBuilder<Duration>(
          stream: _throttledPositionStream,
          initialData: widget.player.state.position,
          builder: (context, positionSnap) {
            final rawPosition = positionSnap.data ?? Duration.zero;
            final currentSeconds = _draggingSeconds ??
                (rawPosition.inMilliseconds / 1000.0)
                    .clamp(0.0, maxSeconds > 0 ? maxSeconds : 0.0);
            final displayPosition = Duration(
              milliseconds: (currentSeconds * 1000).round(),
            );

            return LayoutBuilder(
              builder: (context, constraints) {
                final ultraCompact = constraints.maxWidth < 190;
                final timeStyle = TextStyle(
                  fontSize: ultraCompact ? 10 : 11,
                  color: Colors.white70,
                  fontFeatures: const [FontFeature.tabularFigures()],
                );

                final isMobile = PlatformActionsService.isMobile;
                return Row(
                  children: [
                    Text(formatDuration(displayPosition), style: timeStyle),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: isMobile ? 4 : 3,
                          thumbShape: RoundSliderThumbShape(
                            enabledThumbRadius:
                                isMobile ? 8 : (ultraCompact ? 5 : 6),
                          ),
                          overlayShape: RoundSliderOverlayShape(
                            overlayRadius:
                                isMobile ? 16 : (ultraCompact ? 10 : 12),
                          ),
                        ),
                        child: Slider(
                          focusNode: _noFocusNode,
                          value: maxSeconds > 0
                              ? currentSeconds.clamp(0.0, maxSeconds)
                              : 0.0,
                          max: maxSeconds > 0 ? maxSeconds : 1.0,
                          onChangeStart: maxSeconds > 0
                              ? (value) {
                                  widget.onScrubbingChanged?.call(true);
                                  setState(() => _draggingSeconds = value);
                                }
                              : null,
                          onChanged: maxSeconds > 0
                              ? (value) =>
                                  setState(() => _draggingSeconds = value)
                              : null,
                          onChangeEnd: maxSeconds > 0
                              ? (value) {
                                  setState(() => _draggingSeconds = null);
                                  widget.onScrubbingChanged?.call(false);
                                  slotsNotifier.seek(
                                    widget.slotId,
                                    Duration(
                                      milliseconds: (value * 1000).round(),
                                    ),
                                  );
                                }
                              : null,
                        ),
                      ),
                    ),
                    if (!ultraCompact)
                      Text(formatDuration(duration), style: timeStyle),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}
