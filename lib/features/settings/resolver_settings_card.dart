import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services/platform_actions_service.dart';
import 'cookie_settings_section.dart';
import 'video_quality_tile.dart';
import '../../core/services/resolvers/cobalt_api_resolver.dart';
import '../../core/services/resolvers/yt_dlp_resolver.dart';
import '../../providers/settings_provider.dart';

/// 设置页独立卡片：管理桌面端 yt-dlp 兜底、全端 Cobalt 远程解析网关与降级优先策略
class ResolverSettingsCard extends ConsumerStatefulWidget {
  const ResolverSettingsCard({super.key});

  @override
  ConsumerState<ResolverSettingsCard> createState() =>
      _ResolverSettingsCardState();
}

class _ResolverSettingsCardState extends ConsumerState<ResolverSettingsCard> {
  static String? _cachedYtDlpVersion;
  static String? _cachedYtDlpPath;
  static bool _hasCheckedOnce = false;

  String? _ytDlpVersion;
  bool _checkingYtDlp = false;

  @override
  void initState() {
    super.initState();
    if (PlatformActionsService.isDesktop &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      final currentPath = ref.read(settingsProvider).ytDlpPath;
      if (_hasCheckedOnce && _cachedYtDlpPath == currentPath) {
        _ytDlpVersion = _cachedYtDlpVersion;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) => _detectYtDlp());
      }
    }
  }

  Future<void> _detectYtDlp({bool showFeedback = false}) async {
    if (!mounted) return;
    setState(() => _checkingYtDlp = true);
    final customPath = ref.read(settingsProvider).ytDlpPath;
    final version = await YtDlpResolver.detectVersion(customPath: customPath);
    _cachedYtDlpPath = customPath;
    _cachedYtDlpVersion = version;
    _hasCheckedOnce = true;
    if (!mounted) return;
    setState(() {
      _ytDlpVersion = version;
      _checkingYtDlp = false;
    });
    if (showFeedback) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            version != null
                ? '已检测到本机 yt-dlp（版本 $version）'
                : '未检测到 yt-dlp（若刚安装请重启软件，或点「自定义路径」指定 yt-dlp.exe）',
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _editYtDlpPath() async {
    final current = ref.read(settingsProvider).ytDlpPath ?? '';
    final result = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleFieldDialog(
        title: '自定义 yt-dlp 路径',
        hintText: '留空自动从 PATH 查找，或填 C:\\tools\\yt-dlp.exe',
        initialValue: current,
      ),
    );
    if (result == null || !mounted) return;
    await ref.read(settingsProvider.notifier).setYtDlpPath(result);
    await _detectYtDlp();
  }

  Future<void> _editYtDlpCookies() async {
    final current = ref.read(settingsProvider).ytDlpCookies ?? '';
    final result = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleFieldDialog(
        title: 'yt-dlp Cookies 来源',
        hintText: 'firefox 或 D:\\cookies.txt（留空不使用）',
        helperText: '填浏览器名（firefox / chrome / edge，可写 firefox:Profile）将读取该浏览器登录态；'
            'Chrome/Edge 新版 Cookies 加密且需关闭浏览器，推荐 firefox 或用扩展导出 Netscape 格式 cookies.txt。'
            '用于需要登录 / 年龄验证 / 每日次数限制的站点。',
        initialValue: current,
      ),
    );
    if (result == null || !mounted) return;
    await ref.read(settingsProvider.notifier).setYtDlpCookies(result);
  }

  Future<void> _editNetworkProxy() async {
    final current = ref.read(settingsProvider).networkProxy ?? '';
    final result = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleFieldDialog(
        title: '网络代理',
        hintText: 'http://127.0.0.1:7890（留空直连）',
        helperText: '同时用于 yt-dlp 解析与播放器取流。播放器仅支持 HTTP 代理；'
            '填 socks5:// 时只有 yt-dlp 解析会走代理。',
        initialValue: current,
      ),
    );
    if (result == null || !mounted) return;
    final ok = await ref.read(settingsProvider.notifier).setNetworkProxy(result);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('代理格式无效，示例：http://127.0.0.1:7890 或 socks5://127.0.0.1:1080'),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _editCobaltConfig() async {
    final settings = ref.read(settingsProvider);
    final result = await showDialog<({String url, String apiKey})>(
      context: context,
      builder: (_) => _CobaltConfigDialog(
        initialUrl: settings.cobaltApiUrl ?? '',
        initialApiKey: settings.cobaltApiKey ?? '',
      ),
    );
    if (result == null || !mounted) return;
    await ref.read(settingsProvider.notifier).setCobaltConfig(
          apiUrl: result.url,
          apiKey: result.apiKey,
        );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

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
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 12, 10),
            child: Text(
              '开源视频源解析引擎',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          const Divider(height: 1),
          if (PlatformActionsService.isDesktop) ...[
            SwitchListTile(
              title: const Text('桌面端启用本机 yt-dlp 兜底'),
              subtitle: Text(
                _checkingYtDlp
                    ? '正在检测本机 yt-dlp...'
                    : (_ytDlpVersion != null
                        ? '已就绪：yt-dlp $_ytDlpVersion（覆盖斗鱼 / 虎牙 / Twitch / 抖音 / 小红书等上千站）'
                        : '未检测到 yt-dlp（命令行执行 winget install yt-dlp 后点检测即可启用）'),
                style: TextStyle(
                  fontSize: 12,
                  color: _ytDlpVersion != null
                      ? const Color(0xFF4ADE80)
                      : Colors.white60,
                ),
              ),
              value: settings.enableYtDlp,
              onChanged: notifier.setEnableYtDlp,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: _checkingYtDlp
                        ? null
                        : () => _detectYtDlp(showFeedback: true),
                    icon: const Icon(Icons.refresh_rounded, size: 15),
                    label: const Text('重新检测'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: _editYtDlpPath,
                    icon: const Icon(Icons.terminal_rounded, size: 15),
                    label: Text(
                      settings.ytDlpPath != null ? '已自定义路径' : '自定义路径',
                    ),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: _editYtDlpCookies,
                    icon: const Icon(Icons.cookie_outlined, size: 15),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(
                        settings.ytDlpCookies != null
                            ? 'Cookies：${settings.ytDlpCookies}'
                            : '配置 Cookies',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
          ],
          const CookieSettingsSection(),
          const Divider(height: 1),
          // 移动端随系统 VPN / 蜂窝网络走，不提供桌面端专属的代理与 Cookies 入口
          if (PlatformActionsService.isDesktop) ...[
            ListTile(
              title: const Text('网络代理（仅桌面端）'),
              subtitle: Text(
                settings.networkProxy != null
                    ? '已启用：${settings.networkProxy}'
                    : '未配置（默认跟随系统代理；若代理工具仅开本地端口，可手动填 http://127.0.0.1:7890）',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: settings.networkProxy != null
                      ? const Color(0xFF60A5FA)
                      : Colors.white60,
                ),
              ),
              trailing: OutlinedButton(
                key: const Key('network-proxy-config-button'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: _editNetworkProxy,
                child: Text(settings.networkProxy != null ? '修改' : '配置'),
              ),
            ),
            SwitchListTile(
              title: const Text('自动跟随系统代理'),
              subtitle: const Text(
                '默认开启：读取系统代理设置；TUN / VPN 模式无需开启',
                style: TextStyle(fontSize: 12),
              ),
              value: settings.followSystemProxy,
              onChanged: notifier.setFollowSystemProxy,
            ),
            const Divider(height: 1),
          ],
          const VideoQualityTile(),
          const Divider(height: 1),
          ListTile(
            title: const Text('Cobalt 远程解析网关（全端通用）'),
            subtitle: Text(
              settings.cobaltApiUrl != null
                  ? '已配置：${settings.cobaltApiUrl}'
                  : '未配置（可在局域网 NAS / 电脑运行开源 imputnet/cobalt，iOS/安卓免重签同步更新）',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: settings.cobaltApiUrl != null
                    ? const Color(0xFF60A5FA)
                    : Colors.white60,
              ),
            ),
            trailing: OutlinedButton(
              key: const Key('cobalt-config-button'),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(fontSize: 12),
              ),
              onPressed: _editCobaltConfig,
              child: Text(settings.cobaltApiUrl != null ? '修改' : '配置'),
            ),
          ),
          const Divider(height: 1),
          SwitchListTile(
            title: const Text('优先使用开源引擎（yt-dlp / Cobalt）'),
            subtitle: const Text(
              '关闭时默认优先用内置快速直连（B站 / X / YouTube），失败自动降级；开启时由开源引擎优先接管',
              style: TextStyle(fontSize: 12),
            ),
            value: settings.preferOpenSourceResolvers,
            onChanged: notifier.setPreferOpenSourceResolvers,
          ),
        ],
      ),
    );
  }
}

class _SingleFieldDialog extends StatefulWidget {
  const _SingleFieldDialog({
    required this.title,
    required this.hintText,
    required this.initialValue,
    this.helperText,
  });

  final String title;
  final String hintText;
  final String initialValue;
  final String? helperText;

  @override
  State<_SingleFieldDialog> createState() => _SingleFieldDialogState();
}

class _SingleFieldDialogState extends State<_SingleFieldDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.sizeOf(context).width - 40).clamp(260.0, 440.0);
    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      title: Text(widget.title),
      content: SizedBox(
        width: width,
        child: TextField(
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: widget.hintText,
            helperText: widget.helperText,
            helperMaxLines: 5,
            border: const OutlineInputBorder(),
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

class _CobaltConfigDialog extends StatefulWidget {
  const _CobaltConfigDialog({
    required this.initialUrl,
    required this.initialApiKey,
  });

  final String initialUrl;
  final String initialApiKey;

  @override
  State<_CobaltConfigDialog> createState() => _CobaltConfigDialogState();
}

class _CobaltConfigDialogState extends State<_CobaltConfigDialog> {
  late final TextEditingController _urlController;
  late final TextEditingController _keyController;
  bool _testing = false;
  ({bool ok, String message})? _testResult;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl);
    _keyController = TextEditingController(text: widget.initialApiKey);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final res = await CobaltApiResolver.testConnection(
      apiUrl: _urlController.text,
      apiKey: _keyController.text,
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = res;
    });
  }

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.sizeOf(context).width - 40).clamp(260.0, 460.0);
    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      title: const Text('配置 Cobalt 远程解析网关'),
      content: SizedBox(
        width: width,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _urlController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Cobalt API 地址（留空即停用）',
                  hintText: 'http://192.168.1.178:9000',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _keyController,
                decoration: const InputDecoration(
                  labelText: 'API Key（可选，仅服务端开启认证时填写）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _testing ? null : _test,
                    icon: const Icon(Icons.wifi_tethering_rounded, size: 16),
                    label: Text(_testing ? '检测中...' : '测试连接'),
                  ),
                  const SizedBox(width: 10),
                  if (_testResult != null)
                    Expanded(
                      child: Text(
                        _testResult!.message,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: _testResult!.ok
                              ? const Color(0xFF4ADE80)
                              : Colors.redAccent,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Docker 参考：docker run -d -p 9000:9000 -e API_URL=http://<主机IP>:9000 ghcr.io/imputnet/cobalt:11',
                style: TextStyle(fontSize: 11, color: Colors.white54),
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
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            url: _urlController.text.trim(),
            apiKey: _keyController.text.trim(),
          )),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
