import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/models/layout_state.dart';
import '../../core/models/media_item.dart';
import '../../core/models/slot_state.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';
import 'pane_bottom_bar.dart';
import 'pane_speed_badge.dart';
import 'pane_top_bar.dart';

/// 单窗口播放器悬浮控制层协调器（组合状态提示、PaneTopBar 与 PaneBottomBar）
class PaneOverlay extends ConsumerWidget {
  const PaneOverlay({
    super.key,
    required this.slot,
    required this.player,
    required this.visible,
    required this.isActive,
    required this.onPickSource,
    required this.onOpenPlaylist,
    required this.onClearSource,
    this.onScrubbingChanged,
  });

  final SlotState slot;
  final Player player;
  final bool visible;
  final bool isActive;
  final VoidCallback onPickSource;
  final VoidCallback onOpenPlaylist;
  final VoidCallback onClearSource;
  final ValueChanged<bool>? onScrubbingChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audioPolicy = ref.watch(audioPolicyProvider);
    // 精准订阅：复用 VideoPane 传入的 isActive，避免 allActive 模式下切换焦点引发全部窗口浮层重建
    final fullscreenSlotId = ref.watch(
      layoutProvider.select((s) => s.fullscreenSlotId),
    );
    final layoutType = ref.watch(
      layoutProvider.select((s) => s.layoutType),
    );
    final slotOrder = ref.watch(
      layoutProvider.select((s) => s.slotOrder),
    );
    final gridCells = ref.watch(
      layoutProvider.select((s) => s.gridCells),
    );
    final layout = LayoutState(
      layoutType: layoutType,
      slotOrder: slotOrder,
      activeSlotId: isActive ? slot.slotId : -1,
      fullscreenSlotId: fullscreenSlotId,
      gridCells: gridCells,
    );

    final suppressedByPolicy =
        audioPolicy == AudioPolicy.activeOnly && !isActive;
    final effectivelyMuted = slot.isMuted || suppressedByPolicy;
    final isFullscreen = fullscreenSlotId == slot.slotId;

    final showControls = visible || !slot.isPlaying || slot.errorMessage != null;

    return Stack(
      children: [
        if (slot.isBuffering && slot.errorMessage == null)
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0x99000000),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 30,
                    height: 30,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                  const SizedBox(height: 6),
                  PaneSpeedBadge(
                    player: player,
                    isNetwork: slot.currentMedia?.sourceType ==
                        MediaSourceType.networkUrl,
                    prefix: '缓冲中',
                  ),
                ],
              ),
            ),
          ),
        if (slot.errorMessage != null)
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Container(
                key: Key('pane-error-card-${slot.slotId}'),
                margin: const EdgeInsets.all(14),
                padding: const EdgeInsets.fromLTRB(12, 8, 6, 10),
                decoration: BoxDecoration(
                  color: const Color(0xE60D1117),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.redAccent),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              '播放失败：${slot.errorMessage}',
                              style: const TextStyle(
                                color: Colors.redAccent,
                                fontSize: 12,
                              ),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        IconButton(
                          key: Key('pane-error-close-${slot.slotId}'),
                          tooltip: '关闭提示',
                          iconSize: 16,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 26,
                            minHeight: 26,
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => ref
                              .read(slotsProvider.notifier)
                              .clearError(slot.slotId),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white60,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilledButton.icon(
                          key: Key('pane-error-reconnect-${slot.slotId}'),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            textStyle: const TextStyle(fontSize: 11.5),
                          ),
                          onPressed: () => ref
                              .read(slotsProvider.notifier)
                              .reloadCurrent(slot.slotId),
                          icon: const Icon(Icons.refresh_rounded, size: 15),
                          label: const Text('重新连接'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 140),
          opacity: showControls ? 1.0 : 0.0,
          child: IgnorePointer(
            ignoring: !showControls,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                PaneTopBar(
                  slot: slot,
                  layout: layout,
                  isActive: isActive,
                  suppressedByPolicy: suppressedByPolicy,
                  onPickSource: onPickSource,
                  onOpenPlaylist: onOpenPlaylist,
                  onClearSource: onClearSource,
                ),
                PaneBottomBar(
                  slot: slot,
                  player: player,
                  effectivelyMuted: effectivelyMuted,
                  suppressedByPolicy: suppressedByPolicy,
                  isFullscreen: isFullscreen,
                  controlsVisible: showControls,
                  onScrubbingChanged: onScrubbingChanged,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
