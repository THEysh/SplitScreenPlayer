import 'dart:io';

import 'package:flutter/foundation.dart';

/// 设置页可真实探测的视频源标识
enum SourceProbeId {
  bilibiliVideo('B站视频'),
  bilibiliLive('B站直播'),
  huyaLive('虎牙直播'),
  douyuLive('斗鱼直播'),
  douyinLive('抖音直播'),
  douyin('抖音视频'),
  twitter('X / Twitter'),
  youtube('YouTube'),
  tiktok('TikTok'),
  pornhub('Pornhub'),
  porn91('91porn'),
  cobalt('Cobalt 远程解析'),
  ytDlp('yt-dlp（仅桌面端）');

  const SourceProbeId(this.label);

  final String label;
}

/// 单个视频源的五态探测状态
enum SourceProbeStatus {
  /// 尚未执行探测（按配置静态推定）
  idle,

  /// 正在探测中
  checking,

  /// 真实探测通过
  ok,

  /// 网络可达但缺少配置/凭证或触发风控验证（需用户关注）
  needsAttention,

  /// 探测失败（网络超时、接口报错或解析异常）
  failed,

  /// 当前平台不支持或已关闭，自动跳过
  skipped,
}

/// 单个视频源的一次探测结果
@immutable
class SourceProbeResult {
  const SourceProbeResult({
    required this.id,
    required this.status,
    required this.badgeText,
    required this.summary,
    this.detail,
    this.hint,
    this.resolvedTarget,
    this.latencyMs,
    this.checkedAt,
  });

  final SourceProbeId id;
  final SourceProbeStatus status;
  final String badgeText;
  final String summary;
  final String? detail;
  final String? hint;
  final String? resolvedTarget;
  final int? latencyMs;
  final DateTime? checkedAt;

  /// 带耗时的胶囊展示文案
  String get displayBadge {
    if (status == SourceProbeStatus.ok && latencyMs != null) {
      return '$badgeText · ${latencyMs}ms';
    }
    return badgeText;
  }

  SourceProbeResult copyWith({
    SourceProbeStatus? status,
    String? badgeText,
    String? summary,
    String? detail,
    String? hint,
    String? resolvedTarget,
    int? latencyMs,
    DateTime? checkedAt,
  }) {
    return SourceProbeResult(
      id: id,
      status: status ?? this.status,
      badgeText: badgeText ?? this.badgeText,
      summary: summary ?? this.summary,
      detail: detail ?? this.detail,
      hint: hint ?? this.hint,
      resolvedTarget: resolvedTarget ?? this.resolvedTarget,
      latencyMs: latencyMs ?? this.latencyMs,
      checkedAt: checkedAt ?? this.checkedAt,
    );
  }

  /// 将探测异常归类为「需 Cookie / 网络受限 / 失败」
  static SourceProbeResult fromError({
    required SourceProbeId id,
    required Object error,
    required bool hasSiteCookie,
    required int elapsedMs,
    required DateTime checkedAt,
  }) {
    final raw = error.toString();
    final lower = raw.toLowerCase();
    final isAuthWall = lower.contains('cookie') ||
        lower.contains('登录') ||
        lower.contains('cloudflare') ||
        lower.contains('403') ||
        lower.contains('会员') ||
        lower.contains('验证');
    if (isAuthWall) {
      return SourceProbeResult(
        id: id,
        status: SourceProbeStatus.needsAttention,
        badgeText: hasSiteCookie ? 'Cookie 失效' : '需 Cookie',
        summary: hasSiteCookie ? '已配 Cookie 但仍被风控拦截，建议更新凭证' : '站点要求登录凭证或人机验证',
        detail: raw,
        hint: '请在上方「跨端登录凭证」中粘贴最新浏览器 Cookie 后点本行重测。',
        latencyMs: elapsedMs,
        checkedAt: checkedAt,
      );
    }
    final isNetwork = error is SocketException ||
        error is HandshakeException ||
        lower.contains('socketexception') ||
        lower.contains('handshake') ||
        lower.contains('connection') ||
        lower.contains('timed out');
    final cleaned = raw.replaceFirst(RegExp(r'^[A-Za-z]+Exception:\s*'), '');
    final shortMsg =
        cleaned.length > 72 ? '${cleaned.substring(0, 72)}...' : cleaned;
    return SourceProbeResult(
      id: id,
      status: SourceProbeStatus.failed,
      badgeText: isNetwork ? '网络受限' : '失败',
      summary: isNetwork ? '网络连接失败，请检查网络或代理设置' : shortMsg,
      detail: raw,
      hint: isNetwork
          ? '请确认本机网络畅通，或开启系统代理 / 配置本地 HTTP 代理后重测。'
          : '可点击右侧重测；若持续失败说明上游站点结构可能已调整。',
      latencyMs: elapsedMs,
      checkedAt: checkedAt,
    );
  }
}
