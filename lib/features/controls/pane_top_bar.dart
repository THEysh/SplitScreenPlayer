import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/layout_state.dart';
import '../../core/models/slot_state.dart';
import '../../providers/layout_provider.dart';

/// 单窗口悬浮顶栏：拖拽换位徽章、标题、队列/换位/换源/关闭操作（窄格自动收纳至更多菜单）
class PaneTopBar extends ConsumerWidget {
  const PaneTopBar({
    super.key,
    required this.slot,
    required this.layout,
    required this.isActive,
    required this.suppressedByPolicy,
    required this.onPickSource,
    required this.onOpenPlaylist,
    required this.onClearSource,
  });

  final SlotState slot;
  final LayoutState layout;
  final bool isActive;
  final bool suppressedByPolicy;
  final VoidCallback onPickSource;
  final VoidCallback onOpenPlaylist;
  final VoidCallback onClearSource;

  void _handleSwapAction(WidgetRef ref, String value) {
    final layoutNotifier = ref.read(layoutProvider.notifier);
    if (value == 'master') {
      layoutNotifier.makeMasterSlot(slot.slotId);
    } else if (value.startsWith('swap:')) {
      final target = int.tryParse(value.substring(5));
      if (target != null) {
        layoutNotifier.swapSlots(slot.slotId, target);
      }
    }
  }

  List<PopupMenuEntry<String>> _buildSwapMenuItems(List<int> visibleOthers) {
    return [
      if (layout.layoutType == SplitLayoutType.masterDetail &&
          layout.slotOrder.first != slot.slotId)
        const PopupMenuItem(
          value: 'master',
          child: Text('设为主窗口（大窗）'),
        ),
      for (final other in visibleOthers)
        PopupMenuItem(
          value: 'swap:$other',
          child: Text('与窗口 ${other + 1} 交换位置'),
        ),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visibleOthers = layout.visibleSlotIds
        .where((id) => id != slot.slotId)
        .toList(growable: false);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xCC000000), Color(0x00000000)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 290;

          return Row(
            children: [
              Tooltip(
                message: '按住拖到其他窗口可交换位置',
                child: Draggable<int>(
                  data: slot.slotId,
                  feedback: Material(
                    color: Colors.transparent,
                    child: Chip(
                      backgroundColor: const Color(0xFF3B82F6),
                      avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                      label: Text('交换窗口 ${slot.slotId + 1}'),
                    ),
                  ),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color:
                          isActive ? const Color(0xFF3B82F6) : Colors.white24,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.drag_indicator,
                          size: 11,
                          color: Colors.white70,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          isNarrow
                              ? '#${slot.slotId + 1}'
                              : '窗口 ${slot.slotId + 1}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  slot.playlist.length > 1
                      ? '[${slot.currentIndex + 1}/${slot.playlist.length}] ${slot.currentMedia?.title ?? ''}'
                      : (slot.currentMedia?.title ?? ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (suppressedByPolicy)
                const Padding(
                  padding: EdgeInsets.only(right: 2),
                  child: Tooltip(
                    message: '当前为「仅激活窗口出声」模式，点击此窗口即可恢复出声',
                    child: Icon(
                      Icons.hearing_disabled_rounded,
                      size: 15,
                      color: Colors.amberAccent,
                    ),
                  ),
                ),
              if (isNarrow)
                PopupMenuButton<String>(
                  tooltip: '窗口操作',
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                  onSelected: (value) {
                    if (value == 'playlist') {
                      onOpenPlaylist();
                    } else if (value == 'source') {
                      onPickSource();
                    } else if (value == 'clear') {
                      onClearSource();
                    } else {
                      _handleSwapAction(ref, value);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'playlist',
                      child: Text('播放列表 (${slot.playlist.length})'),
                    ),
                    const PopupMenuItem(
                      value: 'source',
                      child: Text('更换视频源'),
                    ),
                    ..._buildSwapMenuItems(visibleOthers),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'clear',
                      child: Text('关闭当前视频'),
                    ),
                  ],
                )
              else ...[
                IconButton(
                  tooltip: '播放列表 (${slot.playlist.length})',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onOpenPlaylist,
                  icon: const Icon(
                    Icons.queue_music_rounded,
                    color: Colors.white,
                  ),
                ),
                if (visibleOthers.isNotEmpty)
                  PopupMenuButton<String>(
                    tooltip: '交换窗口位置',
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    icon: const Icon(
                      Icons.swap_horiz_rounded,
                      color: Colors.white,
                    ),
                    onSelected: (value) => _handleSwapAction(ref, value),
                    itemBuilder: (_) => _buildSwapMenuItems(visibleOthers),
                  ),
                IconButton(
                  tooltip: '更换视频源',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onPickSource,
                  icon: const Icon(
                    Icons.folder_open_rounded,
                    color: Colors.white,
                  ),
                ),
                IconButton(
                  tooltip: '关闭当前视频',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onClearSource,
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
