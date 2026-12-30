import 'package:material_ui/material_ui.dart';

import '../../core/models/layout_state.dart';
import '../../core/services/platform_actions_service.dart';

/// 主工作区顶部工具栏：布局切换（点「自由网格」直接进入设计页）、多路音频策略、一键静音、剪贴板、收起与设置
class WorkspaceTopToolbar extends StatelessWidget {
  const WorkspaceTopToolbar({
    super.key,
    required this.layout,
    required this.audioPolicy,
    required this.onLayoutChanged,
    required this.onOpenGridDesigner,
    required this.onAudioPolicyChanged,
    required this.onSoloActive,
    required this.onUnmuteAll,
    required this.onExitFullscreen,
    required this.onCheckClipboard,
    required this.onOpenIptv,
    required this.onOpenDownloads,
    required this.activeDownloadCount,
    this.orientationLock = OrientationLockMode.auto,
    this.onCycleOrientationLock,
    required this.onCollapseToolbar,
    required this.onOpenSettings,
  });

  final LayoutState layout;
  final AudioPolicy audioPolicy;
  final ValueChanged<SplitLayoutType> onLayoutChanged;
  final VoidCallback onOpenGridDesigner;
  final ValueChanged<AudioPolicy> onAudioPolicyChanged;
  final VoidCallback onSoloActive;
  final VoidCallback onUnmuteAll;
  final VoidCallback onExitFullscreen;
  final VoidCallback onCheckClipboard;
  final VoidCallback onOpenIptv;
  final VoidCallback onOpenDownloads;
  final int activeDownloadCount;
  final OrientationLockMode orientationLock;
  final VoidCallback? onCycleOrientationLock;
  final VoidCallback onCollapseToolbar;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final isCompactScreen = MediaQuery.sizeOf(context).width < 520;
    final isGridActive = layout.layoutType == SplitLayoutType.customGrid;

    final scrollableControls = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          if (!isCompactScreen) ...[
            const Icon(
              Icons.grid_view_rounded,
              size: 20,
              color: Color(0xFF3B82F6),
            ),
            const SizedBox(width: 8),
            const Text(
              'SplitScreenPlayer',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
              ),
            ),
            const SizedBox(width: 16),
          ],
          if (layout.fullscreenSlotId != null) ...[
            FilledButton.icon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(fontSize: 12),
              ),
              onPressed: onExitFullscreen,
              icon: const Icon(Icons.fullscreen_exit_rounded, size: 16),
              label: Text(
                '退出窗口 ${layout.fullscreenSlotId! + 1} 全屏 (Esc)',
              ),
            ),
            const SizedBox(width: 12),
          ],
          // 统一的 3 项布局栏：点击「自由网格」直接进入独立设计页
          _LayoutModeBar(
            currentType: layout.layoutType,
            gridLabel: isGridActive
                ? '自由网格 (${layout.gridRows}×${layout.gridColumns})'
                : '自由网格',
            onSelectStandard: onLayoutChanged,
            onTapFreeGrid: onOpenGridDesigner,
          ),
          const SizedBox(width: 12),
          SegmentedButton<AudioPolicy>(
            showSelectedIcon: false,
            style: ButtonStyle(
              visualDensity: VisualDensity.compact,
              textStyle: WidgetStateProperty.all(
                const TextStyle(fontSize: 12),
              ),
            ),
            segments: const [
              ButtonSegment(
                value: AudioPolicy.allActive,
                icon: Icon(Icons.surround_sound_outlined, size: 16),
                label: Text('全部出声'),
              ),
              ButtonSegment(
                value: AudioPolicy.activeOnly,
                icon: Icon(Icons.spatial_audio_off_outlined, size: 16),
                label: Text('仅激活窗口'),
              ),
            ],
            selected: {audioPolicy},
            onSelectionChanged: (selection) =>
                onAudioPolicyChanged(selection.first),
          ),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12),
            ),
            onPressed: onSoloActive,
            icon: const Icon(Icons.volume_off_outlined, size: 16),
            label: Text('静音其他 (保留窗口 ${layout.activeSlotId + 1})'),
          ),
          const SizedBox(width: 6),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12),
            ),
            onPressed: onUnmuteAll,
            child: const Text('全部取消静音'),
          ),
        ],
      ),
    );

    final actionButtons = <Widget>[
      IconButton(
        tooltip: 'IPTV / M3U 频道',
        visualDensity: VisualDensity.compact,
        onPressed: onOpenIptv,
        icon: const Icon(Icons.live_tv_rounded, size: 19),
      ),
      IconButton(
        tooltip: '检测剪贴板视频链接',
        visualDensity: VisualDensity.compact,
        onPressed: onCheckClipboard,
        icon: const Icon(Icons.content_paste_go_rounded, size: 19),
      ),
      IconButton(
        tooltip: activeDownloadCount > 0
            ? '下载管理（$activeDownloadCount 个进行中）'
            : '下载管理',
        visualDensity: VisualDensity.compact,
        onPressed: onOpenDownloads,
        icon: Badge(
          isLabelVisible: activeDownloadCount > 0,
          label: Text('$activeDownloadCount'),
          child: const Icon(Icons.download_for_offline_outlined, size: 19),
        ),
      ),
      if (PlatformActionsService.isMobile && onCycleOrientationLock != null)
        IconButton(
          tooltip: '屏幕方向：${orientationLock.label}（点击切换）',
          visualDensity: VisualDensity.compact,
          onPressed: onCycleOrientationLock,
          icon: Icon(
            switch (orientationLock) {
              OrientationLockMode.auto => Icons.screen_rotation_outlined,
              OrientationLockMode.landscape =>
                Icons.screen_lock_landscape_rounded,
              OrientationLockMode.portrait =>
                Icons.screen_lock_portrait_rounded,
            },
            size: 19,
            color: orientationLock == OrientationLockMode.auto
                ? null
                : const Color(0xFF60A5FA),
          ),
        ),
      IconButton(
        tooltip: '收起顶部工具栏 (T)',
        visualDensity: VisualDensity.compact,
        onPressed: onCollapseToolbar,
        icon: const Icon(Icons.keyboard_arrow_up_rounded),
      ),
      IconButton(
        tooltip: '设置与常用视频源',
        visualDensity: VisualDensity.compact,
        onPressed: onOpenSettings,
        icon: const Icon(Icons.settings_outlined),
      ),
    ];

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isCompactScreen ? 10 : 12,
        vertical: isCompactScreen ? 6 : 8,
      ),
      decoration: const BoxDecoration(
        color: Color(0xFF131720),
        border: Border(
          bottom: BorderSide(color: Color(0xFF232936)),
        ),
      ),
      child: isCompactScreen
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.grid_view_rounded,
                      size: 18,
                      color: Color(0xFF3B82F6),
                    ),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'SplitScreen',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    ...actionButtons,
                  ],
                ),
                const SizedBox(height: 4),
                scrollableControls,
              ],
            )
          : Row(
              children: [
                Expanded(child: scrollableControls),
                const SizedBox(width: 4),
                ...actionButtons,
              ],
            ),
    );
  }
}

/// 自定义分段布局条：支持在已选中「自由网格」时再次点击重新进入设计页
class _LayoutModeBar extends StatelessWidget {
  const _LayoutModeBar({
    required this.currentType,
    required this.gridLabel,
    required this.onSelectStandard,
    required this.onTapFreeGrid,
  });

  final SplitLayoutType currentType;
  final String gridLabel;
  final ValueChanged<SplitLayoutType> onSelectStandard;
  final VoidCallback onTapFreeGrid;

  @override
  Widget build(BuildContext context) {
    final items = <({
      SplitLayoutType type,
      IconData icon,
      String label,
      VoidCallback onTap,
    })>[
      (
        type: SplitLayoutType.twoEqual,
        icon: Icons.view_column_outlined,
        label: '2窗分屏',
        onTap: () => onSelectStandard(SplitLayoutType.twoEqual),
      ),
      (
        type: SplitLayoutType.threeEqual,
        icon: Icons.view_week_outlined,
        label: '3窗等分',
        onTap: () => onSelectStandard(SplitLayoutType.threeEqual),
      ),
      (
        type: SplitLayoutType.customGrid,
        icon: Icons.grid_on_rounded,
        label: gridLabel,
        onTap: onTapFreeGrid,
      ),
    ];

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Container(
                width: 1,
                height: 28,
                color: const Color(0xFF334155),
              ),
            Material(
              color: currentType == items[i].type
                  ? const Color(0xFF1E3A5F)
                  : Colors.transparent,
              child: InkWell(
                onTap: items[i].onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        items[i].icon,
                        size: 15,
                        color: currentType == items[i].type
                            ? const Color(0xFF93C5FD)
                            : Colors.white70,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        items[i].label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: currentType == items[i].type
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: currentType == items[i].type
                              ? Colors.white
                              : Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
