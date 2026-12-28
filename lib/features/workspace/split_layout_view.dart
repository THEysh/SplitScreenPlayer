import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/grid_cell_spec.dart';
import '../../core/models/layout_state.dart';
import '../../providers/layout_provider.dart';
import 'video_pane.dart';

/// 分屏布局容器：支持 2窗分屏 / 3窗等分 / 3窗主从、拖拽分割条调比例、单独全屏
class SplitLayoutView extends ConsumerWidget {
  const SplitLayoutView({super.key});

  static const double _outerPadding = 8.0;
  static const double _handleThickness = 10.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 仅订阅排版结构字段：切换激活窗或收起顶部工具栏时不重建分屏容器
    final layout = ref.watch(
      layoutProvider.select(
        (s) => (
          layoutType: s.layoutType,
          slotOrder: s.slotOrder,
          fullscreenSlotId: s.fullscreenSlotId,
          twoPaneSplitRatio: s.twoPaneSplitRatio,
          primarySplitRatio: s.primarySplitRatio,
          secondarySplitRatio: s.secondarySplitRatio,
          gridRows: s.gridRows,
          gridColumns: s.gridColumns,
          gridCells: s.gridCells,
        ),
      ),
    );
    final notifier = ref.read(layoutProvider.notifier);
    final order = layout.slotOrder;

    if (layout.fullscreenSlotId != null) {
      return Padding(
        padding: const EdgeInsets.all(_outerPadding),
        child: VideoPane(
          key: ValueKey('video_pane_${layout.fullscreenSlotId}'),
          slotId: layout.fullscreenSlotId!,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(_outerPadding),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isLandscape = constraints.maxWidth >= constraints.maxHeight;
          return switch (layout.layoutType) {
            SplitLayoutType.twoEqual => _buildTwoSplit(
                order: order,
                isLandscape: isLandscape,
                constraints: constraints,
                ratio: layout.twoPaneSplitRatio,
                onRatioChanged: notifier.updateTwoPaneRatio,
                onReset: notifier.resetSplitRatios,
              ),
            SplitLayoutType.threeEqual => _buildThreeEqual(
                order: order,
                isLandscape: isLandscape,
              ),
            SplitLayoutType.masterDetail => _buildMasterDetail(
                order: order,
                isLandscape: isLandscape,
                constraints: constraints,
                primaryRatio: layout.primarySplitRatio,
                secondaryRatio: layout.secondarySplitRatio,
                onPrimaryRatioChanged: notifier.updatePrimaryRatio,
                onSecondaryRatioChanged: notifier.updateSecondaryRatio,
                onReset: notifier.resetSplitRatios,
              ),
            SplitLayoutType.customGrid => _buildCustomGrid(
                rows: layout.gridRows,
                columns: layout.gridColumns,
                cells: layout.gridCells,
                constraints: constraints,
              ),
          };
        },
      ),
    );
  }

  Widget _buildTwoSplit({
    required List<int> order,
    required bool isLandscape,
    required BoxConstraints constraints,
    required double ratio,
    required ValueChanged<double> onRatioChanged,
    required VoidCallback onReset,
  }) {
    final totalExtent = (isLandscape ? constraints.maxWidth : constraints.maxHeight) -
        _handleThickness;
    final safeExtent = totalExtent > 100 ? totalExtent : 100.0;
    final firstFlex = (ratio * 1000).round().clamp(200, 800);
    final secondFlex = 1000 - firstFlex;

    final children = [
      Expanded(
        flex: firstFlex,
        child: VideoPane(
          key: ValueKey('video_pane_${order[0]}'),
          slotId: order[0],
        ),
      ),
      _SplitHandle(
        axis: isLandscape ? Axis.vertical : Axis.horizontal,
        thickness: _handleThickness,
        onDragDelta: (delta) => onRatioChanged(ratio + delta / safeExtent),
        onDoubleTap: onReset,
      ),
      Expanded(
        flex: secondFlex,
        child: VideoPane(
          key: ValueKey('video_pane_${order[1]}'),
          slotId: order[1],
        ),
      ),
    ];

    return isLandscape ? Row(children: children) : Column(children: children);
  }

  Widget _buildThreeEqual({
    required List<int> order,
    required bool isLandscape,
  }) {
    final children = [
      Expanded(
        child: VideoPane(
          key: ValueKey('video_pane_${order[0]}'),
          slotId: order[0],
        ),
      ),
      SizedBox(
        width: isLandscape ? 8 : 0,
        height: isLandscape ? 0 : 8,
      ),
      Expanded(
        child: VideoPane(
          key: ValueKey('video_pane_${order[1]}'),
          slotId: order[1],
        ),
      ),
      SizedBox(
        width: isLandscape ? 8 : 0,
        height: isLandscape ? 0 : 8,
      ),
      Expanded(
        child: VideoPane(
          key: ValueKey('video_pane_${order[2]}'),
          slotId: order[2],
        ),
      ),
    ];
    return isLandscape ? Row(children: children) : Column(children: children);
  }

  Widget _buildMasterDetail({
    required List<int> order,
    required bool isLandscape,
    required BoxConstraints constraints,
    required double primaryRatio,
    required double secondaryRatio,
    required ValueChanged<double> onPrimaryRatioChanged,
    required ValueChanged<double> onSecondaryRatioChanged,
    required VoidCallback onReset,
  }) {
    final primaryExtent =
        (isLandscape ? constraints.maxWidth : constraints.maxHeight) -
            _handleThickness;
    final secondaryExtent =
        (isLandscape ? constraints.maxHeight : constraints.maxWidth) -
            _handleThickness;
    final safePrimary = primaryExtent > 100 ? primaryExtent : 100.0;
    final safeSecondary = secondaryExtent > 100 ? secondaryExtent : 100.0;

    final primaryFlex = (primaryRatio * 1000).round().clamp(200, 800);
    final sideFlex = 1000 - primaryFlex;
    final secondaryFirstFlex = (secondaryRatio * 1000).round().clamp(200, 800);
    final secondarySecondFlex = 1000 - secondaryFirstFlex;

    final masterPane = Expanded(
      flex: primaryFlex,
      child: VideoPane(
        key: ValueKey('video_pane_${order[0]}'),
        slotId: order[0],
      ),
    );

    final secondaryChildren = [
      Expanded(
        flex: secondaryFirstFlex,
        child: VideoPane(
          key: ValueKey('video_pane_${order[1]}'),
          slotId: order[1],
        ),
      ),
      _SplitHandle(
        axis: isLandscape ? Axis.horizontal : Axis.vertical,
        thickness: _handleThickness,
        onDragDelta: (delta) =>
            onSecondaryRatioChanged(secondaryRatio + delta / safeSecondary),
        onDoubleTap: onReset,
      ),
      Expanded(
        flex: secondarySecondFlex,
        child: VideoPane(
          key: ValueKey('video_pane_${order[2]}'),
          slotId: order[2],
        ),
      ),
    ];

    final detailGroup = Expanded(
      flex: sideFlex,
      child: isLandscape
          ? Column(children: secondaryChildren)
          : Row(children: secondaryChildren),
    );

    final mainHandle = _SplitHandle(
      axis: isLandscape ? Axis.vertical : Axis.horizontal,
      thickness: _handleThickness,
      onDragDelta: (delta) =>
          onPrimaryRatioChanged(primaryRatio + delta / safePrimary),
      onDoubleTap: onReset,
    );

    if (isLandscape) {
      return Row(
        children: [
          masterPane,
          mainHandle,
          detailGroup,
        ],
      );
    }
    return Column(
      children: [
        masterPane,
        mainHandle,
        detailGroup,
      ],
    );
  }

  Widget _buildCustomGrid({
    required int rows,
    required int columns,
    required List<GridCellSpec> cells,
    required BoxConstraints constraints,
  }) {
    const gap = 8.0;
    final safeRows = rows.clamp(1, 4);
    final safeCols = columns.clamp(1, 4);
    final cellW =
        ((constraints.maxWidth - gap * (safeCols - 1)) / safeCols).clamp(1.0, double.infinity);
    final cellH =
        ((constraints.maxHeight - gap * (safeRows - 1)) / safeRows).clamp(1.0, double.infinity);

    return Stack(
      children: [
        for (final cell in cells)
          Positioned(
            left: cell.col * (cellW + gap),
            top: cell.row * (cellH + gap),
            width: cell.colSpan * cellW + (cell.colSpan - 1) * gap,
            height: cell.rowSpan * cellH + (cell.rowSpan - 1) * gap,
            child: VideoPane(
              key: ValueKey('video_pane_${cell.slotId}'),
              slotId: cell.slotId,
            ),
          ),
      ],
    );
  }
}

/// 可拖拽分割条（双击重置默认比例）
class _SplitHandle extends StatefulWidget {
  const _SplitHandle({
    required this.axis,
    required this.thickness,
    required this.onDragDelta,
    required this.onDoubleTap,
  });

  final Axis axis;
  final double thickness;
  final ValueChanged<double> onDragDelta;
  final VoidCallback onDoubleTap;

  @override
  State<_SplitHandle> createState() => _SplitHandleState();
}

class _SplitHandleState extends State<_SplitHandle> {
  bool _hovered = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final isVerticalBar = widget.axis == Axis.vertical;
    final active = _hovered || _dragging;

    return Tooltip(
      message: '拖拽调整窗口比例（双击重置）',
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: isVerticalBar
            ? SystemMouseCursors.resizeColumn
            : SystemMouseCursors.resizeRow,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: widget.onDoubleTap,
          onPanStart: (_) => setState(() => _dragging = true),
          onPanEnd: (_) => setState(() => _dragging = false),
          onPanCancel: () => setState(() => _dragging = false),
          onPanUpdate: (details) {
            final delta = isVerticalBar ? details.delta.dx : details.delta.dy;
            widget.onDragDelta(delta);
          },
          child: SizedBox(
            width: isVerticalBar ? widget.thickness : double.infinity,
            height: isVerticalBar ? double.infinity : widget.thickness,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: isVerticalBar ? (active ? 4 : 2) : (active ? 48 : 32),
                height: isVerticalBar ? (active ? 48 : 32) : (active ? 4 : 2),
                decoration: BoxDecoration(
                  color: active
                      ? const Color(0xFF3B82F6)
                      : const Color(0xFF2D3545),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
