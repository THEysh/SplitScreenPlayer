import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/services/cookie_store.dart';
import '../../core/services/platform_actions_service.dart';
import '../../core/services/resolvers/cobalt_api_resolver.dart';
import '../../core/services/resolvers/yt_dlp_resolver.dart';
import '../../providers/settings_provider.dart';
import 'source_status_widgets.dart';

/// 设置页“支持视频源（当前状态）”卡片：
/// 状态由当前设置（Cookie / Cobalt / yt-dlp / 平台）推导，不硬编码测试结果。
class SupportedSourcesCard extends ConsumerStatefulWidget {
  const SupportedSourcesCard({super.key});

  @override
  ConsumerState<SupportedSourcesCard> createState() =>
      _SupportedSourcesCardState();
}

class _SupportedSourcesCardState extends ConsumerState<SupportedSourcesCard> {
  bool _checking = false;
  ({bool ok, String message})? _cobaltResult;

  Future<void> _checkCobalt() async {
    final settings = ref.read(settingsProvider);
    final url = settings.cobaltApiUrl?.trim() ?? '';
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先配置 Cobalt 服务地址与 Api-Key')),
      );
      return;
    }
    setState(() {
      _checking = true;
      _cobaltResult = null;
    });
    final result = await CobaltApiResolver.testConnection(
      apiUrl: url,
      apiKey: settings.cobaltApiKey,
    );
    if (!mounted) return;
    setState(() {
      _checking = false;
      _cobaltResult = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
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
          _buildHeader(),
          const Divider(height: 1),
          const SourceGroupHeader('内置解析器 · 全端零配置'),
          ..._biliRows(store),
          ..._socialRows(store),
          const SourceGroupHeader('通用解析引擎'),
          _cobaltRow(settings),
          _ytDlpRow(settings),
          const SourceGroupHeader('基础播放能力'),
          ..._basicRows(),
          _buildFooter(),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              '支持视频源（当前状态）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          TextButton.icon(
            key: const Key('supported-sources-refresh-button'),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12),
            ),
            onPressed: _checking ? null : _checkCobalt,
            icon: _checking
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.wifi_tethering_rounded, size: 16),
            label: Text(_checking ? '检测中' : '检测 Cobalt'),
          ),
        ],
      ),
    );
  }

  List<Widget> _biliRows(CookieStore store) {
    final hasBili = store.hasCookiesFor('bilibili.com');
    return [
      SourceStatusRow(
        icon: Icons.smart_display_outlined,
        title: 'B站视频',
        description: hasBili
            ? '已配置 B站 Cookie，登录画质按“视频清晰度上限”生效'
            : '未登录可用 ≤720p；粘贴含 SESSDATA 的 Cookie 解锁登录画质',
        status: hasBili ? '已登录' : '可用',
        color: sourceGreen,
      ),
      const SourceStatusRow(
        icon: Icons.live_tv_outlined,
        title: 'B站直播',
        description: '粘贴 live.bilibili.com/<房间号> 即可播放',
        status: '可用',
        color: sourceGreen,
      ),
      const SourceStatusRow(
        icon: Icons.live_tv_rounded,
        title: '虎牙直播',
        description: '粘贴 huya.com/<房间号或短号> 即可播放',
        status: '可用',
        color: sourceGreen,
      ),
    ];
  }

  List<Widget> _socialRows(CookieStore store) {
    final has91 = store.hasCookiesFor('91porn.com');
    final hasPornhub = store.hasCookiesFor('pornhub.com');
    return [
      const SourceStatusRow(
        icon: Icons.alternate_email_rounded,
        title: 'X / Twitter',
        description: 'x.com / twitter.com 推文中的公开视频',
        status: '可用',
        color: sourceGreen,
      ),
      const SourceStatusRow(
        icon: Icons.ondemand_video_outlined,
        title: 'YouTube',
        description: 'youtube.com / youtu.be / Shorts；网络需可访问',
        status: '可用',
        color: sourceGreen,
      ),
      SourceStatusRow(
        icon: Icons.lock_outline_rounded,
        title: '91porn',
        description: has91
            ? '已配置 91porn Cookie；若仍提示登录请更新 Cookie'
            : '需在“登录凭证”粘贴整段 91porn Cookie（Cloudflare / 登录风控）',
        status: has91 ? '已配置' : '需 Cookie',
        color: has91 ? sourceGreen : sourceAmber,
      ),
      SourceStatusRow(
        icon: Icons.explicit_outlined,
        title: 'Pornhub',
        description: hasPornhub
            ? '已配置 Pornhub Cookie，优先直连 MP4，失败回退 HLS'
            : '自动合并页面会话 Cookie；失败时在“登录凭证”粘贴整段 Cookie',
        status: hasPornhub ? '已配置' : '可用',
        color: sourceGreen,
      ),
    ];
  }

  Widget _cobaltRow(AppSettings settings) {
    final cobaltUrl = settings.cobaltApiUrl?.trim() ?? '';
    final cobaltConfigured = cobaltUrl.isNotEmpty;
    final cobaltResult = _cobaltResult;
    return SourceStatusRow(
      icon: Icons.cloud_outlined,
      title: 'Cobalt 远程解析',
      description: cobaltResult != null
          ? cobaltResult.message
          : cobaltConfigured
              ? '$cobaltUrl · 点右上角“检测 Cobalt”验证连通性'
              : '未配置：填写服务地址与 Api-Key 后全端可用',
      status: cobaltResult != null
          ? (cobaltResult.ok ? '在线' : '检测失败')
          : (cobaltConfigured ? '已配置' : '未配置'),
      color: cobaltResult != null
          ? (cobaltResult.ok ? sourceGreen : sourceRed)
          : (cobaltConfigured ? sourceBlue : sourceGrey),
    );
  }

  Widget _ytDlpRow(AppSettings settings) {
    final isDesktop = PlatformActionsService.isDesktop;
    final ytDlpPath = (isDesktop && settings.enableYtDlp)
        ? YtDlpResolver.resolveBinaryPath(customPath: settings.ytDlpPath)
        : null;
    final ytDlpFound = ytDlpPath != null && File(ytDlpPath).existsSync();
    return SourceStatusRow(
      icon: Icons.terminal_rounded,
      title: 'yt-dlp（仅桌面端）',
      description: !isDesktop
          ? '手机端不支持本地 yt-dlp，请使用内置解析器或 Cobalt'
          : !settings.enableYtDlp
              ? '已在设置中关闭'
              : ytDlpFound
                  ? '已安装：$ytDlpPath'
                  : '未找到可执行文件，请安装 yt-dlp 或在设置中填写路径',
      status: !isDesktop
          ? '仅桌面'
          : !settings.enableYtDlp
              ? '已关闭'
              : ytDlpFound
                  ? '已安装'
                  : '未安装',
      color: !isDesktop || !settings.enableYtDlp
          ? sourceGrey
          : ytDlpFound
              ? sourceGreen
              : sourceAmber,
    );
  }

  List<Widget> _basicRows() {
    return const [
      SourceStatusRow(
        icon: Icons.link_rounded,
        title: '直链视频',
        description: 'mp4 / m3u8 / webm 等 HTTP(S) 直链',
        status: '可用',
        color: sourceGreen,
      ),
      SourceStatusRow(
        icon: Icons.folder_open_rounded,
        title: '本地视频',
        description: '系统文件选择器（Android / iOS / Windows）',
        status: '可用',
        color: sourceGreen,
      ),
      SourceStatusRow(
        icon: Icons.playlist_play_rounded,
        title: 'IPTV / M3U 订阅',
        description: '在线订阅、分组筛选、搜索、多选播放',
        status: '可用',
        color: sourceGreen,
      ),
      SourceStatusRow(
        icon: Icons.content_paste_rounded,
        title: '剪贴板识别',
        description: '复制视频链接后自动提示加入分屏',
        status: '可用',
        color: sourceGreen,
      ),
    ];
  }

  Widget _buildFooter() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Text(
        '共 13 项 · 内置 7 · 引擎 2 · 基础播放 4；状态随设置与平台实时变化',
        style: const TextStyle(fontSize: 11, color: Colors.white38),
      ),
    );
  }
}
