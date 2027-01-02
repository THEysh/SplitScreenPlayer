import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/app_settings.dart';
import '../core/models/grid_cell_spec.dart';
import '../core/models/layout_state.dart';

/// 全局分屏布局、自由网格与激活窗口状态管理
class LayoutNotifier extends Notifier<LayoutState> {
  @override
  LayoutState build() => const LayoutState();

  void setLayoutType(SplitLayoutType type, {Set<int>? occupiedSlotIds}) {
    if (state.layoutType == type && state.fullscreenSlotId == null) return;

    final prevVisible = state.layoutSlotIds;
    final targetCount = switch (type) {
      SplitLayoutType.twoEqual => 2,
      SplitLayoutType.threeEqual => 3,
      SplitLayoutType.customGrid => state.gridCells.length,
    };
    final nextOrder = _compactSlotOrderForShrink(
      prevVisible: prevVisible,
      targetCount: targetCount,
      occupiedSlotIds: occupiedSlotIds,
    );

    final tentative = state.copyWith(
      layoutType: type,
      slotOrder: nextOrder,
      clearFullscreen: true,
    );
    final visible = tentative.visibleSlotIds;
    final nextActive = visible.contains(state.activeSlotId)
        ? state.activeSlotId
        : (visible.isNotEmpty ? visible.first : 0);

    state = tentative.copyWith(activeSlotId: nextActive);
  }

  /// 应用自定义自由网格设计（窗口数减少时按当前视觉顺序优先保留有视频的窗口）
  void applyCustomGrid({
    required int rows,
    required int columns,
    required List<GridCellSpec> cells,
    Set<int>? occupiedSlotIds,
  }) {
    if (cells.isEmpty) return;
    final safeRows = rows.clamp(1, 4);
    final safeCols = columns.clamp(1, 4);

    var effectiveCells = cells;
    var nextOrder = state.slotOrder;
    final prevVisible = state.layoutSlotIds;
    if (occupiedSlotIds != null &&
        occupiedSlotIds.isNotEmpty &&
        cells.length < prevVisible.length) {
      nextOrder = _compactSlotOrderForShrink(
        prevVisible: prevVisible,
        targetCount: cells.length,
        occupiedSlotIds: occupiedSlotIds,
      );
      effectiveCells = [
        for (var i = 0; i < cells.length; i++)
          cells[i].copyWith(slotId: nextOrder[i]),
      ];
    }

    final visibleSlots =
        effectiveCells.map((c) => c.slotId).toList(growable: false);
    final nextActive = visibleSlots.contains(state.activeSlotId)
        ? state.activeSlotId
        : visibleSlots.first;

    state = state.copyWith(
      layoutType: SplitLayoutType.customGrid,
      slotOrder: nextOrder,
      gridRows: safeRows,
      gridColumns: safeCols,
      gridCells: List<GridCellSpec>.unmodifiable(effectiveCells),
      activeSlotId: nextActive,
      clearFullscreen: true,
    );
  }

  /// 当布局窗口数减少时，按当前视觉顺序优先保留已有视频的槽位（跳过空窗），其余槽位顺次排在后面
  List<int> _compactSlotOrderForShrink({
    required List<int> prevVisible,
    required int targetCount,
    required Set<int>? occupiedSlotIds,
  }) {
    if (occupiedSlotIds == null ||
        occupiedSlotIds.isEmpty ||
        targetCount >= prevVisible.length) {
      return state.slotOrder;
    }
    final occupied = [
      for (final id in prevVisible)
        if (occupiedSlotIds.contains(id)) id,
    ];
    final empty = [
      for (final id in prevVisible)
        if (!occupiedSlotIds.contains(id)) id,
    ];
    final kept = [...occupied, ...empty].take(targetCount).toList();
    final keptSet = kept.toSet();
    final rest = [
      for (final id in state.slotOrder)
        if (!keptSet.contains(id)) id,
    ];
    return List<int>.unmodifiable([...kept, ...rest]);
  }

  void setActiveSlot(int slotId) {
    if (state.activeSlotId == slotId) return;
    state = state.copyWith(activeSlotId: slotId);
  }

  void swapSlots(int slotA, int slotB) {
    if (slotA == slotB) return;

    // 同步交换常规布局顺序
    final order = List<int>.from(state.slotOrder);
    final idxA = order.indexOf(slotA);
    final idxB = order.indexOf(slotB);
    if (idxA != -1 && idxB != -1) {
      order[idxA] = slotB;
      order[idxB] = slotA;
    }

    // 若处于自由网格中，同时交换两格所绑定的 slotId
    final cells = state.gridCells.map((cell) {
      if (cell.slotId == slotA) return cell.copyWith(slotId: slotB);
      if (cell.slotId == slotB) return cell.copyWith(slotId: slotA);
      return cell;
    }).toList(growable: false);

    state = state.copyWith(
      slotOrder: List<int>.unmodifiable(order),
      gridCells: List<GridCellSpec>.unmodifiable(cells),
    );
  }

  /// 将指定槽位提升到主位（slotOrder[0]，适合主从模式一键放大为主窗）
  void makeMasterSlot(int slotId) {
    if (state.slotOrder.isEmpty || state.slotOrder.first == slotId) return;
    swapSlots(state.slotOrder.first, slotId);
    setActiveSlot(slotId);
  }

  void toggleFullscreen(int slotId) {
    if (state.fullscreenSlotId == slotId) {
      state = state.copyWith(clearFullscreen: true);
    } else {
      state = state.copyWith(
        fullscreenSlotId: slotId,
        activeSlotId: slotId,
      );
    }
  }

  void exitFullscreen() {
    if (state.fullscreenSlotId == null) return;
    state = state.copyWith(clearFullscreen: true);
  }

  void toggleToolbarVisible() {
    state = state.copyWith(isToolbarVisible: !state.isToolbarVisible);
  }

  void setToolbarVisible(bool visible) {
    if (state.isToolbarVisible == visible) return;
    state = state.copyWith(isToolbarVisible: visible);
  }

  void updateTwoPaneRatio(double ratio) {
    state = state.copyWith(twoPaneSplitRatio: ratio.clamp(0.2, 0.8));
  }

  void updatePrimaryRatio(double ratio) {
    state = state.copyWith(primarySplitRatio: ratio.clamp(0.2, 0.8));
  }

  void updateSecondaryRatio(double ratio) {
    state = state.copyWith(secondarySplitRatio: ratio.clamp(0.2, 0.8));
  }

  void resetSplitRatios() {
    state = state.copyWith(
      twoPaneSplitRatio: 0.5,
      primarySplitRatio: 0.65,
      secondarySplitRatio: 0.5,
    );
  }

  void restoreFromSession(SavedSessionSnapshot snapshot) {
    final restored = LayoutState(
      layoutType: snapshot.layoutType,
      slotOrder: List<int>.unmodifiable(snapshot.slotOrder),
      twoPaneSplitRatio: snapshot.twoPaneSplitRatio,
      primarySplitRatio: snapshot.primarySplitRatio,
      secondarySplitRatio: snapshot.secondarySplitRatio,
      gridRows: snapshot.gridRows,
      gridColumns: snapshot.gridColumns,
      gridCells: List<GridCellSpec>.unmodifiable(snapshot.gridCells),
    );
    final visible = restored.visibleSlotIds;
    state = restored.copyWith(
      activeSlotId: visible.isNotEmpty ? visible.first : 0,
    );
  }
}

final layoutProvider =
    NotifierProvider<LayoutNotifier, LayoutState>(LayoutNotifier.new);
