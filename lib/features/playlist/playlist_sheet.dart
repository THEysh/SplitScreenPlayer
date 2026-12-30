import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/slot_state.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';
import '../controls/media_source_dialog.dart';

/// 展示指定窗口的独立播放列表面板
Future<void> showPlaylistSheet({
  required BuildContext context,
  required int slotId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF161B22),
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    isScrollControlled: true,
    builder: (context) => _PlaylistSheet(slotId: slotId),
  );
}

class _PlaylistSheet extends ConsumerWidget {
  const _PlaylistSheet({required this.slotId});

  final int slotId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slot = ref.watch(slotsProvider.select((slots) => slots[slotId]));
    final favorites = ref.watch(
      settingsProvider.select((s) => s.favoriteSources),
    );
    final slotsNotifier = ref.read(slotsProvider.notifier);

    final loopIcon = switch (slot.loopMode) {
      PlaylistLoopMode.none => Icons.arrow_right_alt_rounded,
      PlaylistLoopMode.single => Icons.repeat_one_rounded,
      PlaylistLoopMode.sequentialLoop => Icons.repeat_rounded,
    };

    final sheetHeight =
        (MediaQuery.sizeOf(context).height * 0.62).clamp(300.0, 480.0);

    return SafeArea(
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.queue_music_rounded,
                    size: 20,
                    color: Color(0xFF3B82F6),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '窗口 ${slotId + 1} 队列 (${slot.playlist.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                    onPressed: () => slotsNotifier.cycleLoopMode(slotId),
                    icon: Icon(loopIcon, size: 15),
                    label: Text(slot.loopMode.label),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () async {
                      final items =
                          await ref.read(mediaPickerProvider).pickLocalVideos();
                      if (items.isNotEmpty) {
                        await slotsNotifier.enqueueMedia(slotId, items);
                      }
                    },
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('添加本地视频(可多选)'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () async {
                      final item = await showMediaSourceDialog(
                        context: context,
                        ref: ref,
                        slotId: slotId,
                        focusUrl: true,
                        appendMode: true,
                      );
                      if (item != null) {
                        await slotsNotifier.enqueueMedia(slotId, [item]);
                      }
                    },
                    icon: const Icon(Icons.link_rounded, size: 16),
                    label: const Text('添加 URL / 收藏'),
                  ),
                  if (slot.playlist.isNotEmpty)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: Colors.redAccent,
                      ),
                      onPressed: () => slotsNotifier.clearSlot(slotId),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                      label: const Text('清空队列'),
                    ),
                ],
              ),
            ),
            const Divider(height: 12),
            Expanded(
              child: slot.playlist.isEmpty
                  ? const Center(
                      child: Text(
                        '播放队列为空，点击上方按钮添加视频',
                        style: TextStyle(color: Colors.white54),
                      ),
                    )
                  : ListView.builder(
                      itemCount: slot.playlist.length,
                      itemBuilder: (context, index) {
                        final item = slot.playlist[index];
                        final isCurrent = index == slot.currentIndex;
                        final isFav = favorites.any((e) => e.uri == item.uri);

                        return ListTile(
                          dense: true,
                          selected: isCurrent,
                          selectedTileColor: const Color(0x223B82F6),
                          leading: Icon(
                            isCurrent
                                ? Icons.play_arrow_rounded
                                : Icons.movie_outlined,
                            color: isCurrent
                                ? const Color(0xFF3B82F6)
                                : Colors.white54,
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            item.uri,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white38,
                            ),
                          ),
                          onTap: () => slotsNotifier.playIndex(slotId, index),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: isFav ? '取消收藏' : '加入常用视频源',
                                iconSize: 18,
                                onPressed: () {
                                  final settings =
                                      ref.read(settingsProvider.notifier);
                                  if (isFav) {
                                    settings.removeFavoriteSource(item.uri);
                                  } else {
                                    settings.addFavoriteSource(item);
                                  }
                                },
                                icon: Icon(
                                  isFav
                                      ? Icons.star_rounded
                                      : Icons.star_border_rounded,
                                  color: isFav
                                      ? Colors.amberAccent
                                      : Colors.white54,
                                ),
                              ),
                              IconButton(
                                tooltip: '移出队列',
                                iconSize: 18,
                                onPressed: () => slotsNotifier
                                    .removeFromPlaylist(slotId, index),
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white54,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
