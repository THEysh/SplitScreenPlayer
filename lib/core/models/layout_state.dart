import 'grid_cell_spec.dart';

/// 布局模式
enum SplitLayoutType {
  twoEqual,
  threeEqual,
  customGrid;

  String get label => switch (this) {
        SplitLayoutType.twoEqual => '2窗分屏',
        SplitLayoutType.threeEqual => '3窗等分',
        SplitLayoutType.customGrid => '自由网格',
      };

  static SplitLayoutType fromName(String? value) {
    // 兼容历史持久化数据中的 masterDetail，平滑回退到 3窗等分
    if (value == 'masterDetail') return SplitLayoutType.threeEqual;
    return SplitLayoutType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => SplitLayoutType.twoEqual,
    );
  }
}

/// 全局音频策略
enum AudioPolicy {
  /// 所有窗口同时出声（按各自音量与静音状态）
  allActive,

  /// 仅当前激活窗口出声，其余窗口输出音量为 0（保留各自原始音量设置）
  activeOnly;

  String get label => switch (this) {
        AudioPolicy.allActive => '全部出声',
        AudioPolicy.activeOnly => '仅激活窗口',
      };

  static AudioPolicy fromName(String? value) {
    return AudioPolicy.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AudioPolicy.allActive,
    );
  }
}

/// 后台/切屏播放策略
enum BackgroundPolicy {
  pauseAll,
  keepPlaying;

  String get label => switch (this) {
        BackgroundPolicy.pauseAll => '切后台时暂停全部',
        BackgroundPolicy.keepPlaying => '切后台时保持播放',
      };

  static BackgroundPolicy fromName(String? value) {
    return BackgroundPolicy.values.firstWhere(
      (e) => e.name == value,
      orElse: () => BackgroundPolicy.pauseAll,
    );
  }
}

/// 默认 16 槽位顺序
const List<int> kDefaultSlotOrder = [
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
];

/// 默认 2×2 自由网格
const List<GridCellSpec> kDefaultGridCells = [
  GridCellSpec(slotId: 0, row: 0, col: 0),
  GridCellSpec(slotId: 1, row: 0, col: 1),
  GridCellSpec(slotId: 2, row: 1, col: 0),
  GridCellSpec(slotId: 3, row: 1, col: 1),
];

/// 全局布局与窗口管理状态
class LayoutState {
  const LayoutState({
    this.layoutType = SplitLayoutType.twoEqual,
    this.slotOrder = kDefaultSlotOrder,
    this.activeSlotId = 0,
    this.fullscreenSlotId,
    this.isToolbarVisible = true,
    this.twoPaneSplitRatio = 0.5,
    this.primarySplitRatio = 0.65,
    this.secondarySplitRatio = 0.5,
    this.gridRows = 2,
    this.gridColumns = 2,
    this.gridCells = kDefaultGridCells,
  });

  final SplitLayoutType layoutType;
  final List<int> slotOrder;
  final int activeSlotId;
  final int? fullscreenSlotId;
  final bool isToolbarVisible;
  final double twoPaneSplitRatio;
  final double primarySplitRatio;
  final double secondarySplitRatio;
  final int gridRows;
  final int gridColumns;
  final List<GridCellSpec> gridCells;

  /// 当前布局本身包含的槽位列表（忽略临时单窗全屏）
  List<int> get layoutSlotIds => switch (layoutType) {
        SplitLayoutType.twoEqual => slotOrder.take(2).toList(growable: false),
        SplitLayoutType.threeEqual => slotOrder.take(3).toList(growable: false),
        SplitLayoutType.customGrid =>
          gridCells.map((c) => c.slotId).toList(growable: false),
      };

  /// 当前界面上可见的槽位 ID 列表
  List<int> get visibleSlotIds =>
      fullscreenSlotId != null ? [fullscreenSlotId!] : layoutSlotIds;

  LayoutState copyWith({
    SplitLayoutType? layoutType,
    List<int>? slotOrder,
    int? activeSlotId,
    int? fullscreenSlotId,
    bool clearFullscreen = false,
    bool? isToolbarVisible,
    double? twoPaneSplitRatio,
    double? primarySplitRatio,
    double? secondarySplitRatio,
    int? gridRows,
    int? gridColumns,
    List<GridCellSpec>? gridCells,
  }) {
    return LayoutState(
      layoutType: layoutType ?? this.layoutType,
      slotOrder: slotOrder ?? this.slotOrder,
      activeSlotId: activeSlotId ?? this.activeSlotId,
      fullscreenSlotId:
          clearFullscreen ? null : (fullscreenSlotId ?? this.fullscreenSlotId),
      isToolbarVisible: isToolbarVisible ?? this.isToolbarVisible,
      twoPaneSplitRatio: twoPaneSplitRatio ?? this.twoPaneSplitRatio,
      primarySplitRatio: primarySplitRatio ?? this.primarySplitRatio,
      secondarySplitRatio: secondarySplitRatio ?? this.secondarySplitRatio,
      gridRows: gridRows ?? this.gridRows,
      gridColumns: gridColumns ?? this.gridColumns,
      gridCells: gridCells ?? this.gridCells,
    );
  }
}
