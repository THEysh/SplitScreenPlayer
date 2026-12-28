import 'package:material_ui/material_ui.dart';

import '../../core/services/cookie_store.dart';
import '../../core/services/cookie_verifier.dart';

/// 登录凭证四态平台徽标网格（支持保存后异步核验状态覆盖展示）
class CookiePlatformBadgeGrid extends StatelessWidget {
  const CookiePlatformBadgeGrid({
    super.key,
    required this.store,
    required this.onSelectDomain,
    this.verifyResults = const {},
  });

  final CookieStore store;
  final ValueChanged<String> onSelectDomain;
  final Map<String, CookieVerifyResult> verifyResults;

  static const _green = Color(0xFF4ADE80);
  static const _blue = Color(0xFF60A5FA);
  static const _amber = Color(0xFFFBBF24);
  static const _red = Color(0xFFF87171);

  @override
  Widget build(BuildContext context) {
    final extras = store.extraDomains();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final p in CookieStore.supportedPlatforms)
          _badgeChip(p.domain, p.label, store.summaryFor(p.domain)),
        for (final d in extras)
          _badgeChip(d, d, store.summaryFor(d)),
      ],
    );
  }

  Widget _badgeChip(String domain, String label, CookieDomainSummary info) {
    final verified = verifyResults[domain];
    final isChecking = verified?.state == CookieVerifyState.checking;
    final (Color bg, Color border, Color fg, IconData icon, String text) =
        verified != null
            ? _styleFromVerify(label, verified)
            : _styleFromSummary(label, info);

    return InkWell(
      key: Key('cookie-platform-badge-$domain'),
      borderRadius: BorderRadius.circular(999),
      onTap: () => onSelectDomain(domain),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isChecking)
              SizedBox(
                width: 11,
                height: 11,
                child: CircularProgressIndicator(strokeWidth: 1.6, color: fg),
              )
            else
              Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
            Text(
              text,
              style: TextStyle(
                fontSize: 11,
                fontWeight: (verified == null &&
                        info.status == CookieDomainStatus.none)
                    ? FontWeight.w400
                    : FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }

  (Color, Color, Color, IconData, String) _styleFromVerify(
    String label,
    CookieVerifyResult r,
  ) =>
      switch (r.state) {
        CookieVerifyState.checking => (
            _blue.withValues(alpha: 0.16),
            _blue.withValues(alpha: 0.65),
            _blue,
            Icons.hourglass_top_rounded,
            '$label · 验证中',
          ),
        CookieVerifyState.verified => (
            _green.withValues(alpha: 0.22),
            _green.withValues(alpha: 0.8),
            _green,
            Icons.verified_rounded,
            '$label · ${r.badgeSuffix}',
          ),
        CookieVerifyState.missingKeyField || CookieVerifyState.networkError => (
            _amber.withValues(alpha: 0.18),
            _amber.withValues(alpha: 0.7),
            _amber,
            Icons.warning_amber_rounded,
            '$label · ${r.badgeSuffix}',
          ),
        CookieVerifyState.invalid => (
            _red.withValues(alpha: 0.18),
            _red.withValues(alpha: 0.75),
            _red,
            Icons.error_outline_rounded,
            '$label · ${r.badgeSuffix}',
          ),
      };

  (Color, Color, Color, IconData, String) _styleFromSummary(
    String label,
    CookieDomainSummary info,
  ) =>
      switch (info.status) {
        CookieDomainStatus.valid => (
            _green.withValues(alpha: 0.2),
            _green.withValues(alpha: 0.75),
            _green,
            Icons.verified_rounded,
            '$label · ${info.validCount}条',
          ),
        CookieDomainStatus.expiringSoon => (
            _amber.withValues(alpha: 0.18),
            _amber.withValues(alpha: 0.7),
            _amber,
            Icons.schedule_rounded,
            '$label · ${info.minRemaining!.inDays.clamp(1, 3)}天后过期',
          ),
        CookieDomainStatus.expired => (
            _red.withValues(alpha: 0.16),
            _red.withValues(alpha: 0.7),
            _red,
            Icons.error_outline_rounded,
            '$label · 已过期',
          ),
        CookieDomainStatus.none => (
            const Color(0xFF1B2230),
            const Color(0xFF2B3548),
            Colors.white70,
            Icons.add_rounded,
            label,
          ),
      };
}
