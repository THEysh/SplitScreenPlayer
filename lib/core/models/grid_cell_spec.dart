/// 自由网格中的单个视频格子定义（支持任意跨行/跨列合并）
class GridCellSpec {
  const GridCellSpec({
    required this.slotId,
    required this.row,
    required this.col,
    this.rowSpan = 1,
    this.colSpan = 1,
  });

  final int slotId;
  final int row;
  final int col;
  final int rowSpan;
  final int colSpan;

  int get endRow => row + rowSpan - 1;
  int get endCol => col + colSpan - 1;

  bool contains(int r, int c) =>
      r >= row && r <= endRow && c >= col && c <= endCol;

  GridCellSpec copyWith({
    int? slotId,
    int? row,
    int? col,
    int? rowSpan,
    int? colSpan,
  }) {
    return GridCellSpec(
      slotId: slotId ?? this.slotId,
      row: row ?? this.row,
      col: col ?? this.col,
      rowSpan: rowSpan ?? this.rowSpan,
      colSpan: colSpan ?? this.colSpan,
    );
  }

  Map<String, dynamic> toJson() => {
        'slotId': slotId,
        'row': row,
        'col': col,
        'rowSpan': rowSpan,
        'colSpan': colSpan,
      };

  factory GridCellSpec.fromJson(Map<String, dynamic> json) {
    return GridCellSpec(
      slotId: (json['slotId'] as num?)?.toInt() ?? 0,
      row: (json['row'] as num?)?.toInt() ?? 0,
      col: (json['col'] as num?)?.toInt() ?? 0,
      rowSpan: ((json['rowSpan'] as num?)?.toInt() ?? 1).clamp(1, 4),
      colSpan: ((json['colSpan'] as num?)?.toInt() ?? 1).clamp(1, 4),
    );
  }

  /// 生成均匀的 rows × cols 网格
  static List<GridCellSpec> uniform({
    required int rows,
    required int columns,
  }) {
    final safeRows = rows.clamp(1, 4);
    final safeCols = columns.clamp(1, 4);
    final cells = <GridCellSpec>[];
    var slot = 0;
    for (var r = 0; r < safeRows; r++) {
      for (var c = 0; c < safeCols; c++) {
        cells.add(GridCellSpec(slotId: slot++, row: r, col: c));
      }
    }
    return List<GridCellSpec>.unmodifiable(cells);
  }

  /// 合并矩形区域 [r1..r2, c1..c2] 为一个大格，自动移除被覆盖的格子并重新保持唯一 slotId
  static List<GridCellSpec> mergeRegion({
    required List<GridCellSpec> currentCells,
    required int rows,
    required int columns,
    required int startRow,
    required int startCol,
    required int endRow,
    required int endCol,
  }) {
    final minR = (startRow < endRow ? startRow : endRow).clamp(0, rows - 1);
    final maxR = (startRow > endRow ? startRow : endRow).clamp(0, rows - 1);
    final minC = (startCol < endCol ? startCol : endCol).clamp(0, columns - 1);
    final maxC = (startCol > endCol ? startCol : endCol).clamp(0, columns - 1);

    // 找出与目标矩形相交的所有现有格子
    bool overlaps(GridCellSpec cell) =>
        !(cell.endRow < minR ||
            cell.row > maxR ||
            cell.endCol < minC ||
            cell.col > maxC);

    final kept = <GridCellSpec>[];
    int? primarySlotId;
    final coveredCoordinates = <(int, int)>{};

    for (final cell in currentCells) {
      if (overlaps(cell)) {
        primarySlotId ??= cell.slotId;
        // 如果某个已有大格被部分框选，先把它未落入新矩形的区域拆回 1×1 格
        for (var r = cell.row; r <= cell.endRow; r++) {
          for (var c = cell.col; c <= cell.endCol; c++) {
            if (r < minR || r > maxR || c < minC || c > maxC) {
              coveredCoordinates.add((r, c));
            }
          }
        }
      } else {
        kept.add(cell);
      }
    }

    final usedSlots = kept.map((e) => e.slotId).toSet();
    final mergedSlot = (primarySlotId != null && !usedSlots.contains(primarySlotId))
        ? primarySlotId
        : _nextFreeSlot(usedSlots);
    usedSlots.add(mergedSlot);

    kept.add(
      GridCellSpec(
        slotId: mergedSlot,
        row: minR,
        col: minC,
        rowSpan: maxR - minR + 1,
        colSpan: maxC - minC + 1,
      ),
    );

    // 补齐被局部拆开的剩余 1×1 格
    final sortedExtras = coveredCoordinates.toList()
      ..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    for (final (r, c) in sortedExtras) {
      final slot = _nextFreeSlot(usedSlots);
      usedSlots.add(slot);
      kept.add(GridCellSpec(slotId: slot, row: r, col: c));
    }

    kept.sort((a, b) => a.row != b.row ? a.row.compareTo(b.row) : a.col.compareTo(b.col));
    return List<GridCellSpec>.unmodifiable(kept);
  }

  /// 将一个合并大格拆回多个 1×1 格
  static List<GridCellSpec> splitCell({
    required List<GridCellSpec> currentCells,
    required int targetSlotId,
  }) {
    final idx = currentCells.indexWhere((c) => c.slotId == targetSlotId);
    if (idx == -1) return currentCells;
    final target = currentCells[idx];
    if (target.rowSpan == 1 && target.colSpan == 1) return currentCells;

    final next = List<GridCellSpec>.from(currentCells)..removeAt(idx);
    final usedSlots = next.map((e) => e.slotId).toSet();

    var reusedOriginal = false;
    for (var r = target.row; r <= target.endRow; r++) {
      for (var c = target.col; c <= target.endCol; c++) {
        final slot = !reusedOriginal
            ? target.slotId
            : _nextFreeSlot(usedSlots);
        reusedOriginal = true;
        usedSlots.add(slot);
        next.add(GridCellSpec(slotId: slot, row: r, col: c));
      }
    }

    next.sort((a, b) => a.row != b.row ? a.row.compareTo(b.row) : a.col.compareTo(b.col));
    return List<GridCellSpec>.unmodifiable(next);
  }

  static int _nextFreeSlot(Set<int> used) {
    for (var i = 0; i < 16; i++) {
      if (!used.contains(i)) return i;
    }
    return 0;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is GridCellSpec &&
        other.slotId == slotId &&
        other.row == row &&
        other.col == col &&
        other.rowSpan == rowSpan &&
        other.colSpan == colSpan;
  }

  @override
  int get hashCode => Object.hash(slotId, row, col, rowSpan, colSpan);
}
