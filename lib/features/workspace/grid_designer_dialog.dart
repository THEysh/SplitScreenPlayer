import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/grid_cell_spec.dart';
import '../../providers/layout_provider.dart';
import '../../providers/slot_providers.dart';

/// 打开自由网格设计器弹窗
Future<void> showGridDesignerDialog({
  required BuildContext context,
  required WidgetRef ref,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => const _GridDesignerDialog(),
  );
}

class _GridDesignerDialog extends ConsumerStatefulWidget {
  const _GridDesignerDialog();

  @override
  ConsumerState<_GridDesignerDialog> createState() =>
      _GridDesignerDialogState();
}

class _GridDesignerDialogState extends ConsumerState<_GridDesignerDialog> {
  late int _rows;
  late int _columns;
  late List<GridCellSpec> _cells;
  GridCellSpec? _mergeAnchor;

  @override
  void initState() {
    super.initState();
    final layout = ref.read(layoutProvider);
    _rows = layout.gridRows;
    _columns = layout.gridColumns;
    _cells = List<GridCellSpec>.from(layout.gridCells);
  }

  void _setDimensions(int rows, int columns) {
    final nextRows = rows.clamp(1, 4);
    final nextCols = columns.clamp(1, 4);
    setState(() {
      _rows = nextRows;
      _columns = nextCols;
      _cells = GridCellSpec.uniform(rows: nextRows, columns: nextCols);
      _mergeAnchor = null;
    });
  }

  void _applyPreset({
    required int rows,
    required int columns,
    required List<GridCellSpec> cells,
  }) {
    setState(() {
      _rows = rows;
      _columns = columns;
      _cells = cells;
      _mergeAnchor = null;
    });
  }

  void _onCellTap(GridCellSpec cell) {
    if (_mergeAnchor == null) {
      setState(() => _mergeAnchor = cell);
      return;
    }

    if (_mergeAnchor!.slotId == cell.slotId) {
      setState(() => _mergeAnchor = null);
      return;
    }

    final anchor = _mergeAnchor!;
    final minR = anchor.row < cell.row ? anchor.row : cell.row;
    final maxR = anchor.endRow > cell.endRow ? anchor.endRow : cell.endRow;
    final minC = anchor.col < cell.col ? anchor.col : cell.col;
    final maxC = anchor.endCol > cell.endCol ? anchor.endCol : cell.endCol;

    setState(() {
      _cells = GridCellSpec.mergeRegion(
        currentCells: _cells,
        rows: _rows,
        columns: _columns,
        startRow: minR,
        startCol: minC,
        endRow: maxR,
        endCol: maxC,
      );
      _mergeAnchor = null;
    });
  }

  void _splitCell(int slotId) {
    setState(() {
      _cells = GridCellSpec.splitCell(
        currentCells: _cells,
        targetSlotId: slotId,
      );
      _mergeAnchor = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final slots = ref.watch(slotsProvider);

    final screenSize = MediaQuery.sizeOf(context);
    final dialogWidth = (screenSize.width - 36).clamp(280.0, 580.0);
    final canvasHeight = (screenSize.height * 0.28).clamp(180.0, 280.0);

    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      title: Row(
        children: [
          const Icon(Icons.grid_on_rounded, size: 20, color: Color(0xFF3B82F6)),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              '自由网格设计器',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${_cells.length} 窗',
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ],
      ),
      content: SizedBox(
        width: dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 快捷预设
              const Text(
                '快捷模板：',
                style: TextStyle(fontSize: 12, color: Colors.white60),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ActionChip(
                    label: const Text('2×2 (4窗)'),
                    onPressed: () => _setDimensions(2, 2),
                  ),
                  ActionChip(
                    label: const Text('2×3 (6窗)'),
                    onPressed: () => _setDimensions(2, 3),
                  ),
                  ActionChip(
                    label: const Text('3×3 (9窗)'),
                    onPressed: () => _setDimensions(3, 3),
                  ),
                  ActionChip(
                    label: const Text('1大+5小 (3×3)'),
                    onPressed: () {
                      final base = GridCellSpec.uniform(rows: 3, columns: 3);
                      _applyPreset(
                        rows: 3,
                        columns: 3,
                        cells: GridCellSpec.mergeRegion(
                          currentCells: base,
                          rows: 3,
                          columns: 3,
                          startRow: 0,
                          startCol: 0,
                          endRow: 1,
                          endCol: 1,
                        ),
                      );
                    },
                  ),
                  ActionChip(
                    label: const Text('1大+7小 (4×4)'),
                    onPressed: () {
                      final base = GridCellSpec.uniform(rows: 4, columns: 4);
                      _applyPreset(
                        rows: 4,
                        columns: 4,
                        cells: GridCellSpec.mergeRegion(
                          currentCells: base,
                          rows: 4,
                          columns: 4,
                          startRow: 0,
                          startCol: 0,
                          endRow: 2,
                          endCol: 2,
                        ),
                      );
                    },
                  ),
                  ActionChip(
                    label: const Text('4×4 (16窗)'),
                    onPressed: () => _setDimensions(4, 4),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // 行列自由调节
              Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _DimensionStepper(
                    label: '行数',
                    value: _rows,
                    onChanged: (v) => _setDimensions(v, _columns),
                  ),
                  _DimensionStepper(
                    label: '列数',
                    value: _columns,
                    onChanged: (v) => _setDimensions(_rows, v),
                  ),
                  TextButton.icon(
                    onPressed: () => _setDimensions(_rows, _columns),
                    icon: const Icon(Icons.restart_alt_rounded, size: 16),
                    label: const Text('重置为均分'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 操作提示
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _mergeAnchor != null
                      ? const Color(0x333B82F6)
                      : const Color(0xFF0E1117),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: _mergeAnchor != null
                        ? const Color(0xFF3B82F6)
                        : const Color(0xFF232936),
                  ),
                ),
                child: Text(
                  _mergeAnchor != null
                      ? '已选中「窗口 ${_mergeAnchor!.slotId + 1}」—— 请点击另一格合并为大窗（再次点击自己取消）'
                      : '提示：先点击一个格子，再点击另一格即可合并为跨行/跨列大窗；合并大格右上角可一键拆分。',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ),
              const SizedBox(height: 12),
              // 交互式网格画布
              SizedBox(
                height: canvasHeight,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const gap = 6.0;
                    final cellW =
                        (constraints.maxWidth - gap * (_columns - 1)) /
                            _columns;
                    final cellH =
                        (constraints.maxHeight - gap * (_rows - 1)) / _rows;

                    return Stack(
                      children: [
                        for (final cell in _cells)
                          Positioned(
                            left: cell.col * (cellW + gap),
                            top: cell.row * (cellH + gap),
                            width:
                                cell.colSpan * cellW + (cell.colSpan - 1) * gap,
                            height:
                                cell.rowSpan * cellH + (cell.rowSpan - 1) * gap,
                            child: _GridCanvasCell(
                              cell: cell,
                              isSelected: _mergeAnchor?.slotId == cell.slotId,
                              hasMedia: slots[cell.slotId].hasMedia,
                              onTap: () => _onCellTap(cell),
                              onSplit: (cell.rowSpan > 1 || cell.colSpan > 1)
                                  ? () => _splitCell(cell.slotId)
                                  : null,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton.icon(
          onPressed: () {
            ref.read(layoutProvider.notifier).applyCustomGrid(
                  rows: _rows,
                  columns: _columns,
                  cells: _cells,
                );
            Navigator.of(context).pop();
          },
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text('应用网格布局'),
        ),
      ],
    );
  }
}

class _DimensionStepper extends StatelessWidget {
  const _DimensionStepper({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label：', style: const TextStyle(fontSize: 12)),
        IconButton(
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          onPressed: value > 1 ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove_circle_outline),
        ),
        SizedBox(
          width: 20,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        IconButton(
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          onPressed: value < 4 ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
  }
}

class _GridCanvasCell extends StatelessWidget {
  const _GridCanvasCell({
    required this.cell,
    required this.isSelected,
    required this.hasMedia,
    required this.onTap,
    this.onSplit,
  });

  final GridCellSpec cell;
  final bool isSelected;
  final bool hasMedia;
  final VoidCallback onTap;
  final VoidCallback? onSplit;

  @override
  Widget build(BuildContext context) {
    final isMerged = cell.rowSpan > 1 || cell.colSpan > 1;
    return Material(
      color: isSelected
          ? const Color(0xFF1D4ED8)
          : (isMerged ? const Color(0xFF1E293B) : const Color(0xFF0E141F)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: isSelected
              ? const Color(0xFF60A5FA)
              : (isMerged ? const Color(0xFF3B82F6) : const Color(0xFF2B3548)),
          width: isSelected ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasMedia)
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.only(right: 5),
                          decoration: const BoxDecoration(
                            color: Color(0xFF22C55E),
                            shape: BoxShape.circle,
                          ),
                        ),
                      Text(
                        '窗口 ${cell.slotId + 1}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  if (isMerged)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '${cell.colSpan}×${cell.rowSpan} 大窗',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF93C5FD),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (onSplit != null)
              Positioned(
                top: 2,
                right: 2,
                child: IconButton(
                  tooltip: '拆分还原',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  onPressed: onSplit,
                  icon: const Icon(
                    Icons.call_split_rounded,
                    color: Colors.amberAccent,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
