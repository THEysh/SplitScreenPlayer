import 'dart:io';

import '../models/app_settings.dart';
import 'cookie_store.dart';
import 'resolvers/bilibili_resolver.dart';
import 'resolvers/porn91_resolver.dart';
import 'source_probe_discovery.dart';

/// 登录凭证核验状态
enum CookieVerifyState {
  checking,
  verified,
  missingKeyField,
  invalid,
  networkError,
}

/// 单站点凭证核验结果
class CookieVerifyResult {
  const CookieVerifyResult({
    required this.state,
    required this.badgeSuffix,
    required this.message,
  });

  final CookieVerifyState state;
  final String badgeSuffix;
  final String message;
}

/// 登录凭证核验服务：
/// 1) 全 9 平台零耗时核心登录字段预检；
/// 2) B站（/x/web-interface/nav）与 91porn（首页新视频页）异步联网真实核验。
class CookieVerifier {
  const CookieVerifier({
    this.bilibiliProbeOverride,
    this.porn91ProbeOverride,
  });

  final Future<({bool loggedIn, bool vip, String? uname})> Function(
    CookieStore store,
  )? bilibiliProbeOverride;

  final Future<bool> Function(CookieStore store, AppSettings settings)?
      porn91ProbeOverride;

  /// 各平台决定登录态的核心 Cookie 字段（任意命中一个即视为包含核心登录字段）
  static const Map<String, List<String>> _requiredAnyKeys = {
    'bilibili.com': ['SESSDATA'],
    'x.com': ['auth_token', 'ct0'],
    'youtube.com': ['SID', 'SAPISID', '__Secure-3PSID', 'LOGIN_INFO'],
    'douyin.com': ['sessionid', 'sessionid_ss', 'passport_csrf_token'],
    'tiktok.com': ['sessionid', 'sessionid_ss', 'sid_tt'],
    '91porn.com': ['CLIPSHARE', 'CLIPSESSION', 'UID', 'USERNAME'],
    'pornhub.com': ['il', 'ss', 'accessAgeDisclaimerPH', 'age_verified'],
    'huya.com': ['yyuid', 'udb_uid', 'L_uid'],
    'douyu.com': ['acf_auth', 'acf_uid', 'dy_did'],
  };

  /// 检查指定站点是否缺少核心登录 Cookie 字段；完整时返回 null，否则返回缺省字段提示
  static String? missingKeyHint(String domain, CookieStore store) {
    final normalized = domain.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    final required = _requiredAnyKeys[normalized];
    if (required == null || required.isEmpty) return null;
    final names = store.entries
        .where(
          (e) =>
              e.domain == normalized ||
              e.domain.endsWith('.$normalized') ||
              normalized.endsWith('.${e.domain}'),
        )
        .map((e) => e.name.toLowerCase())
        .toSet();
    final hasAny = required.any((k) => names.contains(k.toLowerCase()));
    return hasAny ? null : required.first;
  }

  /// 执行本地核心字段预检 + 支持站点的异步联网核验
  Future<CookieVerifyResult> verify(
    String domain,
    CookieStore store,
    AppSettings settings,
  ) async {
    final normalized = domain.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    final missing = missingKeyHint(normalized, store);
    if (missing != null) {
      return CookieVerifyResult(
        state: CookieVerifyState.missingKeyField,
        badgeSuffix: '缺 $missing',
        message: '$normalized 缺少核心登录字段（需含 $missing），请重新从已登录浏览器复制完整 Cookie',
      );
    }

    if (normalized == 'bilibili.com') {
      return _verifyBilibili(store);
    }
    if (normalized == '91porn.com') {
      return _verifyPorn91(store, settings);
    }

    final count = store.countFor(normalized);
    return CookieVerifyResult(
      state: CookieVerifyState.verified,
      badgeSuffix: '已就绪 · $count条',
      message: '✓ $normalized 凭证已保存并包含核心登录字段（共 $count 条）',
    );
  }

  Future<CookieVerifyResult> _verifyBilibili(CookieStore store) async {
    try {
      final probe = bilibiliProbeOverride ?? BilibiliResolver.probeLogin;
      final info = await probe(store).timeout(const Duration(seconds: 10));
      if (!info.loggedIn) {
        return const CookieVerifyResult(
          state: CookieVerifyState.invalid,
          badgeSuffix: '已失效',
          message: '✕ B站 Cookie 已失效或未登录，请重新复制含最新 SESSDATA 的 Cookie',
        );
      }
      final name = (info.uname?.trim().isNotEmpty ?? false) ? info.uname!.trim() : '已登录';
      final vipTag = info.vip ? '·大会员' : '';
      return CookieVerifyResult(
        state: CookieVerifyState.verified,
        badgeSuffix: '$name$vipTag',
        message: '✓ B站登录验证通过：$name${info.vip ? '（大会员）' : '（普通账号）'}',
      );
    } catch (e) {
      return CookieVerifyResult(
        state: CookieVerifyState.networkError,
        badgeSuffix: '未联网验证',
        message: 'B站凭证已保存，但联网核验失败：$e',
      );
    }
  }

  Future<CookieVerifyResult> _verifyPorn91(
    CookieStore store,
    AppSettings settings,
  ) async {
    try {
      final ok = porn91ProbeOverride != null
          ? await porn91ProbeOverride!(store, settings)
          : await _probePorn91Latest(store, settings);
      if (ok) {
        return const CookieVerifyResult(
          state: CookieVerifyState.verified,
          badgeSuffix: '新视频可播',
          message: '✓ 91porn 登录验证通过，已解锁近期新视频',
        );
      }
      return const CookieVerifyResult(
        state: CookieVerifyState.invalid,
        badgeSuffix: '已失效',
        message: '✕ 91porn Cookie 已失效或被风控拦截（仅老视频可播），请更新凭证',
      );
    } catch (e) {
      return CookieVerifyResult(
        state: CookieVerifyState.networkError,
        badgeSuffix: '风控/网络受限',
        message: '91porn 凭证已保存（含核心登录字段），但当前遭遇风控或网络受限：$e',
      );
    }
  }

  Future<bool> _probePorn91Latest(CookieStore store, AppSettings settings) async {
    const discovery = SourceProbeDiscovery();
    final urls = await discovery
        .discoverPorn91Videos(
          proxy: settings.networkProxy,
          followSystemProxy: settings.followSystemProxy,
          cookies: store,
          preferClassic: false,
        )
        .timeout(const Duration(seconds: 12));
    if (urls.isEmpty) {
      throw const HttpException('91porn 首页未返回视频列表（可能遭遇 Cloudflare 风控或网络受限）');
    }
    final resolver = Porn91Resolver(
      proxy: settings.networkProxy,
      followSystemProxy: settings.followSystemProxy,
      cookies: store,
    );
    try {
      await resolver.resolve(urls.first).timeout(const Duration(seconds: 12));
      return true;
    } on FormatException catch (e) {
      final msg = e.message.toLowerCase();
      // Cloudflare 403 / 访问 token 受阻 / 代理不通属于网络风控，不应误判为 Cookie 已失效
      if (msg.contains('cloudflare') ||
          msg.contains('403') ||
          msg.contains('代理') ||
          msg.contains('token')) {
        rethrow;
      }
      return false;
    }
  }
}
