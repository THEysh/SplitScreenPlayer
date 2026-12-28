import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/source_probe_result.dart';
import '../core/services/source_health_service.dart';
import 'settings_provider.dart';

/// 支持视频源探测服务 Provider（支持测试覆写注入假探测实现）
final sourceHealthServiceProvider = Provider<SourceHealthService>((ref) {
  return SourceHealthService();
});

/// 设置页视频源健康状态（会话内内存缓存，切出设置页不丢失）
@immutable
class SourceHealthState {
  const SourceHealthState({
    this.results = const {},
    this.isRunningAll = false,
    this.completedCount = 0,
    this.totalCount = 0,
    this.lastCheckedAt,
  });

  final Map<SourceProbeId, SourceProbeResult> results;
  final bool isRunningAll;
  final int completedCount;
  final int totalCount;
  final DateTime? lastCheckedAt;

  bool get hasAnyResult => results.values.any(
        (r) =>
            r.status != SourceProbeStatus.idle &&
            r.status != SourceProbeStatus.checking,
      );

  int countByStatus(SourceProbeStatus status) =>
      results.values.where((r) => r.status == status).length;

  SourceHealthState copyWith({
    Map<SourceProbeId, SourceProbeResult>? results,
    bool? isRunningAll,
    int? completedCount,
    int? totalCount,
    DateTime? lastCheckedAt,
  }) {
    return SourceHealthState(
      results: results ?? this.results,
      isRunningAll: isRunningAll ?? this.isRunningAll,
      completedCount: completedCount ?? this.completedCount,
      totalCount: totalCount ?? this.totalCount,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
    );
  }
}

/// 管理「一键检测全部」「单项重测」「取消检测」与流式进度更新
class SourceHealthNotifier extends Notifier<SourceHealthState> {
  int _runToken = 0;

  @override
  SourceHealthState build() => const SourceHealthState();

  /// 一键并发检测全部 9 个支持源（并发限流 3，流式更新每行状态）
  Future<void> probeAll() async {
    final token = ++_runToken;
    final settings = ref.read(settingsProvider);
    final service = ref.read(sourceHealthServiceProvider);

    final initial = <SourceProbeId, SourceProbeResult>{
      for (final id in SourceProbeId.values)
        id: SourceProbeResult(
          id: id,
          status: SourceProbeStatus.checking,
          badgeText: '检测中',
          summary: '正在实时探测 ${id.label}...',
        ),
    };
    state = SourceHealthState(
      results: Map.unmodifiable(initial),
      isRunningAll: true,
      completedCount: 0,
      totalCount: SourceProbeId.values.length,
      lastCheckedAt: state.lastCheckedAt,
    );

    await service.probeAll(
      settings,
      isCancelled: () => token != _runToken,
      onTargetDiscovered: (id, url) {
        if (token != _runToken) return;
        _updateCheckingTarget(id, url);
      },
      onUpdate: (result) {
        if (token != _runToken) return;
        final next = Map<SourceProbeId, SourceProbeResult>.from(state.results)
          ..[result.id] = result;
        final done = next.values
            .where((r) => r.status != SourceProbeStatus.checking)
            .length;
        state = state.copyWith(
          results: Map.unmodifiable(next),
          completedCount: done,
          lastCheckedAt: result.checkedAt ?? DateTime.now(),
        );
      },
    );

    if (token != _runToken) return;
    state = state.copyWith(
      isRunningAll: false,
      lastCheckedAt: DateTime.now(),
    );
  }

  /// 单项重测（不打断其它已测源结果）
  Future<void> probeOne(SourceProbeId id) async {
    final settings = ref.read(settingsProvider);
    final service = ref.read(sourceHealthServiceProvider);

    final next = Map<SourceProbeId, SourceProbeResult>.from(state.results)
      ..[id] = SourceProbeResult(
        id: id,
        status: SourceProbeStatus.checking,
        badgeText: '检测中',
        summary: '正在实时探测 ${id.label}...',
      );
    state = state.copyWith(results: Map.unmodifiable(next));

    final result = await service.probeOne(
      id,
      settings,
      onTargetDiscovered: (url) => _updateCheckingTarget(id, url),
    );
    final updated = Map<SourceProbeId, SourceProbeResult>.from(state.results)
      ..[id] = result;
    state = state.copyWith(
      results: Map.unmodifiable(updated),
      lastCheckedAt: result.checkedAt ?? DateTime.now(),
    );
  }

  void _updateCheckingTarget(SourceProbeId id, String url) {
    final current = state.results[id];
    if (current == null || current.status != SourceProbeStatus.checking) return;
    if (current.resolvedTarget == url) return;
    final next = Map<SourceProbeId, SourceProbeResult>.from(state.results)
      ..[id] = current.copyWith(resolvedTarget: url);
    state = state.copyWith(results: Map.unmodifiable(next));
  }

  /// 停止当前正在运行的一键检测，保留已完成项，取消尚未完成项
  void cancel() {
    _runToken++;
    final cleaned = <SourceProbeId, SourceProbeResult>{};
    for (final entry in state.results.entries) {
      if (entry.value.status != SourceProbeStatus.checking) {
        cleaned[entry.key] = entry.value;
      }
    }
    state = state.copyWith(
      results: Map.unmodifiable(cleaned),
      isRunningAll: false,
    );
  }
}

final sourceHealthProvider =
    NotifierProvider<SourceHealthNotifier, SourceHealthState>(
  SourceHealthNotifier.new,
);
