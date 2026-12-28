import 'dart:io';

import 'resolvers/video_source_resolver.dart';

/// 系统代理自动探测（桌面端）
///
/// 背景：libmpv / FFmpeg 与 Dart `HttpClient` 都不会读取操作系统的「系统代理」设置
/// （Windows 注册表 WinINet / macOS 网络偏好），只认 `http_proxy` 环境变量。
/// 因此 Clash / v2rayN 等工具开启「系统代理」后，浏览器能上网而播放器取流仍是直连。
/// 本服务主动读取系统代理，让解析与播放「跟随设备网络」。
///
/// 说明：TUN / VPN 模式在网卡层接管流量，无需探测，天然跟随设备。
abstract final class SystemProxyService {
  static const Duration _cacheTtl = Duration(seconds: 5);

  static String? _cachedValue;
  static DateTime? _cachedAt;

  /// 探测当前生效的系统代理（短时缓存，避免每次开流都起子进程）；未开启返回 null
  static Future<String?> detect({bool forceRefresh = false}) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _cachedAt != null &&
        now.difference(_cachedAt!) < _cacheTtl) {
      return _cachedValue;
    }
    String? value;
    try {
      value = await _detectUncached();
    } catch (_) {
      value = null;
    }
    _cachedValue = value;
    _cachedAt = now;
    return value;
  }

  static Future<String?> _detectUncached() async {
    // 测试环境（flutter test）下跳过真实子进程探测，避免 FakeAsync 中留下未触发的超时 Timer
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      return fromEnvironment(Platform.environment);
    }
    if (Platform.isWindows) {
      final result = await Process.run('reg', const [
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
      ]).timeout(const Duration(seconds: 3));
      if (result.exitCode == 0) {
        final proxy = parseWindowsRegQuery(result.stdout as String? ?? '');
        if (proxy != null) return proxy;
      }
    } else if (Platform.isMacOS) {
      final result = await Process.run('scutil', const ['--proxy'])
          .timeout(const Duration(seconds: 3));
      if (result.exitCode == 0) {
        final proxy = parseMacScutil(result.stdout as String? ?? '');
        if (proxy != null) return proxy;
      }
    }
    return fromEnvironment(Platform.environment);
  }

  /// 解析 `reg query ...\Internet Settings` 输出（纯函数，便于单元测试）
  static String? parseWindowsRegQuery(String output) {
    String? valueOf(String name) {
      final match = RegExp(
        '^\\s*$name\\s+REG_\\w+\\s+(.*)\$',
        multiLine: true,
        caseSensitive: false,
      ).firstMatch(output);
      return match?.group(1)?.trim();
    }

    final enable = valueOf('ProxyEnable');
    if (enable == null || int.tryParse(enable.replaceFirst('0x', ''), radix: 16) != 1) {
      return null;
    }
    final server = valueOf('ProxyServer');
    if (server == null || server.isEmpty) return null;
    return parseWindowsProxyServer(server);
  }

  /// 解析 Windows ProxyServer 值：`127.0.0.1:7890` 或 `http=h:p;https=h:p;socks=h:p`
  static String? parseWindowsProxyServer(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    if (!value.contains('=')) {
      return ResolverHttpHelper.normalizeProxy(value);
    }
    final map = <String, String>{};
    for (final part in value.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      map[part.substring(0, idx).trim().toLowerCase()] =
          part.substring(idx + 1).trim();
    }
    for (final key in const ['https', 'http']) {
      final v = map[key];
      if (v != null && v.isNotEmpty) {
        final hostPort = v.replaceFirst(RegExp(r'^\w+://'), '');
        return ResolverHttpHelper.normalizeProxy('http://$hostPort');
      }
    }
    final socks = map['socks'];
    if (socks != null && socks.isNotEmpty) {
      final hostPort = socks.replaceFirst(RegExp(r'^\w+://'), '');
      return ResolverHttpHelper.normalizeProxy('socks5://$hostPort');
    }
    return null;
  }

  /// 解析 macOS `scutil --proxy` 输出（纯函数，便于单元测试）
  static String? parseMacScutil(String output) {
    String? field(String name) => RegExp(
          '^\\s*$name\\s*:\\s*(\\S+)',
          multiLine: true,
        ).firstMatch(output)?.group(1);

    for (final (prefix, scheme) in const [
      ('HTTPS', 'http'),
      ('HTTP', 'http'),
      ('SOCKS', 'socks5'),
    ]) {
      if (field('${prefix}Enable') != '1') continue;
      final host = field('${prefix}Proxy');
      final port = field('${prefix}Port');
      if (host == null || host.isEmpty) continue;
      return ResolverHttpHelper.normalizeProxy(
        '$scheme://$host${port != null ? ':$port' : ''}',
      );
    }
    return null;
  }

  /// 读取 `HTTPS_PROXY` / `HTTP_PROXY` / `ALL_PROXY` 环境变量（大小写均可）
  static String? fromEnvironment(Map<String, String> env) {
    for (final key in const ['HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY']) {
      final value = env[key] ?? env[key.toLowerCase()];
      final normalized = ResolverHttpHelper.normalizeProxy(value);
      if (normalized != null) return normalized;
    }
    return null;
  }

  /// 计算最终生效代理：手动代理优先；否则按开关跟随系统代理；都没有则直连
  static Future<String?> resolveEffective({
    String? manualProxy,
    bool followSystem = true,
  }) async {
    final manual = ResolverHttpHelper.normalizeProxy(manualProxy);
    if (manual != null) return manual;
    if (!followSystem) return null;
    return detect();
  }
}
