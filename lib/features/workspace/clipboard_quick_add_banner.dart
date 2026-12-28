import 'package:material_ui/material_ui.dart';

import '../../core/utils/video_url_detector.dart';

/// 剪贴板智能识别轻提示条：支持一键加入空窗或指定窗口
class ClipboardQuickAddBanner extends StatelessWidget {
  const ClipboardQuickAddBanner({
    super.key,
    required this.url,
    required this.visibleSlotIds,
    required this.emptyTargetSlotId,
    required this.onAddToSlot,
    required this.onDismiss,
  });

  final String url;
  final List<int> visibleSlotIds;
  final int emptyTargetSlotId;
  final ValueChanged<int> onAddToSlot;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final quickSlots = visibleSlotIds.take(4).toList(growable: false);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: const BoxDecoration(
        color: Color(0xFF172554),
        border: Border(
          bottom: BorderSide(color: Color(0xFF3B82F6)),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.link_rounded,
            size: 16,
            color: Color(0xFF93C5FD),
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
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.white,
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
                      side: const BorderSide(color: Color(0xFF60A5FA)),
                      foregroundColor: Colors.white,
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                    onPressed: () => onAddToSlot(slotId),
                    child: Text('窗口 ${slotId + 1}'),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: '忽略',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, color: Colors.white70),
          ),
        ],
      ),
    );
  }
}
