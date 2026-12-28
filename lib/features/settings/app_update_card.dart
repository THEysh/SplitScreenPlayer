import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_update_info.dart';
import '../../core/models/download_task.dart';
import '../../core/services/app_update_service.dart';
import '../../providers/settings_provider.dart';
import '../../providers/update_provider.dart';

/// 设置页独立卡片：当前版本展示、网络自适应检查更新（GitHub 直连 ↔ 镜像回退）与三端安装入口
class AppUpdateCard extends ConsumerStatefulWidget {
  const AppUpdateCard({super.key});

  @override
  ConsumerState<AppUpdateCard> createState() => _AppUpdateCardState();
}

class _AppUpdateCardState extends ConsumerState<AppUpdateCard> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(updateProvider.notifier).ensureCurrentVersionLoaded();
      }
    });
  }

  Future<void> _openMirrorConfigDialog() async {
    final settings = ref.read(settingsProvider);
    final res = await showDialog<
        ({String mirrorUrl, int timeoutMs, UpdateProbeMode probeMode})>(
      context: context,
      builder: (_) => _UpdateMirrorConfigDialog(
        initialMirrorUrl: settings.updateMirrorBaseUrl,
        initialTimeoutMs: settings.updateProbeTimeoutMs,
        initialProbeMode: settings.updateProbeMode,
      ),
    );
    if (res == null || !mounted) return;
    await ref.read(settingsProvider.notifier).setUpdateConfig(
          mirrorBaseUrl: res.mirrorUrl,
          probeTimeoutMs: res.timeoutMs,
          probeMode: res.probeMode,
        );
  }

  Future<void> _copyIosAssetLink(UpdateNotifier notifier) async {
    final link = notifier.resolveAssetDownloadUrl();
    if (link == null) return;
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制 IPA 下载链接，可直接用于 Sideloadly / AltStore 更新安装'),
        duration: Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final updateState = ref.watch(updateProvider);
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(updateProvider.notifier);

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
          _buildHeader(updateState, notifier),
          const Divider(height: 1),
          ListTile(
            title: Text(
              '当前版本：${updateState.currentVersion?.displayVersion ?? '读取中...'}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
            subtitle: Text(
              _buildRouteSubtitle(updateState, settings.updateMirrorBaseUrl),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
            trailing: FilledButton.icon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(fontSize: 12),
              ),
              onPressed: (updateState.status == UpdateStatus.checking ||
                      updateState.status == UpdateStatus.downloading)
                  ? null
                  : notifier.checkForUpdates,
              icon: Icon(
                updateState.status == UpdateStatus.checking
                    ? Icons.hourglass_top_rounded
                    : Icons.system_update_alt_rounded,
                size: 16,
              ),
              label: Text(
                updateState.status == UpdateStatus.checking ? '检查中...' : '检查更新',
              ),
            ),
          ),
          _buildStatusPanel(updateState, notifier),
        ],
      ),
    );
  }

  Widget _buildHeader(UpdateState updateState, UpdateNotifier notifier) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              '版本与更新',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12),
            ),
            onPressed: _openMirrorConfigDialog,
            icon: const Icon(Icons.tune_rounded, size: 15),
            label: const Text('更新源设置'),
          ),
        ],
      ),
    );
  }

  String _buildRouteSubtitle(UpdateState state, String mirrorUrl) {
    final info = state.updateInfo;
    if (info == null) {
      return '默认 GitHub Releases · 网络不通时自动切换镜像（$mirrorUrl）';
    }
    final latency =
        info.probeLatencyMs != null ? ' · ${info.probeLatencyMs}ms' : '';
    final fallbackTag = info.fallbackTriggered ? '（已自动回退）' : '（自动优选）';
    return '本次线路：${info.routeUsed.label}$latency$fallbackTag';
  }

  Widget _buildStatusPanel(UpdateState state, UpdateNotifier notifier) {
    return switch (state.status) {
      UpdateStatus.idle => const SizedBox.shrink(),
      UpdateStatus.checking => const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 10),
              Text(
                '正在探测 GitHub 直连延迟并获取最新版本...',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ],
          ),
        ),
      UpdateStatus.upToDate => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(
            children: [
              const Icon(
                Icons.check_circle_outline_rounded,
                size: 16,
                color: Color(0xFF4ADE80),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '已是最新版本（最新 Release：${state.updateInfo?.tagName ?? ''}）',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF4ADE80),
                  ),
                ),
              ),
              TextButton(
                onPressed: notifier.openReleasePage,
                child: const Text('查看 Release', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
      UpdateStatus.available => _buildAvailablePanel(state, notifier),
      UpdateStatus.downloading => _buildDownloadingPanel(state, notifier),
      UpdateStatus.readyToInstall || UpdateStatus.installing =>
        _buildReadyToInstallPanel(state, notifier),
      UpdateStatus.error => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                state.errorMessage ?? '更新过程中发生未知错误',
                style: const TextStyle(fontSize: 12, color: Colors.redAccent),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: notifier.checkForUpdates,
                    icon: const Icon(Icons.refresh_rounded, size: 15),
                    label: const Text('重试检查'),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: notifier.openReleasePage,
                    child: const Text('浏览器打开 Releases'),
                  ),
                ],
              ),
            ],
          ),
        ),
    };
  }

  Widget _buildAvailablePanel(UpdateState state, UpdateNotifier notifier) {
    final info = state.updateInfo!;
    final isIos = AppUpdateService.currentPlatformKey == 'ios';
    final hasAsset = info.platformAsset != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.new_releases_outlined,
                size: 16,
                color: Color(0xFF60A5FA),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '发现新版本：${info.tagName}'
                  '${hasAsset ? ' · ${info.platformAsset!.name}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF60A5FA),
                  ),
                ),
              ),
            ],
          ),
          if (info.releaseNotes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 110),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF0D1117),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF232936)),
              ),
              child: SingleChildScrollView(
                child: Text(
                  info.releaseNotes,
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ),
            ),
          ],
          if (state.statusMessage != null) ...[
            const SizedBox(height: 6),
            Text(
              state.statusMessage!,
              style: const TextStyle(fontSize: 11, color: Colors.amberAccent),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (!isIos && hasAsset)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  onPressed: notifier.downloadUpdate,
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: Text(
                    '下载更新（${DownloadTask.formatBytes(info.platformAsset!.sizeBytes)}）',
                  ),
                ),
              if (isIos && hasAsset)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  onPressed: () => _copyIosAssetLink(notifier),
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: const Text('复制 IPA 链接（Sideloadly）'),
                ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: notifier.openReleasePage,
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                label: Text(isIos ? '前往 Release 页面下载' : '打开 Release 页面'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadingPanel(UpdateState state, UpdateNotifier notifier) {
    final pct = state.downloadProgress != null
        ? '${(state.downloadProgress! * 100).toStringAsFixed(0)}%'
        : '下载中...';
    final sizeText = state.totalBytes > 0
        ? '${DownloadTask.formatBytes(state.downloadedBytes)} / ${DownloadTask.formatBytes(state.totalBytes)}'
        : DownloadTask.formatBytes(state.downloadedBytes);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(
            value: state.downloadProgress,
            minHeight: 5,
            borderRadius: BorderRadius.circular(999),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  '正在下载安装包 · $pct ($sizeText)',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: notifier.cancelDownload,
                child: const Text('取消'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReadyToInstallPanel(UpdateState state, UpdateNotifier notifier) {
    final isInstalling = state.status == UpdateStatus.installing;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.statusMessage ?? '安装包已就绪',
            style: const TextStyle(fontSize: 12, color: Color(0xFF4ADE80)),
          ),
          if (state.downloadedFilePath != null) ...[
            const SizedBox(height: 2),
            Text(
              state.downloadedFilePath!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Colors.white54),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed:
                    isInstalling ? null : notifier.installDownloadedUpdate,
                icon: const Icon(Icons.install_desktop_rounded, size: 16),
                label: Text(isInstalling ? '正在调起安装...' : '立即安装 / 打开包'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _UpdateMirrorConfigDialog extends StatefulWidget {
  const _UpdateMirrorConfigDialog({
    required this.initialMirrorUrl,
    required this.initialTimeoutMs,
    required this.initialProbeMode,
  });

  final String initialMirrorUrl;
  final int initialTimeoutMs;
  final UpdateProbeMode initialProbeMode;

  @override
  State<_UpdateMirrorConfigDialog> createState() =>
      _UpdateMirrorConfigDialogState();
}

class _UpdateMirrorConfigDialogState extends State<_UpdateMirrorConfigDialog> {
  late final TextEditingController _mirrorController;
  late final TextEditingController _timeoutController;
  late UpdateProbeMode _probeMode;

  @override
  void initState() {
    super.initState();
    _mirrorController = TextEditingController(text: widget.initialMirrorUrl);
    _timeoutController =
        TextEditingController(text: widget.initialTimeoutMs.toString());
    _probeMode = widget.initialProbeMode;
  }

  @override
  void dispose() {
    _mirrorController.dispose();
    _timeoutController.dispose();
    super.dispose();
  }

  void _save() {
    final timeout =
        (int.tryParse(_timeoutController.text.trim()) ?? 3500).clamp(1000, 15000);
    Navigator.of(context).pop((
      mirrorUrl: _mirrorController.text.trim(),
      timeoutMs: timeout,
      probeMode: _probeMode,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.sizeOf(context).width - 40).clamp(260.0, 460.0);
    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      title: const Text('更新源与网络探测设置'),
      content: SizedBox(
        width: width,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _mirrorController,
                decoration: const InputDecoration(
                  labelText: '镜像加速地址（支持前缀或 {url} 模板）',
                  hintText: AppUpdateConfig.defaultMirrorBaseUrl,
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _timeoutController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'GitHub 直连探测超时（毫秒，1000~15000）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<UpdateProbeMode>(
                initialValue: _probeMode,
                decoration: const InputDecoration(
                  labelText: '直连探测方式',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final m in UpdateProbeMode.values)
                    DropdownMenuItem(value: m, child: Text(m.label)),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _probeMode = v);
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _mirrorController.text = AppUpdateConfig.defaultMirrorBaseUrl;
            _timeoutController.text = '3500';
            setState(() => _probeMode = UpdateProbeMode.head);
          },
          child: const Text('恢复默认'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}
