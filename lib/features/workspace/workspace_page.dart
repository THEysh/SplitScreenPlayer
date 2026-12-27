import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/layout_state.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';
import '../settings/settings_page.dart';
import 'grid_designer_dialog.dart';
import 'split_layout_view.dart';

/// 主工作区页面：全局顶部工具栏 + 分屏容器 + 快捷键 + 后台生命周期策略
class WorkspacePage extends ConsumerStatefulWidget {
  const WorkspacePage({super.key});

  @override
  ConsumerState<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends ConsumerState<WorkspacePage> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onPause: () => ref.read(slotsProvider.notifier).handleAppPaused(),
      onHide: () => ref.read(slotsProvider.notifier).handleAppPaused(),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(slotsProvider.notifier).initializeFromStorage();
      }
    });
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = ref.watch(layoutProvider);
    final audioPolicy = ref.watch(audioPolicyProvider);
    final layoutNotifier = ref.read(layoutProvider.notifier);
    final audioNotifier = ref.read(audioPolicyProvider.notifier);
    final slotsNotifier = ref.read(slotsProvider.notifier);

    void activateVisibleIndex(int idx) {
      final visible = layout.visibleSlotIds;
      if (idx >= 0 && idx < visible.length) {
        layoutNotifier.setActiveSlot(visible[idx]);
      }
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () {
          slotsNotifier.playOrPause(layout.activeSlotId);
        },
        const SingleActivator(LogicalKeyboardKey.keyM): () {
          slotsNotifier.toggleMute(layout.activeSlotId);
        },
        const SingleActivator(LogicalKeyboardKey.keyF): () {
          layoutNotifier.toggleFullscreen(layout.activeSlotId);
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          layoutNotifier.exitFullscreen();
        },
        const SingleActivator(LogicalKeyboardKey.keyT): () {
          layoutNotifier.toggleToolbarVisible();
        },
        const SingleActivator(LogicalKeyboardKey.digit1): () =>
            activateVisibleIndex(0),
        const SingleActivator(LogicalKeyboardKey.digit2): () =>
            activateVisibleIndex(1),
        const SingleActivator(LogicalKeyboardKey.digit3): () =>
            activateVisibleIndex(2),
        const SingleActivator(LogicalKeyboardKey.digit4): () =>
            activateVisibleIndex(3),
        const SingleActivator(LogicalKeyboardKey.digit5): () =>
            activateVisibleIndex(4),
        const SingleActivator(LogicalKeyboardKey.digit6): () =>
            activateVisibleIndex(5),
        const SingleActivator(LogicalKeyboardKey.digit7): () =>
            activateVisibleIndex(6),
        const SingleActivator(LogicalKeyboardKey.digit8): () =>
            activateVisibleIndex(7),
        const SingleActivator(LogicalKeyboardKey.digit9): () =>
            activateVisibleIndex(8),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          slotsNotifier.seekRelative(
            layout.activeSlotId,
            const Duration(seconds: -5),
          );
        },
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {
          slotsNotifier.seekRelative(
            layout.activeSlotId,
            const Duration(seconds: 5),
          );
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      transitionBuilder: (child, animation) {
                        return SizeTransition(
                          sizeFactor: animation,
                          alignment: Alignment.topCenter,
                          child: child,
                        );
                      },
                      child: layout.isToolbarVisible
                          ? _TopToolbar(
                              key: const ValueKey('top_toolbar_visible'),
                              layout: layout,
                              audioPolicy: audioPolicy,
                              onLayoutChanged: layoutNotifier.setLayoutType,
                              onOpenGridDesigner: () => showGridDesignerDialog(
                                context: context,
                                ref: ref,
                              ),
                              onAudioPolicyChanged: audioNotifier.setPolicy,
                              onSoloActive: () =>
                                  slotsNotifier.soloSlot(layout.activeSlotId),
                              onUnmuteAll: slotsNotifier.unmuteAll,
                              onExitFullscreen: layoutNotifier.exitFullscreen,
                              onCollapseToolbar:
                                  layoutNotifier.toggleToolbarVisible,
                              onOpenSettings: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const SettingsPage(),
                                  ),
                                );
                              },
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('top_toolbar_hidden'),
                            ),
                    ),
                    const Expanded(child: SplitLayoutView()),
                  ],
                ),
                if (!layout.isToolbarVisible)
                  Positioned(
                    top: 6,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Material(
                        color: const Color(0xBB131720),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                          side: const BorderSide(color: Color(0xFF334155)),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: layoutNotifier.toggleToolbarVisible,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: Colors.white70,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  '展开工具栏',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TopToolbar extends StatelessWidget {
  const _TopToolbar({
    super.key,
    required this.layout,
    required this.audioPolicy,
    required this.onLayoutChanged,
    required this.onOpenGridDesigner,
    required this.onAudioPolicyChanged,
    required this.onSoloActive,
    required this.onUnmuteAll,
    required this.onExitFullscreen,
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
  final VoidCallback onCollapseToolbar;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF131720),
        border: Border(
          bottom: BorderSide(color: Color(0xFF232936)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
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
                  SegmentedButton<SplitLayoutType>(
                    showSelectedIcon: false,
                    style: ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      textStyle: WidgetStateProperty.all(
                        const TextStyle(fontSize: 12),
                      ),
                    ),
                    segments: const [
                      ButtonSegment(
                        value: SplitLayoutType.twoEqual,
                        icon: Icon(Icons.view_column_outlined, size: 16),
                        label: Text('2窗分屏'),
                      ),
                      ButtonSegment(
                        value: SplitLayoutType.threeEqual,
                        icon: Icon(Icons.view_week_outlined, size: 16),
                        label: Text('3窗等分'),
                      ),
                      ButtonSegment(
                        value: SplitLayoutType.masterDetail,
                        icon: Icon(Icons.dashboard_outlined, size: 16),
                        label: Text('3窗主从'),
                      ),
                      ButtonSegment(
                        value: SplitLayoutType.customGrid,
                        icon: Icon(Icons.grid_on_rounded, size: 16),
                        label: Text('自由网格'),
                      ),
                    ],
                    selected: {layout.layoutType},
                    onSelectionChanged: (selection) =>
                        onLayoutChanged(selection.first),
                  ),
                  if (layout.layoutType == SplitLayoutType.customGrid) ...[
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        textStyle: const TextStyle(fontSize: 12),
                      ),
                      onPressed: onOpenGridDesigner,
                      icon: const Icon(Icons.tune_rounded, size: 16),
                      label: Text(
                        '设计网格 (${layout.gridRows}×${layout.gridColumns} · ${layout.gridCells.length}窗)',
                      ),
                    ),
                  ],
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
            ),
          ),
          const SizedBox(width: 4),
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
        ],
      ),
    );
  }
}
