import 'package:material_ui/material_ui.dart';

import '../../core/utils/video_url_detector.dart';

/// 剪贴板智能识别轻提示条：低饱和深空配色融入整体界面，支持一键入窗或直接下载
class ClipboardQuickAddBanner extends StatelessWidget {
  const ClipboardQuickAddBanner({
    super.key,
    required this.url,
    required this.visibleSlotIds,
    required this.emptyTargetSlotId,
    required this.onAddToSlot,
    required this.onDownload,
    required this.onDismiss,
  });

  final String url;
  final List<int> visibleSlotIds;
  final int emptyTargetSlotId;
  final ValueChanged<int> onAddToSlot;
  final VoidCallback onDownload;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final quickSlots = visibleSlotIds.take(4).toList(growable: false);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: const BoxDecoration(
        color: Color(0xFF141C2B),
        border: Border(
          bottom: BorderSide(color: Color(0xFF263248)),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.link_rounded,
            size: 15,
            color: Color(0xFF60A5FA),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '检测到视频链接：${summarizeVideoUrl(url)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFE5E7EB),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    textStyle: const TextStyle(fontSize: 11),
                  ),
                  onPressed: () => onAddToSlot(emptyTargetSlotId),
                  child: Text('一键入空窗 (#${emptyTargetSlotId + 1})'),
                ),
                for (final slotId in quickSlots)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                    onPressed: () => onAddToSlot(slotId),
                    child: Text('窗口 ${slotId + 1}'),
                  ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    textStyle: const TextStyle(fontSize: 11),
                  ),
                  onPressed: onDownload,
                  icon: const Icon(Icons.download_rounded, size: 14),
                  label: const Text('直接下载'),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '忽略',
            iconSize: 17,
            visualDensity: VisualDensity.compact,
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, color: Colors.white60),
          ),
        ],
      ),
    );
  }
}
