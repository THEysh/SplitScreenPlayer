import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/download_task.dart';
import '../../core/services/download_service.dart';
import '../../core/services/platform_actions_service.dart';
import '../../providers/download_provider.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';

/// 展示全局视频下载管理面板
Future<void> showDownloadsSheet({required BuildContext context}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF121722),
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    isScrollControlled: true,
    builder: (_) => const _DownloadsSheet(),
  );
}

class _DownloadsSheet extends ConsumerWidget {
  const _DownloadsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(downloadsProvider);
    final customDir = ref.watch(
      settingsProvider.select((s) => s.downloadDirectory),
    );
    final notifier = ref.read(downloadsProvider.notifier);
    final saveDir =
        DownloadService.resolveDownloadDirectory(customPath: customDir).path;
    final sheetHeight =
        (MediaQuery.sizeOf(context).height * 0.62).clamp(320.0, 500.0);

    return SafeArea(
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
              child: Row(
                children: [
                  const Icon(Icons.download_for_offline_outlined, size: 20, color: Color(0xFF3B82F6)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '下载管理 (${tasks.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (tasks.any((t) => !t.status.isActive))
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        textStyle: const TextStyle(fontSize: 12),
                      ),
                      onPressed: notifier.clearFinished,
                      child: const Text('清理已完成'),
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
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  const Icon(Icons.folder_outlined, size: 14, color: Colors.white54),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '保存目录：$saveDir',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Colors.white54),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: tasks.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          '暂无下载任务。\n可在播放窗口底栏点击「下载」按钮，或在剪贴板识别到 B站 / X / Jellyfin 链接时一键下载。',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: tasks.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final task = tasks[index];
                        return _DownloadTaskTile(
                          task: task,
                          onCancel: () => notifier.cancelDownload(task.id),
                          onRetry: () => notifier.retryDownload(task.id),
                          onRemove: () => notifier.removeTask(task.id),
                          onRevealInFolder: (PlatformActionsService.isDesktop &&
                                  task.savePath != null)
                              ? () => PlatformActionsService.revealFileInFolder(
                                    task.savePath!,
                                  )
                              : null,
                          onPlayLocal: task.savePath == null
                              ? null
                              : () async {
                                  final activeSlot =
                                      ref.read(layoutProvider).activeSlotId;
                                  final item = ref
                                      .read(mediaPickerProvider)
                                      .fromLocalPath(
                                        task.savePath!,
                                        title: task.title,
                                      );
                                  Navigator.of(context).pop();
                                  await ref
                                      .read(slotsProvider.notifier)
                                      .openMedia(activeSlot, item);
                                },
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

class _DownloadTaskTile extends StatelessWidget {
  const _DownloadTaskTile({
    required this.task,
    required this.onCancel,
    required this.onRetry,
    required this.onRemove,
    this.onRevealInFolder,
    this.onPlayLocal,
  });

  final DownloadTask task;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRemove;
  final VoidCallback? onRevealInFolder;
  final VoidCallback? onPlayLocal;

  @override
  Widget build(BuildContext context) {
    final statusColor = switch (task.status) {
      DownloadStatus.resolving ||
      DownloadStatus.downloading =>
        const Color(0xFF60A5FA),
      DownloadStatus.completed => const Color(0xFF22C55E),
      DownloadStatus.failed => Colors.redAccent,
      DownloadStatus.cancelled => Colors.white54,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                task.status.label,
                style: TextStyle(fontSize: 11, color: statusColor),
              ),
              const SizedBox(width: 6),
              if (task.status.isActive)
                IconButton(
                  tooltip: '取消下载',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onCancel,
                  icon: const Icon(
                    Icons.stop_circle_outlined,
                    color: Colors.amberAccent,
                  ),
                )
              else ...[
                if (task.status == DownloadStatus.completed &&
                    onPlayLocal != null)
                  _compactActionBtn(
                    onPressed: onPlayLocal!,
                    icon: Icons.play_arrow_rounded,
                    label: '播放',
                  ),
                if (task.status == DownloadStatus.completed &&
                    onRevealInFolder != null)
                  IconButton(
                    tooltip: '打开所在目录',
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    onPressed: onRevealInFolder,
                    icon: const Icon(Icons.folder_open_rounded, color: Colors.white70),
                  ),
                if (task.status == DownloadStatus.failed ||
                    task.status == DownloadStatus.cancelled)
                  _compactActionBtn(
                    onPressed: onRetry,
                    icon: Icons.refresh_rounded,
                    label: task.partFilePath != null ? '续传' : '重试',
                  ),
                IconButton(
                  tooltip: '移除记录',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onRemove,
                  icon: const Icon(Icons.delete_outline_rounded, color: Colors.white54),
                ),
              ],
            ],
          ),
          if (task.status.isActive) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: task.progress,
              minHeight: 4,
              borderRadius: BorderRadius.circular(999),
            ),
            const SizedBox(height: 4),
            Text(
              task.formattedProgress,
              style: const TextStyle(fontSize: 11, color: Colors.white60),
            ),
          ] else if (task.status == DownloadStatus.completed &&
              task.savePath != null) ...[
            const SizedBox(height: 3),
            Text(
              '${DownloadTask.formatBytes(task.receivedBytes)} · ${task.savePath}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Colors.white54),
            ),
          ] else if (task.errorMessage != null) ...[
            const SizedBox(height: 3),
            Text(
              task.errorMessage!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Colors.redAccent),
            ),
          ],
        ],
      ),
    );
  }

  Widget _compactActionBtn({
    required VoidCallback onPressed,
    required IconData icon,
    required String label,
  }) =>
      FilledButton.tonalIcon(
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          textStyle: const TextStyle(fontSize: 11),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 15),
        label: Text(label),
      );
}
