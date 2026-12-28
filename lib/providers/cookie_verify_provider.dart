import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/cookie_store.dart';
import '../core/services/cookie_verifier.dart';
import 'settings_provider.dart';

/// 会话级登录凭证核验状态缓存：
/// 避免设置页 ListView 滚动回收或进出页面时丢失红/绿核验结果。
class CookieVerifyNotifier extends Notifier<Map<String, CookieVerifyResult>> {
  final CookieVerifier _verifier = const CookieVerifier();

  @override
  Map<String, CookieVerifyResult> build() => const {};

  String _norm(String domain) =>
      domain.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');

  /// 核验单个平台凭证并持久化到当前会话缓存，返回最终核验结果
  Future<CookieVerifyResult?> verifyDomain(String domain) async {
    final key = _norm(domain);
    if (key.isEmpty) return null;
    state = Map.unmodifiable({
      ...state,
      key: const CookieVerifyResult(
        state: CookieVerifyState.checking,
        badgeSuffix: '验证中',
        message: '正在核验登录凭证...',
      ),
    });
    final settings = ref.read(settingsProvider);
    final store = CookieStore.fromSettings(settings);
    final res = await _verifier.verify(key, store, settings);
    state = Map.unmodifiable({...state, key: res});
    return res;
  }

  void remove(String domain) {
    final key = _norm(domain);
    if (!state.containsKey(key)) return;
    final next = Map<String, CookieVerifyResult>.from(state)..remove(key);
    state = Map.unmodifiable(next);
  }

  void clear() {
    if (state.isEmpty) return;
    state = const {};
  }
}

final cookieVerifyProvider =
    NotifierProvider<CookieVerifyNotifier, Map<String, CookieVerifyResult>>(
  CookieVerifyNotifier.new,
);
