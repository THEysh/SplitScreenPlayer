import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 主工作区剪贴板视频链接横幅状态（跨页面/弹窗共享，避免 iOS 重复弹粘贴权限框与状态割裂）
@immutable
class ClipboardBannerState {
  const ClipboardBannerState({
    this.detectedUrl,
    this.lastHandledUrl,
  });

  final String? detectedUrl;
  final String? lastHandledUrl;
}

class ClipboardBannerNotifier extends Notifier<ClipboardBannerState> {
  @override
  ClipboardBannerState build() => const ClipboardBannerState();

  void setDetected(String url, {bool force = false}) {
    if (!force && url == state.lastHandledUrl) return;
    if (state.detectedUrl == url) return;
    state = ClipboardBannerState(
      detectedUrl: url,
      lastHandledUrl: state.lastHandledUrl,
    );
  }

  /// 标记指定链接已处理并收起横幅（一键入窗、直接下载或手动弹窗加载后调用）
  void markHandled([String? url]) {
    final handled = url ?? state.detectedUrl ?? state.lastHandledUrl;
    state = ClipboardBannerState(
      detectedUrl: null,
      lastHandledUrl: handled,
    );
  }

  /// 临时收起横幅（保留 lastHandledUrl 避免同链接立刻复弹）
  void dismiss() => markHandled(state.detectedUrl);
}

final clipboardBannerProvider =
    NotifierProvider<ClipboardBannerNotifier, ClipboardBannerState>(
  ClipboardBannerNotifier.new,
);
