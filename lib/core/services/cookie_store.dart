import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../models/app_settings.dart';
import '../models/cookie_entry.dart';
import 'cookie_transfer.dart';

export '../models/cookie_entry.dart'
    show CookieDomainStatus, CookieDomainSummary, CookieEntry;

/// 跨端 Cookie 凭证库：把 Netscape cookies.txt 与用户粘贴的 Cookie 字符串合并，
/// 按浏览器规则做域 / 路径 / Secure / 过期匹配，生成请求用 `Cookie` 头。
class CookieStore {
  CookieStore._(this._entries, this._expiredEntries, this._snapshotNow);

  final List<CookieEntry> _entries;
  final List<CookieEntry> _expiredEntries;
  final DateTime _snapshotNow;

  /// 设置页快捷平台与主域名（全端通用：B站 / 虎牙 / 斗鱼 / X / YouTube / TikTok / 抖音 / 91porn / Pornhub）
  static const List<({String domain, String label, String perk})>
      supportedPlatforms = [
    (domain: 'bilibili.com', label: 'B站', perk: '解锁 1080p+ 登录画质'),
    (domain: 'huya.com', label: '虎牙', perk: '直播登录态'),
    (domain: 'douyu.com', label: '斗鱼', perk: '直播登录态'),
    (domain: 'x.com', label: 'X / Twitter', perk: '受限推文访问'),
    (domain: 'youtube.com', label: 'YouTube', perk: '减少防机器人拦截'),
    (domain: 'tiktok.com', label: 'TikTok', perk: '登录后解析'),
    (domain: 'douyin.com', label: '抖音', perk: '视频与直播登录态'),
    (domain: '91porn.com', label: '91porn', perk: '解锁近期新视频'),
    (domain: 'pornhub.com', label: 'Pornhub', perk: '稳定直连 MP4'),
  ];

  /// 兼容旧常量：快捷域名列表
  static List<String> get quickCookieDomains =>
      supportedPlatforms.map((p) => p.domain).toList(growable: false);

  int get length => _entries.length;
  int get expiredLength => _expiredEntries.length;

  /// 当前全部有效 Cookie 条目（只读视图，供导出等只读操作使用）。
  List<CookieEntry> get entries => List.unmodifiable(_entries);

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
    final expired = <CookieEntry>[];
    final effectiveNow = now ?? DateTime.now();

    var content = fileContent;
    if (content == null) {
      final fallback =
          _looksLikeFilePath(fallbackYtDlpCookies) ? fallbackYtDlpCookies : null;
      final path =
          _resolveExistingFile(filePath) ?? _resolveExistingFile(fallback);
      if (path != null) {
        try {
          content = File(path).readAsStringSync();
        } catch (_) {
          content = null;
        }
      }
    }
    if (content != null && content.trim().isNotEmpty) {
      for (final e in parseNetscape(content)) {
        if (e.expiresAt == null || e.expiresAt!.isAfter(effectiveNow)) {
          entries.add(e);
        } else {
          expired.add(e);
        }
      }
    }

    pasted.forEach((domain, raw) => entries.addAll(parsePasted(domain, raw)));
    return CookieStore._(entries, expired, effectiveNow);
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

  static bool _domainMatches(String normalizedHost, String entryDomain) =>
      normalizedHost == entryDomain ||
      normalizedHost.endsWith('.$entryDomain') ||
      entryDomain.endsWith('.$normalizedHost');

  /// 返回匹配指定域名（含其子域）的有效 Cookie 条数
  int countFor(String host) {
    final normalized = _normalizeDomain(host);
    return _entries.where((e) => _domainMatches(normalized, e.domain)).length;
  }

  /// 返回单站点的四态摘要（未配置 / 有效 / 3天内即将过期 / 已过期）
  CookieDomainSummary summaryFor(String host) {
    final normalized = _normalizeDomain(host);
    final valid = _entries.where((e) => _domainMatches(normalized, e.domain)).toList();
    final expired = _expiredEntries.where((e) => _domainMatches(normalized, e.domain)).length;
    if (valid.isEmpty) {
      return (
        status: expired > 0 ? CookieDomainStatus.expired : CookieDomainStatus.none,
        validCount: 0,
        expiredCount: expired,
        minRemaining: null,
      );
    }
    Duration? minRem;
    for (final e in valid) {
      if (e.expiresAt == null) continue;
      final rem = e.expiresAt!.difference(_snapshotNow);
      if (minRem == null || rem < minRem) minRem = rem;
    }
    final expiringSoon = minRem != null && minRem <= const Duration(days: 3);
    return (
      status: expiringSoon ? CookieDomainStatus.expiringSoon : CookieDomainStatus.valid,
      validCount: valid.length,
      expiredCount: expired,
      minRemaining: minRem,
    );
  }

  /// 返回用户配置过但不在预设列表中的额外域名（避免“有凭证但胶囊全灰”）
  List<String> extraDomains() {
    final preset = supportedPlatforms.map((p) => p.domain).toList();
    final extras = <String>{};
    for (final e in [..._entries, ..._expiredEntries]) {
      if (!preset.any((p) => _domainMatches(p, e.domain))) {
        extras.add(e.domain);
      }
    }
    return extras.toList()..sort();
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
