import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/services/cookie_store.dart';
import '../../core/services/cookie_transfer.dart';
import '../../core/services/resolvers/bilibili_resolver.dart';
import '../../providers/settings_provider.dart';
import 'pasted_cookie_dialog.dart';

/// 设置页跨端登录凭证区块：导入 Netscape cookies.txt、粘贴 Cookie、
/// 检测 B站登录态与清除，供内置 B站 / 91porn / Pornhub 解析器使用。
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
      final picked = await FilePicker.platform.pickFiles(type: FileType.any);
      if (picked == null || !mounted) return;
      final path = picked.files.single.path;
      if (path == null || path.isEmpty) {
        _showSnack('无法读取所选文件路径');
        return;
      }
      final result = await CookieStore.importCookieFile(path);
      if (!mounted) return;
      if (result.count == 0) {
        _showSnack('未解析到 Netscape 格式 Cookie（需要 7 列 tab 分隔的 cookies.txt）');
        return;
      }
      await ref.read(settingsProvider.notifier).setCookieFilePath(result.path);
      _showSnack('已导入 ${result.count} 条 Cookie');
    } catch (e) {
      _showSnack('导入失败：$e');
    }
  }

  Future<void> _editPastedCookie() async {
    final existing =
        Map<String, String>.from(ref.read(settingsProvider).pastedCookies);
    final result = await showDialog<({String domain, String cookie})>(
      context: context,
      builder: (_) => PastedCookieDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    await _savePastedCookie(result);
  }

  Future<void> _savePastedCookie(
    ({String domain, String cookie}) result,
  ) async {
    final notifier = ref.read(settingsProvider.notifier);
    if (result.cookie.trim().isEmpty) {
      await notifier.removePastedCookie(result.domain);
    } else {
      await notifier.setPastedCookie(result.domain, result.cookie);
    }
    _showSnack('已保存 Cookie');
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final raw = data?.text ?? '';
      if (raw.trim().isEmpty) {
        _showSnack('剪贴板为空');
        return;
      }
      final parsed = await CookieTransfer.parseClipboard(raw);
      if (parsed == null) {
        _showSnack(
          '剪贴板里没有可识别的 Cookie（需为 Netscape cookies.txt 或 name=value; ... 格式）',
          seconds: 3,
        );
        return;
      }
      if (parsed.importedPath != null) {
        if (!mounted) return;
        await ref
            .read(settingsProvider.notifier)
            .setCookieFilePath(parsed.importedPath!);
        _showSnack('已从剪贴板导入 cookies.txt（${parsed.importedCount} 条）');
        return;
      }
      final existing =
          Map<String, String>.from(ref.read(settingsProvider).pastedCookies);
      if (!mounted) return;
      final result = await showDialog<({String domain, String cookie})>(
        context: context,
        builder: (_) => PastedCookieDialog(
          existing: existing,
          initialDomain: parsed.domain,
          initialCookie: parsed.cookie,
        ),
      );
      if (result == null || !mounted) return;
      await _savePastedCookie(result);
    } catch (e) {
      _showSnack('读取剪贴板失败：$e', seconds: 3);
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
      final isDesktop =
          !kIsWeb &&
          (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
      if (isDesktop) {
        final path = await FilePicker.platform.saveFile(
          dialogTitle: '导出 cookies.txt',
          fileName: 'cookies.txt',
          type: FileType.any,
        );
        if (path == null || path.isEmpty) return;
        await File(path).writeAsString(content, flush: true);
        _showSnack('已导出 $count 条 Cookie 到 $path', seconds: 3);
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

  Future<void> _verifyBilibiliLogin() async {
    final store = CookieStore.fromSettings(ref.read(settingsProvider));
    if (!store.hasCookiesFor('bilibili.com')) {
      _showSnack('请先导入 cookies.txt 或粘贴 bilibili.com 的 Cookie（至少包含 SESSDATA）', seconds: 3);
      return;
    }
    try {
      final info = await BilibiliResolver.probeLogin(store);
      _showSnack(
        info.loggedIn
            ? 'B站已登录：${info.uname ?? '未知用户'}${info.vip ? '（大会员）' : '（非大会员）'}'
            : 'B站 Cookie 无效或已过期',
        seconds: 3,
      );
    } catch (e) {
      _showSnack('检测失败：$e', seconds: 3);
    }
  }

  Future<void> _clearCookies() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('清除登录凭证'),
        content: const Text('将清除 cookies.txt 路径与所有粘贴的 Cookie（不会删除磁盘上的 cookies.txt 文件）。'),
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

  String _cookieSummary(AppSettings settings) {
    final parts = <String>[];
    if (settings.cookieFilePath != null &&
        settings.cookieFilePath!.trim().isNotEmpty) {
      parts.add('cookies.txt：${settings.cookieFilePath}');
    }
    if (settings.pastedCookies.isNotEmpty) {
      parts.add('粘贴：${settings.pastedCookies.keys.join('、')}');
    }
    return parts.isEmpty
        ? '未配置：导入 Netscape cookies.txt 或粘贴 Cookie（至少含 B站 SESSDATA / 91porn / Pornhub 登录 Cookie），供内置解析器使用'
        : parts.join('；');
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

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '登录凭证（Cookies，全端通用）',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _cookieSummary(settings),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: CookieStore.hasAnySource(settings)
                  ? const Color(0xFF4ADE80)
                  : Colors.white60,
            ),
          ),
          const SizedBox(height: 8),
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
              _compactButton(
                key: const Key('cookie-clipboard-button'),
                icon: Icons.content_paste_go_outlined,
                label: '从剪贴板粘贴',
                onPressed: _pasteFromClipboard,
              ),
              _compactButton(
                key: const Key('cookie-export-button'),
                icon: Icons.save_alt_outlined,
                label: '导出 cookies.txt',
                onPressed: _exportCookies,
              ),
              _compactButton(
                key: const Key('cookie-bili-login-button'),
                icon: Icons.verified_user_outlined,
                label: '检测 B站登录',
                onPressed: _verifyBilibiliLogin,
              ),
              if (CookieStore.hasAnySource(settings))
                TextButton(
                  key: const Key('cookie-clear-button'),
                  onPressed: _clearCookies,
                  child: const Text('清除'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
