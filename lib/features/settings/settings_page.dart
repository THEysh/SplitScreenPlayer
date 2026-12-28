import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/layout_state.dart';
import '../../core/services/download_service.dart';
import '../../providers/settings_provider.dart';
import 'app_update_card.dart';
import 'resolver_settings_card.dart';

/// 应用设置页：默认布局、默认音频策略、后台策略、记住上次会话、常用视频源收藏管理
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('设置与偏好'),
        backgroundColor: const Color(0xFF131720),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _SectionCard(
                title: '播放与布局偏好',
                children: [
                  ListTile(
                    title: const Text('默认启动布局'),
                    subtitle: const Text('未启用“记住上次会话”时生效'),
                    trailing: DropdownButton<SplitLayoutType>(
                      isDense: true,
                      style: const TextStyle(fontSize: 13, color: Colors.white),
                      value: settings.defaultLayout,
                      underline: const SizedBox.shrink(),
                      onChanged: (value) {
                        if (value != null) notifier.setDefaultLayout(value);
                      },
                      items: [
                        for (final type in SplitLayoutType.values)
                          DropdownMenuItem(
                            value: type,
                            child: Text(type.label),
                          ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: const Text('默认音频策略'),
                    subtitle: const Text('控制启动时的多路音频混音模式'),
                    trailing: DropdownButton<AudioPolicy>(
                      isDense: true,
                      style: const TextStyle(fontSize: 13, color: Colors.white),
                      value: settings.defaultAudioPolicy,
                      underline: const SizedBox.shrink(),
                      onChanged: (value) {
                        if (value != null) {
                          notifier.setDefaultAudioPolicy(value);
                        }
                      },
                      items: [
                        for (final policy in AudioPolicy.values)
                          DropdownMenuItem(
                            value: policy,
                            child: Text(policy.label),
                          ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: const Text('后台 / 切屏播放策略'),
                    subtitle: const Text('切换应用或最小化窗口时的播放行为'),
                    trailing: DropdownButton<BackgroundPolicy>(
                      isDense: true,
                      style: const TextStyle(fontSize: 13, color: Colors.white),
                      value: settings.backgroundPolicy,
                      underline: const SizedBox.shrink(),
                      onChanged: (value) {
                        if (value != null) notifier.setBackgroundPolicy(value);
                      },
                      items: [
                        for (final policy in BackgroundPolicy.values)
                          DropdownMenuItem(
                            value: policy,
                            child: Text(policy.label),
                          ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: const Text('移动端最大并发播放路数'),
                    subtitle: const Text('iOS / Android 多窗播放超限时自动暂停最早非激活窗口，防止硬解爆内存'),
                    trailing: DropdownButton<int>(
                      isDense: true,
                      style: const TextStyle(fontSize: 13, color: Colors.white),
                      value: settings.maxConcurrentMobilePlayers,
                      underline: const SizedBox.shrink(),
                      onChanged: (value) {
                        if (value != null) {
                          notifier.setMaxConcurrentMobilePlayers(value);
                        }
                      },
                      items: const [
                        DropdownMenuItem(value: 2, child: Text('2 路')),
                        DropdownMenuItem(value: 3, child: Text('3 路')),
                        DropdownMenuItem(value: 4, child: Text('4 路（推荐）')),
                        DropdownMenuItem(value: 5, child: Text('5 路')),
                        DropdownMenuItem(value: 6, child: Text('6 路')),
                        DropdownMenuItem(value: 0, child: Text('不限制')),
                      ],
                    ),
                  ),
              const Divider(height: 1),
              SwitchListTile(
                title: const Text('记住上次的布局与播放源'),
                subtitle: const Text('下次启动自动恢复窗口布局、分割比例与各窗口队列（暂停状态待播）'),
                value: settings.rememberLastSession,
                onChanged: notifier.setRememberLastSession,
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('默认下载路径'),
                subtitle: Text(
                  DownloadService.supportsCustomDirectory
                      ? DownloadService.resolveDownloadDirectory(
                          customPath: settings.downloadDirectory,
                        ).path
                      : '应用专属下载目录（iOS 可在系统「文件」App → 我的 iPhone → SplitScreenPlayer 查看）',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.white60),
                ),
                trailing: DownloadService.supportsCustomDirectory
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (settings.downloadDirectory != null)
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                textStyle: const TextStyle(fontSize: 12),
                              ),
                              onPressed: () =>
                                  notifier.setDownloadDirectory(null),
                              child: const Text('恢复默认'),
                            ),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              textStyle: const TextStyle(fontSize: 12),
                            ),
                            onPressed: () async {
                              final picked = await ref
                                  .read(mediaPickerProvider)
                                  .pickDirectory();
                              if (picked != null && picked.isNotEmpty) {
                                await notifier.setDownloadDirectory(picked);
                              }
                            },
                            child: const Text('更改'),
                          ),
                        ],
                      )
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 18),
          const ResolverSettingsCard(),
          const SizedBox(height: 18),
          _SectionCard(
            title: '常用视频源收藏夹 (${settings.favoriteSources.length})',
            trailing: FilledButton.icon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => _showAddFavoriteDialog(context, ref),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('添加常用源'),
            ),
            children: [
              if (settings.favoriteSources.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(
                    child: Text(
                      '暂无收藏源，可点击右上角添加，或在选源弹窗/播放列表中点星标收藏',
                      style: TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  ),
                )
              else
                for (var i = 0; i < settings.favoriteSources.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  ListTile(
                    leading: const Icon(
                      Icons.star_rounded,
                      color: Colors.amberAccent,
                    ),
                    title: Text(
                      settings.favoriteSources[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      settings.favoriteSources[i].uri,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white38,
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: '删除收藏',
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: Colors.redAccent,
                      ),
                      onPressed: () => notifier.removeFavoriteSource(
                        settings.favoriteSources[i].uri,
                      ),
                    ),
                  ),
                ],
            ],
          ),
          const SizedBox(height: 18),
          const _SectionCard(
            title: '快捷键速查（作用于当前激活窗口）',
            children: [
              Padding(
                padding: EdgeInsets.all(14),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Chip(label: Text('Space：播放 / 暂停')),
                    Chip(label: Text('1 / 2 / 3：切换激活窗口')),
                    Chip(label: Text('M：静音 / 取消静音')),
                    Chip(label: Text('F：单独全屏 / 退出全屏')),
                    Chip(label: Text('Esc：退出全屏')),
                    Chip(label: Text('← / →：快退 / 快进 5 秒')),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const AppUpdateCard(),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAddFavoriteDialog(
    BuildContext context,
    WidgetRef ref,
  ) {
    return showDialog<void>(
      context: context,
      builder: (_) => const _AddFavoriteDialog(),
    );
  }
}

class _AddFavoriteDialog extends ConsumerStatefulWidget {
  const _AddFavoriteDialog();

  @override
  ConsumerState<_AddFavoriteDialog> createState() => _AddFavoriteDialogState();
}

class _AddFavoriteDialogState extends ConsumerState<_AddFavoriteDialog> {
  final _urlController = TextEditingController();
  final _titleController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _urlController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final raw = _urlController.text.trim();
    if (raw.isEmpty) {
      setState(() => _errorText = '请输入视频地址');
      return;
    }
    final picker = ref.read(mediaPickerProvider);
    final uri = Uri.tryParse(raw);
    final item = (uri != null &&
            (uri.scheme == 'http' || uri.scheme == 'https'))
        ? picker.fromNetworkUrl(raw, title: _titleController.text)
        : picker.fromLocalPath(raw, title: _titleController.text);
    await ref.read(settingsProvider.notifier).addFavoriteSource(item);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final dialogWidth =
        (MediaQuery.sizeOf(context).width - 40).clamp(260.0, 440.0);

    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: const Text('添加常用视频源'),
      content: SizedBox(
        width: dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _urlController,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: '视频 URL（https://...）或本地文件路径',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  errorText: _errorText,
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _titleController,
                decoration: const InputDecoration(
                  hintText: '名称（可选）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _submit(),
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
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.children,
    this.trailing,
  });

  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ?trailing,
              ],
            ),
          ),
          const Divider(height: 1),
          ...children,
        ],
      ),
    );
  }
}
