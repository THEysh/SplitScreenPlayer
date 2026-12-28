import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../models/app_settings.dart';
import 'cookie_transfer.dart';

/// 单条 Cookie（来源：Netscape cookies.txt 或设置里粘贴的 Cookie 字符串）
class CookieEntry {
  const CookieEntry({
    required this.name,
    required this.value,
    required this.domain,
    required this.path,
    this.expiresAt,
    this.secure = false,
    this.hostOnly = false,
  });

  final String name;
  final String value;
  /// 已规范化的小写域名（不含前导点）
  final String domain;
  /// 规范化路径（至少以 / 开头）
  final String path;
  /// null 表示会话 Cookie
  final DateTime? expiresAt;
  final bool secure;
  /// true 表示仅精确匹配该主机；false 表示包含子域名
  final bool hostOnly;

  bool matches(Uri uri, DateTime now) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    if (secure && scheme != 'https') return false;
    if (expiresAt != null && !expiresAt!.isAfter(now)) return false;

    final host = uri.host.toLowerCase();
    if (host != domain) {
      if (hostOnly || !host.endsWith('.$domain')) return false;
    }

    final reqPath = uri.path.isEmpty ? '/' : uri.path;
    if (reqPath == path) return true;
    final prefix = path.endsWith('/') ? path : '$path/';
    return reqPath.startsWith(prefix);
  }
}

/// 跨端 Cookie 凭证库：把 Netscape cookies.txt 与用户粘贴的 Cookie 字符串合并，
/// 按浏览器规则做域 / 路径 / Secure / 过期匹配，生成请求用 `Cookie` 头。
///
/// 说明：目前保存在应用设置 / 应用私有目录，未接入系统钥匙串；
/// 后续可把粘贴的 Cookie 改为 Keychain / Keystore / DPAPI 存储。
class CookieStore {
  CookieStore._(this._entries);

  final List<CookieEntry> _entries;

  /// 设置页快捷平台与主域名（全端通用：B站 / 虎牙 / X / YouTube / TikTok / 抖音 / 91porn / Pornhub）
  static const List<({String domain, String label})> supportedPlatforms = [
    (domain: 'bilibili.com', label: 'B站'),
    (domain: 'huya.com', label: '虎牙'),
    (domain: 'x.com', label: 'X / Twitter'),
    (domain: 'youtube.com', label: 'YouTube'),
    (domain: 'tiktok.com', label: 'TikTok'),
    (domain: 'douyin.com', label: '抖音'),
    (domain: '91porn.com', label: '91porn'),
    (domain: 'pornhub.com', label: 'Pornhub'),
  ];

  /// 兼容旧常量：快捷域名列表
  static List<String> get quickCookieDomains =>
      supportedPlatforms.map((p) => p.domain).toList(growable: false);

  int get length => _entries.length;

  /// 当前全部有效 Cookie 条目（只读视图，供导出等只读操作使用）。
  List<CookieEntry> get entries => List.unmodifiable(_entries);

  /// 从应用设置组装：cookies.txt 文件 + 粘贴的 Cookie；若未指定 cookieFilePath，
  /// 兼容读取桌面端 yt-dlp 设置里填写的 cookies.txt 路径（浏览器名会被忽略）。
  factory CookieStore.fromSettings(AppSettings settings, {DateTime? now}) =>
      CookieStore.fromSources(
      filePath: settings.cookieFilePath,
      fallbackYtDlpCookies: settings.ytDlpCookies,
      pasted: settings.pastedCookies,
      now: now,
    );

  factory CookieStore.fromSources({
    String? filePath,
    String? fileContent,
    String? fallbackYtDlpCookies,
    Map<String, String> pasted = const {},
    DateTime? now,
  }) {
    final entries = <CookieEntry>[];
    final effectiveNow = now ?? DateTime.now();

    var content = fileContent;
    if (content == null) {
      final fallback = _looksLikeFilePath(fallbackYtDlpCookies)
          ? fallbackYtDlpCookies
          : null;
      final path = _resolveExistingFile(filePath) ??
          _resolveExistingFile(fallback);
      if (path != null) {
        try {
          content = File(path).readAsStringSync();
        } catch (_) {
          content = null;
        }
      }
    }
    if (content != null && content.trim().isNotEmpty) {
      entries.addAll(
        parseNetscape(content)
            .where((e) =>
                e.expiresAt == null || e.expiresAt!.isAfter(effectiveNow)),
      );
    }

    pasted.forEach((domain, raw) {
      entries.addAll(parsePasted(domain, raw));
    });

    return CookieStore._(entries);
  }

  /// 解析 Netscape 格式 cookies.txt（兼容 `#HttpOnly_` 前缀）
  static List<CookieEntry> parseNetscape(String content) {
    final result = <CookieEntry>[];
    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#HttpOnly_')) {
        line = line.substring('#HttpOnly_'.length);
      } else if (line.startsWith('#')) {
        continue;
      }

      var parts = line.split('\t');
      if (parts.length < 7) {
        parts = line.split(RegExp(r'\s+'));
      }
      if (parts.length < 7) continue;

      final domainRaw = parts[0].trim().toLowerCase();
      final includeSubdomains =
          parts[1].trim().toUpperCase() == 'TRUE' || domainRaw.startsWith('.');
      final domain =
          domainRaw.startsWith('.') ? domainRaw.substring(1) : domainRaw;
      if (domain.isEmpty) continue;

      final path = _normalizePath(parts[2].trim());
      final secure = parts[3].trim().toUpperCase() == 'TRUE';
      final expiresRaw = int.tryParse(parts[4].trim()) ?? 0;
      final expiresAt = expiresRaw > 0
          ? DateTime.fromMillisecondsSinceEpoch(expiresRaw * 1000, isUtc: true)
          : null;
      final name = parts[5].trim();
      if (name.isEmpty) continue;
      final value = parts.sublist(6).join('\t');

      result.add(
        CookieEntry(
          name: name,
          value: value,
          domain: domain,
          path: path,
          expiresAt: expiresAt,
          secure: secure,
          hostOnly: !includeSubdomains,
        ),
      );
    }
    return result;
  }

  /// 把 `name=value; name2=value2` 解析成 CookieEntry 列表（作用于指定域名及子域）
  static List<CookieEntry> parsePasted(String domainRaw, String rawCookie) {
    final domain = _normalizeDomain(domainRaw);
    if (domain.isEmpty) return const [];
    final entries = <CookieEntry>[];
    for (final part in rawCookie.split(';')) {
      final segment = part.trim();
      if (segment.isEmpty) continue;
      final idx = segment.indexOf('=');
      if (idx <= 0) continue;
      final name = segment.substring(0, idx).trim();
      final value = segment.substring(idx + 1).trim();
      if (name.isEmpty) continue;
      entries.add(
        CookieEntry(
          name: name,
          value: value,
          domain: domain,
          path: '/',
          hostOnly: false,
        ),
      );
    }
    return entries;
  }

  /// 按目标链接生成 Cookie 请求头；无匹配返回 null
  String? headerFor(Uri uri, {DateTime? now}) {
    final effectiveNow = now ?? DateTime.now();
    final matched =
        _entries.where((e) => e.matches(uri, effectiveNow)).toList();
    if (matched.isEmpty) return null;
    matched.sort((a, b) {
      final byPath = b.path.length.compareTo(a.path.length);
      if (byPath != 0) return byPath;
      return b.domain.length.compareTo(a.domain.length);
    });
    return matched.map((e) => '${e.name}=${e.value}').join('; ');
  }

  String? headerForUrl(String url, {DateTime? now}) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    return headerFor(uri, now: now);
  }

  bool hasCookiesFor(String host) => countFor(host) > 0;

  /// 返回匹配指定域名（含其子域）的有效 Cookie 条数
  int countFor(String host) {
    final normalized = host.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    return _entries
        .where(
          (e) =>
              normalized == e.domain ||
              normalized.endsWith('.${e.domain}') ||
              e.domain.endsWith('.$normalized'),
        )
        .length;
  }

  static bool hasAnySource(AppSettings settings) =>
      (settings.cookieFilePath?.trim().isNotEmpty ?? false) ||
      settings.pastedCookies.isNotEmpty ||
      (_looksLikeFilePath(settings.ytDlpCookies) &&
          _resolveExistingFile(settings.ytDlpCookies) != null);

  static bool _looksLikeFilePath(String? raw) {
    final v = raw?.trim() ?? '';
    return v.isNotEmpty &&
        (v.contains('/') || v.contains(r'\') || v.toLowerCase().endsWith('.txt'));
  }

  static String? _resolveExistingFile(String? path) {
    final trimmed = path?.trim() ?? '';
    return (trimmed.isNotEmpty && File(trimmed).existsSync()) ? trimmed : null;
  }

  static String _normalizeDomain(String raw) {
    var d = raw.trim().toLowerCase();
    while (d.startsWith('.')) {
      d = d.substring(1);
    }
    return d;
  }

  static String _normalizePath(String raw) =>
      raw.isEmpty ? '/' : (raw.startsWith('/') ? raw : '/$raw');

  /// 导入的 cookies.txt 持久化目录（iOS 沙盒 Documents、Android 应用 files、桌面用户目录）
  static Directory storageDirectory() {
    if (!kIsWeb && Platform.isAndroid) {
      return Directory('${Directory.systemTemp.parent.path}/files/cookies');
    }
    if (!kIsWeb && Platform.isIOS) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) return Directory('$home/Documents/cookies');
    }
    if (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return Directory('$home${Platform.pathSeparator}.split_screen_player${Platform.pathSeparator}cookies');
      }
    }
    return Directory('${Directory.systemTemp.path}${Platform.pathSeparator}SplitScreenPlayer${Platform.pathSeparator}cookies');
  }

  /// 把用户选择的 cookies.txt 追加合并到持久化目录，支持连续导入多个站点的 cookies.txt
  static Future<({String path, int count, int totalCount})> importCookieFile(
    String sourcePath, {
    bool mergeExisting = true,
  }) async {
    final raw = await File(sourcePath).readAsString();
    final dir = storageDirectory();
    await dir.create(recursive: true);
    final target = File('${dir.path}${Platform.pathSeparator}cookies.txt');
    final existing = (mergeExisting && await target.exists())
        ? await target.readAsString()
        : '';
    final merged = CookieTransfer.mergeNetscape(existing, raw);
    if (merged.addedCount > 0) await target.writeAsString(merged.content, flush: true);
    return (path: target.path, count: merged.addedCount, totalCount: merged.totalCount);
  }
}
