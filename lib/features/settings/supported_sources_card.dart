import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/source_probe_result.dart';
import '../../core/services/cookie_store.dart';
import '../../core/services/platform_actions_service.dart';
import '../../core/services/resolvers/yt_dlp_resolver.dart';
import '../../providers/settings_provider.dart';
import '../../providers/source_health_provider.dart';
import 'source_status_widgets.dart';

/// 设置页「支持视频源（当前状态）」卡片：
/// 默认按配置推导状态；支持「一键检测全部」与「单项重测」，动态发现实时在架样例验证可用性。
class SupportedSourcesCard extends ConsumerWidget {
  const SupportedSourcesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final health = ref.watch(sourceHealthProvider);
    final notifier = ref.read(sourceHealthProvider.notifier);
    final store = CookieStore.fromSettings(settings);

    return Material(
      color: const Color(0xFF131720),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF232936)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(health, notifier),
          if (health.isRunningAll)
            LinearProgressIndicator(
              minHeight: 2,
              value: health.totalCount > 0
                  ? health.completedCount / health.totalCount
                  : null,
            ),
          const Divider(height: 1),
          const SourceGroupHeader('内置解析器 · 全端零配置（动态探针实时验证）'),
          ..._buildBuiltinRows(context, health, notifier, store),
          const SourceGroupHeader('通用解析引擎'),
          _buildCobaltRow(context, settings, health, notifier),
          _buildYtDlpRow(context, settings, health, notifier),
          const SourceGroupHeader('基础播放能力'),
          ..._basicCapabilityRows,
          _buildFooter(health),
        ],
      ),
    );
  }

  Widget _buildHeader(
    SourceHealthState health,
    SourceHealthNotifier notifier,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '支持视频源（当前状态）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                if (health.hasAnyResult || health.isRunningAll) ...[
                  const SizedBox(height: 2),
                  Text(
                    _summaryLine(health),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.white54),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          TextButton.icon(
            key: const Key('supported-sources-refresh-button'),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12),
            ),
            onPressed: health.isRunningAll ? notifier.cancel : notifier.probeAll,
            icon: Icon(
              health.isRunningAll
                  ? Icons.stop_circle_outlined
                  : Icons.radar_rounded,
              size: 16,
            ),
            label: Text(
              health.isRunningAll
                  ? '停止 (${health.completedCount}/${health.totalCount})'
                  : '一键检测全部',
            ),
          ),
        ],
      ),
    );
  }

  String _summaryLine(SourceHealthState health) {
    if (health.isRunningAll) {
      return '正在并发探测 ${health.completedCount}/${health.totalCount}...';
    }
    final ok = health.countByStatus(SourceProbeStatus.ok);
    final warn = health.countByStatus(SourceProbeStatus.needsAttention);
    final fail = health.countByStatus(SourceProbeStatus.failed);
    final t = health.lastCheckedAt;
    final prefix = t == null
        ? ''
        : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} · ';
    return '$prefix可用 $ok · 需配置/验证 $warn · 失败 $fail';
  }

  List<Widget> _buildBuiltinRows(
    BuildContext context,
    SourceHealthState health,
    SourceHealthNotifier notifier,
    CookieStore store,
  ) {
    final hasBili = store.hasCookiesFor('bilibili.com');
    final has91 = store.hasCookiesFor('91porn.com');
    final hasPh = store.hasCookiesFor('pornhub.com');
    final specs = [
      (
        SourceProbeId.bilibiliVideo, Icons.smart_display_outlined,
        hasBili ? '已配置 B站 Cookie，登录画质按“视频清晰度上限”生效' : '未登录可用 ≤720p；粘贴含 SESSDATA 的 Cookie 解锁登录画质',
        hasBili ? '已登录' : '待检测', hasBili ? sourceGreen : sourceBlue,
      ),
      (SourceProbeId.bilibiliLive, Icons.live_tv_outlined, '粘贴 live.bilibili.com/<房间号> 即可播放', '待检测', sourceBlue),
      (SourceProbeId.huyaLive, Icons.live_tv_rounded, '粘贴 huya.com/<房间号或短号> 即可播放', '待检测', sourceBlue),
      (SourceProbeId.douyuLive, Icons.live_tv_rounded, '粘贴 douyu.com/<房间号> 即可播放（全端纯 Dart 直连）', '待检测', sourceBlue),
      (SourceProbeId.douyinLive, Icons.sensors_rounded, '粘贴 live.douyin.com/<房间号> 即可播放（本机直连）', '待检测', sourceBlue),
      (SourceProbeId.douyin, Icons.music_note_rounded, '支持 douyin.com / v.douyin.com 及分享口令本机直连', '待检测', sourceBlue),
      (SourceProbeId.twitter, Icons.alternate_email_rounded, 'x.com / twitter.com 推文中的公开视频', '待检测', sourceBlue),
      (SourceProbeId.youtube, Icons.ondemand_video_outlined, 'youtube.com / youtu.be / Shorts（支持 yt-dlp / Cobalt 分流）', '待检测', sourceBlue),
      (SourceProbeId.tiktok, Icons.video_library_outlined, 'tiktok.com / vm.tiktok.com（桌面 yt-dlp / 移动 Cobalt）', '待检测', sourceBlue),
      (
        SourceProbeId.porn91, Icons.lock_outline_rounded,
        has91 ? '已配置 91porn Cookie；新老视频均可播' : '老视频免 Cookie 可播，近期新视频需在“登录凭证”粘贴 Cookie',
        has91 ? '已配置' : '待检测', sourceBlue,
      ),
      (
        SourceProbeId.pornhub, Icons.explicit_outlined,
        hasPh ? '已配置 Pornhub Cookie，优先直连 MP4，失败回退 HLS' : '自动合并页面会话 Cookie；失败时在“登录凭证”粘贴整段 Cookie',
        hasPh ? '已配置' : '待检测', sourceBlue,
      ),
    ];
    return [
      for (final (id, icon, desc, status, color) in specs)
        _probeableRow(
          context, id, icon, desc, status, color, health, notifier,
        ),
    ];
  }

  Widget _buildCobaltRow(
    BuildContext context,
    AppSettings s,
    SourceHealthState health,
    SourceHealthNotifier notifier,
  ) {
    final url = s.cobaltApiUrl?.trim() ?? '';
    final ok = url.isNotEmpty;
    return _probeableRow(
      context,
      SourceProbeId.cobalt,
      Icons.cloud_outlined,
      ok ? '$url · 点右侧图标或“一键检测全部”验证连通性' : '未配置：填写服务地址与 Api-Key 后全端可用',
      ok ? '已配置' : '未配置',
      ok ? sourceBlue : sourceGrey,
      health,
      notifier,
    );
  }

  Widget _buildYtDlpRow(
    BuildContext context,
    AppSettings s,
    SourceHealthState health,
    SourceHealthNotifier notifier,
  ) {
    final desktop = PlatformActionsService.isDesktop;
    final path = (desktop && s.enableYtDlp)
        ? YtDlpResolver.resolveBinaryPath(customPath: s.ytDlpPath)
        : null;
    final found = path != null && File(path).existsSync();
    return _probeableRow(
      context,
      SourceProbeId.ytDlp,
      Icons.terminal_rounded,
      !desktop
          ? '手机端不支持本地 yt-dlp，请使用内置解析器或 Cobalt'
          : !s.enableYtDlp
              ? '已在设置中关闭'
              : found
                  ? '已安装：$path'
                  : '未找到可执行文件，请安装 yt-dlp 或在设置中填写路径',
      !desktop ? '仅桌面' : (!s.enableYtDlp ? '已关闭' : (found ? '已安装' : '未安装')),
      !desktop || !s.enableYtDlp ? sourceGrey : (found ? sourceGreen : sourceAmber),
      health,
      notifier,
    );
  }

  Widget _probeableRow(
    BuildContext context,
    SourceProbeId id,
    IconData icon,
    String fallbackDesc,
    String fallbackStatus,
    Color fallbackColor,
    SourceHealthState health,
    SourceHealthNotifier notifier,
  ) {
    final probed = health.results[id];
    final checking = probed?.status == SourceProbeStatus.checking;
    return SourceStatusRow(
      key: Key('source-row-${id.name}'),
      icon: icon,
      title: id.label,
      description: probed?.summary ?? fallbackDesc,
      status: probed?.displayBadge ?? fallbackStatus,
      color: probed != null ? colorForProbeStatus(probed.status) : fallbackColor,
      targetUrl: probed?.resolvedTarget,
      isChecking: checking,
      onRetest: () => notifier.probeOne(id),
      onTap: (probed != null && !checking)
          ? () => showSourceProbeDetailDialog(
                context,
                probed,
                onRetest: () => notifier.probeOne(id),
              )
          : null,
    );
  }

  Widget _buildFooter(SourceHealthState health) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Text(
        health.hasAnyResult
            ? '点击任意已检测项可查看动态测试目标与排查建议；探测结果仅保留在当前会话'
            : '共 17 项 · 平台 11 · 引擎 2 · 基础播放 4；点击右上角「一键检测全部」实时验证',
        style: const TextStyle(fontSize: 11, color: Colors.white38),
      ),
    );
  }

  static const List<(IconData, String, String)> _basicSpecs = [
    (Icons.link_rounded, '直链视频', 'mp4 / m3u8 / webm 等 HTTP(S) 直链'),
    (Icons.folder_open_rounded, '本地视频', '系统文件选择器（Android / iOS / Windows）'),
    (Icons.playlist_play_rounded, 'IPTV / M3U 订阅', '在线订阅、分组筛选、搜索、多选播放'),
    (Icons.content_paste_rounded, '剪贴板识别', '复制视频链接后自动提示加入分屏'),
  ];

  static List<Widget> get _basicCapabilityRows => [
        for (final (icon, title, desc) in _basicSpecs)
          SourceStatusRow(
            icon: icon, title: title, description: desc,
            status: '可用', color: sourceGreen,
          ),
      ];
}
