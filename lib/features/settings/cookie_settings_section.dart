import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services/cookie_store.dart';
import '../../core/services/cookie_transfer.dart';
import '../../providers/settings_provider.dart';
import 'pasted_cookie_dialog.dart';

/// 设置页跨端登录凭证区块：
/// 支持多份 Netscape cookies.txt 追加合并导入 + 按平台可视化展示与独立编辑。
class CookieSettingsSection extends ConsumerStatefulWidget {
  const CookieSettingsSection({super.key});

  @override
  ConsumerState<CookieSettingsSection> createState() =>
      _CookieSettingsSectionState();
}

class _CookieSettingsSectionState extends ConsumerState<CookieSettingsSection> {
  void _showSnack(String message, {int seconds = 2}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: Duration(seconds: seconds)),
    );
  }

  Future<void> _importCookiesTxt() async {
    try {
      final files = await FilePicker.pickFiles(type: FileType.any);
      if (files.isEmpty || !mounted) return;
      String? lastPath;
      var added = 0;
      var total = 0;
      for (final file in files) {
        final path = file.path;
        if (path == null || path.isEmpty) continue;
        final res = await CookieStore.importCookieFile(path);
        if (res.count > 0) {
          lastPath = res.path;
          added += res.count;
          total = res.totalCount;
        }
      }
      if (!mounted) return;
      if (lastPath == null || added == 0) {
        _showSnack('未解析到 Netscape 格式 Cookie（需 7 列 tab 分隔的 cookies.txt）');
        return;
      }
      await ref.read(settingsProvider.notifier).setCookieFilePath(lastPath);
      _showSnack('已合并导入 $added 条 Cookie（当前文件共 $total 条）');
    } catch (e) {
      _showSnack('导入失败：$e');
    }
  }

  Future<void> _editPastedCookie({String? initialDomain}) async {
    final existing =
        Map<String, String>.from(ref.read(settingsProvider).pastedCookies);
    final result = await showDialog<({String domain, String cookie})>(
      context: context,
      builder: (_) => PastedCookieDialog(
        existing: existing,
        initialDomain: initialDomain,
      ),
    );
    if (result == null || !mounted) return;
    final notifier = ref.read(settingsProvider.notifier);
    final normalized = CookieTransfer.normalizeCookieInput(result.cookie);
    if (normalized.isEmpty) {
      await notifier.removePastedCookie(result.domain);
      _showSnack('已移除 ${result.domain} 的粘贴凭证');
    } else {
      await notifier.setPastedCookie(result.domain, normalized);
      _showSnack('已保存 ${result.domain} 登录凭证');
    }
  }

  Future<void> _exportCookies() async {
    try {
      final store = CookieStore.fromSettings(ref.read(settingsProvider));
      final content = CookieTransfer.exportNetscape(store);
      final count = store.length;
      if (count == 0) {
        _showSnack('当前没有可导出的 Cookie');
        return;
      }
      final isDesktop = !kIsWeb &&
          (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
      if (isDesktop) {
        final uri = await FilePicker.saveFile(
          dialogTitle: '导出 cookies.txt',
          fileName: 'cookies.txt',
          bytes: Uint8List.fromList(utf8.encode(content)),
          mimeType: 'text/plain',
        );
        if (uri == null) return;
        final saved = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
        _showSnack('已导出 $count 条 Cookie 到 $saved', seconds: 3);
        return;
      }
      final path = await CookieTransfer.exportToFile(store);
      if (path == null) {
        _showSnack('当前没有可导出的 Cookie');
        return;
      }
      await Clipboard.setData(ClipboardData(text: content));
      _showSnack('已导出 $count 条 Cookie 到 $path，并复制到剪贴板', seconds: 4);
    } catch (e) {
      _showSnack('导出失败：$e', seconds: 3);
    }
  }

  Future<void> _clearCookies() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('清除登录凭证'),
        content: const Text('将清除已合并的 cookies.txt 路径与全部粘贴凭证。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(settingsProvider.notifier).clearCookies();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final store = CookieStore.fromSettings(settings);
    final hasAny = CookieStore.hasAnySource(settings) || store.length > 0;
    final configuredCount = CookieStore.supportedPlatforms
        .where((p) => store.hasCookiesFor(p.domain))
        .length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '登录凭证（Cookies，全端通用）',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
              if (store.length > 0)
                Text(
                  '已配 $configuredCount 个平台 · ${store.length} 条',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF4ADE80),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            hasAny
                ? '点击下方任意平台可独立添加、修改或移除凭证；导入多个 cookies.txt 将自动去重合并'
                : '支持多站点导入 cookies.txt 或点击下方平台直接粘贴 Cookie',
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
          const SizedBox(height: 10),
          _buildPlatformBadges(store),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _compactButton(
                key: const Key('cookie-import-button'),
                icon: Icons.file_open_outlined,
                label: '导入 cookies.txt',
                onPressed: _importCookiesTxt,
              ),
              _compactButton(
                key: const Key('cookie-paste-button'),
                icon: Icons.edit_outlined,
                label: '粘贴 Cookie',
                onPressed: _editPastedCookie,
              ),
              if (hasAny)
                _compactButton(
                  key: const Key('cookie-export-button'),
                  icon: Icons.save_alt_outlined,
                  label: '导出 cookies.txt',
                  onPressed: _exportCookies,
                ),
              if (hasAny)
                TextButton(
                  key: const Key('cookie-clear-button'),
                  onPressed: _clearCookies,
                  child: const Text('清空全部'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPlatformBadges(CookieStore store) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: CookieStore.supportedPlatforms.map((p) {
        final count = store.countFor(p.domain);
        final active = count > 0;
        const green = Color(0xFF4ADE80);
        return InkWell(
          key: Key('cookie-platform-badge-${p.domain}'),
          borderRadius: BorderRadius.circular(999),
          onTap: () => _editPastedCookie(initialDomain: p.domain),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: active
                  ? green.withValues(alpha: 0.14)
                  : const Color(0xFF1B2230),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: active
                    ? green.withValues(alpha: 0.45)
                    : const Color(0xFF2B3548),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  active ? Icons.check_circle_outline : Icons.add_rounded,
                  size: 13,
                  color: active ? green : Colors.white54,
                ),
                const SizedBox(width: 4),
                Text(
                  active ? '${p.label} · $count条' : p.label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    color: active ? green : Colors.white70,
                  ),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _compactButton({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    return OutlinedButton.icon(
      key: key,
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        textStyle: const TextStyle(fontSize: 12),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      label: Text(label),
    );
  }
}
