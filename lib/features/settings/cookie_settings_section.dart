import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services/cookie_store.dart';
import '../../core/services/cookie_transfer.dart';
import '../../core/services/cookie_verifier.dart';
import '../../providers/settings_provider.dart';
import 'cookie_badge_grid.dart';
import 'pasted_cookie_dialog.dart';

/// 设置页跨端登录凭证区块：
/// 支持多份 Netscape cookies.txt 追加合并导入 + 四态高亮可视化凭证徽标（有效 / 即将过期 / 已过期 / 未配置）。
class CookieSettingsSection extends ConsumerStatefulWidget {
  const CookieSettingsSection({super.key});

  @override
  ConsumerState<CookieSettingsSection> createState() =>
      _CookieSettingsSectionState();
}

class _CookieSettingsSectionState extends ConsumerState<CookieSettingsSection> {
  static const _green = Color(0xFF4ADE80);
  static const _red = Color(0xFFF87171);

  final Map<String, CookieVerifyResult> _verifyResults = {};
  final CookieVerifier _verifier = const CookieVerifier();

  Future<void> _verifyDomain(String domain, {bool showFeedback = true}) async {
    final normalized = domain.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    if (normalized.isEmpty || !mounted) return;
    setState(() {
      _verifyResults[normalized] = const CookieVerifyResult(
        state: CookieVerifyState.checking,
        badgeSuffix: '验证中',
        message: '正在核验登录凭证...',
      );
    });
    final settings = ref.read(settingsProvider);
    final store = CookieStore.fromSettings(settings);
    final res = await _verifier.verify(normalized, store, settings);
    if (!mounted) return;
    setState(() => _verifyResults[normalized] = res);
    if (showFeedback) _showSnack(res.message, seconds: 3);
  }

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
      _showSnack('✓ 已合并导入 $added 条 Cookie（共 $total 条），正在核验有效平台...', seconds: 3);
      final store = CookieStore.fromSettings(ref.read(settingsProvider));
      for (final p in CookieStore.supportedPlatforms) {
        if (store.hasCookiesFor(p.domain)) {
          _verifyDomain(p.domain, showFeedback: false);
        }
      }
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
      setState(() => _verifyResults.remove(result.domain.trim().toLowerCase()));
      _showSnack('已移除 ${result.domain} 的登录凭证');
    } else {
      await notifier.setPastedCookie(result.domain, normalized);
      // 测试环境下跳过真实公网核验，仅做本地核心字段预检
      if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
        final store = CookieStore.fromSettings(ref.read(settingsProvider));
        final missing = CookieVerifier.missingKeyHint(result.domain, store);
        if (missing != null) {
          _showSnack('${result.domain} 缺少核心登录字段（$missing）', seconds: 3);
        } else {
          _showSnack('✓ ${result.domain} 登录凭证已生效', seconds: 2);
        }
        return;
      }
      await _verifyDomain(result.domain);
    }
  }

  Future<void> _exportCookies() async {
    try {
      final store = CookieStore.fromSettings(ref.read(settingsProvider));
      final content = CookieTransfer.exportNetscape(store);
      if (store.length == 0) return _showSnack('当前没有可导出的有效 Cookie');
      final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
      if (isDesktop) {
        final uri = await FilePicker.saveFile(
          dialogTitle: '导出 cookies.txt',
          fileName: 'cookies.txt',
          bytes: Uint8List.fromList(utf8.encode(content)),
          mimeType: 'text/plain',
        );
        if (uri == null) return;
        final saved = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
        return _showSnack('已导出 ${store.length} 条 Cookie 到 $saved', seconds: 3);
      }
      final path = await CookieTransfer.exportToFile(store);
      if (path == null) return _showSnack('当前没有可导出的有效 Cookie');
      await Clipboard.setData(ClipboardData(text: content));
      _showSnack('已导出 ${store.length} 条 Cookie 到 $path，并复制到剪贴板', seconds: 4);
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
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('清除')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(settingsProvider.notifier).clearCookies();
    if (mounted) setState(_verifyResults.clear);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final store = CookieStore.fromSettings(settings);
    final hasAny = CookieStore.hasAnySource(settings) ||
        store.length > 0 ||
        store.expiredLength > 0;
    final activePlatforms = CookieStore.supportedPlatforms
        .where((p) => store.hasCookiesFor(p.domain))
        .toList();
    final expiredPlatforms = CookieStore.supportedPlatforms
        .where((p) => store.summaryFor(p.domain).status == CookieDomainStatus.expired)
        .length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeaderRow(activePlatforms.length, expiredPlatforms, store),
          const SizedBox(height: 5),
          _buildStatusSubtitle(activePlatforms, expiredPlatforms, hasAny, store),
          const SizedBox(height: 10),
          CookiePlatformBadgeGrid(
            store: store,
            verifyResults: _verifyResults,
            onSelectDomain: (d) => _editPastedCookie(initialDomain: d),
          ),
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

  Widget _buildHeaderRow(int activeCount, int expiredCount, CookieStore store) {
    final Color? pillColor = activeCount > 0
        ? _green
        : (expiredCount > 0 ? _red : null);
    final pillText = activeCount > 0
        ? '已生效 $activeCount 站 · ${store.length} 条'
        : (expiredCount > 0 ? '$expiredCount 站凭证已过期' : null);
    return Row(
      children: [
        const Expanded(
          child: Text(
            '登录凭证（Cookies，全端通用）',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
          ),
        ),
        if (pillText != null && pillColor != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: pillColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: pillColor.withValues(alpha: 0.5)),
            ),
            child: Text(
              pillText,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: pillColor),
            ),
          ),
      ],
    );
  }

  Widget _buildStatusSubtitle(
    List<({String domain, String label, String perk})> active,
    int expiredCount,
    bool hasAny,
    CookieStore store,
  ) {
    if (active.isNotEmpty) {
      final perks = active.take(3).map((p) => '${p.label}（${p.perk}）').join('、');
      return Text(
        '当前已生效：$perks',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: _green),
      );
    }
    if (expiredCount > 0 || (hasAny && store.length == 0)) {
      return const Text(
        '检测到已导入的凭证全部已过期，请点击下方红色平台重新粘贴或导入最新 cookies.txt',
        style: TextStyle(fontSize: 12, color: _red),
      );
    }
    return const Text(
      '支持多站点导入 cookies.txt 自动去重合并，或点击下方平台直接粘贴 Cookie',
      style: TextStyle(fontSize: 12, color: Colors.white60),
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
