import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/models/layout_state.dart';
import '../../core/models/slot_state.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import 'pane_bottom_bar.dart';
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
  });

  final SlotState slot;
  final Player player;
  final bool visible;
  final bool isActive;
  final VoidCallback onPickSource;
  final VoidCallback onOpenPlaylist;
  final VoidCallback onClearSource;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audioPolicy = ref.watch(audioPolicyProvider);
    // 精准订阅：避免拖拽分割条或折叠顶部工具栏时触发所有 PaneOverlay 重建
    final activeSlotId = ref.watch(
      layoutProvider.select((s) => s.activeSlotId),
    );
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
      activeSlotId: activeSlotId,
      fullscreenSlotId: fullscreenSlotId,
      gridCells: gridCells,
    );

    final suppressedByPolicy = audioPolicy == AudioPolicy.activeOnly &&
        slot.slotId != activeSlotId;
    final effectivelyMuted = slot.isMuted || suppressedByPolicy;
    final isFullscreen = fullscreenSlotId == slot.slotId;

    final showControls = visible || !slot.isPlaying || slot.errorMessage != null;

    return Stack(
      children: [
        if (slot.isBuffering && slot.errorMessage == null)
          const Center(
            child: SizedBox(
              width: 34,
              height: 34,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
          ),
        if (slot.errorMessage != null)
          Center(
            child: Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.redAccent),
              ),
              child: Text(
                '播放失败：${slot.errorMessage}',
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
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
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
