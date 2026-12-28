import 'dart:io';

import 'cookie_store.dart';

/// Cookie 导入 / 导出与剪贴板文本解析：
/// 与 CookieStore 的域匹配核心分离，供设置页“从剪贴板粘贴 / 导出 cookies.txt”复用。
class CookieTransfer {
  /// 判断剪贴板文本是否为 Netscape cookies.txt 格式。
  static bool looksLikeNetscape(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.contains('# Netscape HTTP Cookie File')) return true;
    if (!trimmed.contains('\t')) return false;
    return CookieStore.parseNetscape(trimmed).isNotEmpty;
  }

  /// 把剪贴板内容规范化为 `name=value; ...`：兼容 `Cookie: ...` 前缀、
  /// 浏览器复制的整段请求头、curl 的 `-H 'Cookie: ...'` 以及带引号的文本。
  static String normalizeCookieInput(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return '';
    final curlMatch = RegExp(
      r"""-H\s+['"]?[Cc]ookie:\s*([^'"]+)""",
    ).firstMatch(text);
    if (curlMatch != null) {
      text = curlMatch.group(1)!.trim();
    } else {
      final lines = text
          .split(RegExp(r'\r?\n'))
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      final cookieLine = lines.firstWhere(
        (l) => l.toLowerCase().startsWith('cookie:'),
        orElse: () => lines.first,
      );
      if (cookieLine.toLowerCase().startsWith('cookie:')) {
        text = cookieLine.substring('cookie:'.length).trim();
      } else {
        text = cookieLine;
      }
    }
    while (text.length >= 2 &&
        ((text.startsWith('"') && text.endsWith('"')) ||
            (text.startsWith("'") && text.endsWith("'")))) {
      text = text.substring(1, text.length - 1).trim();
    }
    return text;
  }

  /// 从剪贴板文本 / Cookie 名推断站点域名；无法判断返回 null。
  static String? detectDomainForCookie(String cookie, {String? rawText}) {
    final haystack = '${rawText ?? ''} $cookie'.toLowerCase();
    for (final domain in CookieStore.quickCookieDomains) {
      if (haystack.contains(domain)) return domain;
    }
    final names = <String>{};
    for (final part in cookie.split(';')) {
      final idx = part.indexOf('=');
      if (idx > 0) names.add(part.substring(0, idx).trim());
    }
    const biliNames = {
      'SESSDATA',
      'bili_jct',
      'DedeUserID',
      'DedeUserID__ckMd5',
      'buvid3',
      'b_nut',
    };
    if (names.any(biliNames.contains)) return 'bilibili.com';
    const porn91Names = {'CLIPSHARE', 'CLIPSESSION', '91porn'};
    if (names.any(porn91Names.contains)) return '91porn.com';
    const pornhubNames = {'accessAgeDisclaimerPH', 'age_verified', 'il'};
    if (names.any(pornhubNames.contains)) return 'pornhub.com';
    return null;
  }

  /// 解析剪贴板内容：
  /// - Netscape 文本：写入持久化 cookies.txt，返回 `importedPath` 与条数；
  /// - Cookie 字符串：返回规范化后的 `cookie` 与推断域名；
  /// - 无法识别返回 null。
  static Future<
    ({String? importedPath, int importedCount, String? cookie, String? domain})?
  > parseClipboard(String raw) async {
    final text = raw.trim();
    if (text.isEmpty) return null;
    if (looksLikeNetscape(text)) {
      final dir = CookieStore.storageDirectory();
      await dir.create(recursive: true);
      final target = File('${dir.path}${Platform.pathSeparator}cookies.txt');
      await target.writeAsString(text, flush: true);
      return (
        importedPath: target.path,
        importedCount: CookieStore.parseNetscape(text).length,
        cookie: null,
        domain: null,
      );
    }
    final cookie = normalizeCookieInput(text);
    if (CookieStore.parsePasted('example.com', cookie).isEmpty) return null;
    return (
      importedPath: null,
      importedCount: 0,
      cookie: cookie,
      domain: detectDomainForCookie(cookie, rawText: text),
    );
  }

  /// 将新导入的 Netscape cookies.txt 与已有内容按 (domain, path, name) 去重合并，
  /// 返回合并后的 Netscape 文本与总条数（支持连续导入多个站点的 cookies.txt 互不覆盖）。
  static ({String content, int addedCount, int totalCount}) mergeNetscape(
    String existingRaw,
    String incomingRaw,
  ) {
    final merged = <String, CookieEntry>{};
    for (final e in CookieStore.parseNetscape(existingRaw)) {
      merged['${e.domain}|${e.path}|${e.name}'] = e;
    }
    final incoming = CookieStore.parseNetscape(incomingRaw);
    for (final e in incoming) {
      merged['${e.domain}|${e.path}|${e.name}'] = e;
    }
    final buffer = StringBuffer()
      ..writeln('# Netscape HTTP Cookie File')
      ..writeln('# Merged by SplitScreenPlayer');
    for (final e in merged.values) {
      final domainField = e.hostOnly ? e.domain : '.${e.domain}';
      final includeSub = e.hostOnly ? 'FALSE' : 'TRUE';
      final expires = e.expiresAt == null
          ? 0
          : e.expiresAt!.millisecondsSinceEpoch ~/ 1000;
      buffer.writeln(
        '$domainField\t$includeSub\t${e.path}\t'
        '${e.secure ? 'TRUE' : 'FALSE'}\t$expires\t${e.name}\t${e.value}',
      );
    }
    return (
      content: buffer.toString(),
      addedCount: incoming.length,
      totalCount: merged.length,
    );
  }

  /// 导出为 Netscape cookies.txt 文本；传入 [domain] 时只导出该域名及其子域 / 父域的条目。
  static String exportNetscape(CookieStore store, {String? domain}) {
    final normalized = domain == null ? '' : _normalizeDomain(domain);
    bool keep(CookieEntry e) {
      if (normalized.isEmpty) return true;
      return e.domain == normalized ||
          e.domain.endsWith('.$normalized') ||
          normalized.endsWith('.${e.domain}');
    }

    final buffer = StringBuffer()
      ..writeln('# Netscape HTTP Cookie File')
      ..writeln('# Exported by SplitScreenPlayer');
    for (final e in store.entries.where(keep)) {
      final domainField = e.hostOnly ? e.domain : '.${e.domain}';
      final includeSub = e.hostOnly ? 'FALSE' : 'TRUE';
      final expires = e.expiresAt == null
          ? 0
          : e.expiresAt!.millisecondsSinceEpoch ~/ 1000;
      buffer.writeln(
        '$domainField\t$includeSub\t${e.path}\t'
        '${e.secure ? 'TRUE' : 'FALSE'}\t$expires\t${e.name}\t${e.value}',
      );
    }
    return buffer.toString();
  }

  /// 导出并写入应用持久化目录（移动端无系统“另存为”对话框时使用），
  /// 返回文件路径；没有可导出条目时返回 null。
  static Future<String?> exportToFile(
    CookieStore store, {
    String? domain,
  }) async {
    final content = exportNetscape(store, domain: domain);
    final hasEntry = content
        .split(RegExp(r'\r?\n'))
        .any((line) => line.trim().isNotEmpty && !line.startsWith('#'));
    if (!hasEntry) return null;
    final dir = CookieStore.storageDirectory();
    await dir.create(recursive: true);
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp = '${now.year}${two(now.month)}${two(now.day)}_'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final file = File(
      '${dir.path}${Platform.pathSeparator}cookies_export_$stamp.txt',
    );
    await file.writeAsString(content, flush: true);
    return file.path;
  }

  /// 将合并后的 CookieStore（含粘贴凭证与 cookies.txt）同步落盘供桌面端 yt-dlp `--cookies` 使用；
  /// 内容未变化时不重复写盘，无有效条目时返回 null。
  static String? syncMergedFileForYtDlp(CookieStore? store) {
    if (store == null || store.length == 0) return null;
    try {
      final content = exportNetscape(store);
      final dir = CookieStore.storageDirectory();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = File(
        '${dir.path}${Platform.pathSeparator}yt_dlp_merged_cookies.txt',
      );
      if (file.existsSync() && file.readAsStringSync() == content) {
        return file.path;
      }
      file.writeAsStringSync(content, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  static String _normalizeDomain(String raw) {
    var d = raw.trim().toLowerCase();
    while (d.startsWith('.')) {
      d = d.substring(1);
    }
    return d;
  }
}
