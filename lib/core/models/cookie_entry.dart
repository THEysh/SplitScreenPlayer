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

/// 单站点 Cookie 凭证状态（供设置页四态高亮提示）
enum CookieDomainStatus { none, valid, expiringSoon, expired }

/// 单站点凭证摘要（含有效条数、已过期条数与最近剩余有效期）
typedef CookieDomainSummary = ({
  CookieDomainStatus status,
  int validCount,
  int expiredCount,
  Duration? minRemaining,
});
