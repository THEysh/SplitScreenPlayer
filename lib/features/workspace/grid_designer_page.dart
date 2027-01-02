import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/grid_cell_spec.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';

/// 独立全屏「自由网格设计页」：集中承载行列调节、内置模板、我的自定义模板与画布合并/拆分
class GridDesignerPage extends ConsumerStatefulWidget {
  const GridDesignerPage({super.key});

  @override
  ConsumerState<GridDesignerPage> createState() => _GridDesignerPageState();
}

class _GridDesignerPageState extends ConsumerState<GridDesignerPage> {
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
      _cells = List<GridCellSpec>.from(cells);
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

  Future<void> _saveCurrentAsTemplate() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _SaveTemplateNameDialog(
        defaultName: '$_rows×$_columns (${_cells.length}窗)',
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;

    final template = SavedGridTemplate(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim(),
      rows: _rows,
      columns: _columns,
      cells: List<GridCellSpec>.unmodifiable(_cells),
    );
    await ref.read(settingsProvider.notifier).saveCustomGridTemplate(template);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已保存自定义模板「${template.name}」'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _applyAndPlay() {
    final occupied = {
      for (final s in ref.read(slotsProvider))
        if (s.hasMedia) s.slotId,
    };
    ref.read(layoutProvider.notifier).applyCustomGrid(
          rows: _rows,
          columns: _columns,
          cells: _cells,
          occupiedSlotIds: occupied,
        );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final slots = ref.watch(slotsProvider);
    final customTemplates = ref.watch(
      settingsProvider.select((s) => s.customGridTemplates),
    );
    final isNarrowAppBar = MediaQuery.sizeOf(context).width < 480;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF131720),
        title: Text(
          '自由网格 ($_rows×$_columns · ${_cells.length}窗)',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (isNarrowAppBar)
            IconButton(
              tooltip: '保存为自定义模板',
              onPressed: _saveCurrentAsTemplate,
              icon: const Icon(Icons.bookmark_add_outlined),
            )
          else
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              onPressed: _saveCurrentAsTemplate,
              icon: const Icon(Icons.bookmark_add_outlined, size: 16),
              label: const Text('保存模板'),
            ),
          const SizedBox(width: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
            onPressed: _applyAndPlay,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(isNarrowAppBar ? '应用' : '应用并播放'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 780;
            final controlPanel = _buildControlPanel(customTemplates);
            final canvasPanel = _buildCanvasPanel(slots);

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 310,
                    child: Container(
                      decoration: const BoxDecoration(
                        color: Color(0xFF131720),
                        border: Border(
                          right: BorderSide(color: Color(0xFF232936)),
                        ),
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: controlPanel,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: canvasPanel,
                    ),
                  ),
                ],
              );
            }

            return Column(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (constraints.maxHeight * 0.42).clamp(160.0, 280.0),
                  ),
                  child: Container(
                    width: double.infinity,
                    decoration: const BoxDecoration(
                      color: Color(0xFF131720),
                      border: Border(
                        bottom: BorderSide(color: Color(0xFF232936)),
                      ),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: controlPanel,
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: canvasPanel,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildControlPanel(List<SavedGridTemplate> customTemplates) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '行列设置',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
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
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => _setDimensions(_rows, _columns),
              icon: const Icon(Icons.restart_alt_rounded, size: 16),
              label: const Text('重置均分'),
            ),
          ],
        ),
        const Divider(height: 22),
        const Text(
          '内置快捷模板',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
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
        const Divider(height: 22),
        Row(
          children: [
            Text(
              '我的自定义模板 (${customTemplates.length})',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (customTemplates.isEmpty)
          const Text(
            '暂无自定义模板，拼好网格后点右上角「保存模板」即可复用。',
            style: TextStyle(fontSize: 12, color: Colors.white54),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final tpl in customTemplates)
                InputChip(
                  avatar: const Icon(
                    Icons.bookmark_rounded,
                    size: 15,
                    color: Color(0xFF60A5FA),
                  ),
                  label: Text(
                    tpl.name,
                    style: const TextStyle(fontSize: 12),
                  ),
                  onPressed: () => _applyPreset(
                    rows: tpl.rows,
                    columns: tpl.columns,
                    cells: tpl.cells,
                  ),
                  onDeleted: () => ref
                      .read(settingsProvider.notifier)
                      .deleteCustomGridTemplate(tpl.id),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildCanvasPanel(List<dynamic> slots) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: _mergeAnchor != null
                ? const Color(0x333B82F6)
                : const Color(0xFF131720),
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
                : '提示：先后点击两个格子可合并为跨行/跨列大窗；合并大窗右上角点拆分图标可还原；绿点代表当前已加载视频。',
            style: const TextStyle(fontSize: 12, color: Colors.white70),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const gap = 8.0;
              final cellW =
                  ((constraints.maxWidth - gap * (_columns - 1)) / _columns)
                      .clamp(1.0, double.infinity);
              final cellH =
                  ((constraints.maxHeight - gap * (_rows - 1)) / _rows)
                      .clamp(1.0, double.infinity);

              return Stack(
                children: [
                  for (final cell in _cells)
                    Positioned(
                      left: cell.col * (cellW + gap),
                      top: cell.row * (cellH + gap),
                      width: cell.colSpan * cellW + (cell.colSpan - 1) * gap,
                      height: cell.rowSpan * cellH + (cell.rowSpan - 1) * gap,
                      child: _GridCanvasCell(
                        cell: cell,
                        isSelected: _mergeAnchor?.slotId == cell.slotId,
                        hasMedia: slots[cell.slotId].hasMedia as bool,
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
    );
  }
}

class _SaveTemplateNameDialog extends StatefulWidget {
  const _SaveTemplateNameDialog({required this.defaultName});

  final String defaultName;

  @override
  State<_SaveTemplateNameDialog> createState() =>
      _SaveTemplateNameDialogState();
}

class _SaveTemplateNameDialogState extends State<_SaveTemplateNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.defaultName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dialogWidth =
        (MediaQuery.sizeOf(context).width - 40).clamp(240.0, 380.0);

    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: const Text('保存为自定义网格模板'),
      content: SizedBox(
        width: dialogWidth,
        child: TextField(
          controller: _controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '例如：4路看球 / 1主+5副',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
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
