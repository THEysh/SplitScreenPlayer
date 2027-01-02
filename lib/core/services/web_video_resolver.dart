import '../models/video_quality.dart';
import 'cookie_store.dart';
import 'cookie_transfer.dart';
import 'platform_actions_service.dart';
import 'resolvers/bilibili_live_resolver.dart';
import 'resolvers/bilibili_resolver.dart';
import 'resolvers/cobalt_api_resolver.dart';
import 'resolvers/douyin_live_resolver.dart';
import 'resolvers/douyin_resolver.dart';
import 'resolvers/douyu_live_resolver.dart';
import 'resolvers/huya_live_resolver.dart';
import 'resolvers/porn91_resolver.dart';
import 'resolvers/pornhub_resolver.dart';
import 'resolvers/tiktok_resolver.dart';
import 'resolvers/twitter_resolver.dart';
import 'resolvers/video_source_resolver.dart';
import 'resolvers/youtube_resolver.dart';
import 'resolvers/yt_dlp_resolver.dart';

export 'resolvers/video_source_resolver.dart'
    show ResolvedMedia, VideoSourceResolver;

/// 网页视频解析注册表：
/// 支持「国内外自动分流 + 专用直连解析 + 开源通用引擎（yt-dlp / Cobalt）」降级责任链。
class WebVideoResolver {
  WebVideoResolver({
    List<VideoSourceResolver>? resolvers,
    List<VideoSourceResolver> fallbackResolvers = const [],
    this.preferFallback = false,
  })  : _resolvers = List<VideoSourceResolver>.unmodifiable(
          resolvers ??
              const <VideoSourceResolver>[
                BilibiliResolver(),
                BilibiliLiveResolver(),
                HuyaLiveResolver(),
                DouyuLiveResolver(),
                DouyinLiveResolver(),
                DouyinResolver(),
                TikTokResolver(),
                TwitterResolver(),
                YouTubeResolver(),
                Porn91Resolver(),
                PornhubResolver(),
              ],
        ),
        _fallbackResolvers = List<VideoSourceResolver>.unmodifiable(
          fallbackResolvers,
        );

  /// 按当前应用设置组装完整解析链（内置零配置层 + 桌面 yt-dlp + 全端 Cobalt 网关）
  factory WebVideoResolver.fromConfig({
    required bool enableYtDlp,
    String? ytDlpPath,
    String? cobaltApiUrl,
    String? cobaltApiKey,
    VideoQualityPreference videoQuality = VideoQualityPreference.max,
    bool preferOpenSourceResolvers = false,
    String? proxy,
    bool followSystemProxy = true,
    String? ytDlpCookies,
    String? cookieFilePath,
    CookieStore? cookies,
  }) {
    // 桌面端 yt-dlp 未单独配 cookies 时，自动同步合并后的统一凭证（含粘贴 Cookie 与 cookies.txt）
    final effectiveYtDlpCookies =
        (ytDlpCookies != null && ytDlpCookies.trim().isNotEmpty)
            ? ytDlpCookies
            : (PlatformActionsService.isDesktop
                ? (CookieTransfer.syncMergedFileForYtDlp(cookies) ??
                    cookieFilePath)
                : cookieFilePath);
    final fallbacks = <VideoSourceResolver>[
      if (enableYtDlp && PlatformActionsService.isDesktop)
        YtDlpResolver(
          executablePath: ytDlpPath,
          proxy: proxy,
          followSystemProxy: followSystemProxy,
          cookies: effectiveYtDlpCookies,
          videoQuality: videoQuality,
        ),
      if (cobaltApiUrl != null && cobaltApiUrl.trim().isNotEmpty)
        CobaltApiResolver(
          apiUrl: cobaltApiUrl,
          apiKey: cobaltApiKey,
          videoQuality: videoQuality,
        ),
    ];
    final builtins = <VideoSourceResolver>[
      BilibiliLiveResolver(cookies: cookies),
      HuyaLiveResolver(cookies: cookies),
      DouyuLiveResolver(cookies: cookies, videoQuality: videoQuality),
      DouyinLiveResolver(cookies: cookies, videoQuality: videoQuality),
      DouyinResolver(cookies: cookies),
      TikTokResolver(
        proxy: proxy,
        followSystemProxy: followSystemProxy,
        videoQuality: videoQuality,
      ),
      const TwitterResolver(),
      const YouTubeResolver(),
      BilibiliResolver(cookies: cookies, videoQuality: videoQuality),
      PornhubResolver(
        proxy: proxy,
        followSystemProxy: followSystemProxy,
        cookies: cookies,
        videoQuality: videoQuality,
      ),
      Porn91Resolver(
        proxy: proxy,
        followSystemProxy: followSystemProxy,
        cookies: cookies,
      ),
    ];
    // 忽略旧版本遗留的 preferOpenSourceResolvers，统一按站点实测最优主通道路由 + 自动降级
    return WebVideoResolver(
      resolvers: builtins,
      fallbackResolvers: fallbacks,
      preferFallback: false,
    );
  }

  final List<VideoSourceResolver> _resolvers;
  final List<VideoSourceResolver> _fallbackResolvers;
  final bool preferFallback;

  /// 必须优先走本机内置直连的站点（国内站 + 强绑定本机 IP/Cookie/专用接口的海外站）
  static const Set<String> _directFirstHosts = {
    'bilibili.com',
    'b23.tv',
    'huya.com',
    'douyu.com',
    'douyin.com',
    'iesdouyin.com',
    'pornhub.com',
    'pornhub.net',
    'pornhub.org',
    '91porn.com',
    'x.com',
    'twitter.com',
  };

  /// TikTok 域名集合（内置直链优先，失败降级 Cobalt → yt-dlp）
  static const Set<String> _tiktokHosts = {
    'tiktok.com',
    'vm.tiktok.com',
    'vt.tiktok.com',
  };

  /// 开源引擎优先的站点（YouTube：桌面 yt-dlp 4K/8K DASH、移动 Cobalt 绕风控，失败降级内置）
  static const Set<String> _overseasEngineFirstHosts = {
    'youtube.com',
    'youtu.be',
  };

  static bool _matchesHostSet(String url, Set<String> domains) {
    final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
    if (host.isEmpty) return false;
    return domains.any((d) => host == d || host.endsWith('.$d'));
  }

  /// 全站最优固定路由 + 自动降级链：
  /// - 国内站 & IP/Cookie 强绑定站（B站 / 虎牙 / 斗鱼 / 抖音 / Pornhub / 91porn / X）：始终内置直连优先；
  /// - TikTok：始终内置 TikTokResolver 优先，失败降级 Cobalt → yt-dlp；
  /// - YouTube：开源引擎（yt-dlp / Cobalt）优先，失败降级内置；
  /// - 其他长尾站点：无内置匹配时自动交由 yt-dlp / Cobalt 兜底。
  Iterable<VideoSourceResolver> _resolversForUrl(String url) {
    if (_fallbackResolvers.isEmpty) return _resolvers;
    if (_matchesHostSet(url, _directFirstHosts)) {
      return [..._resolvers, ..._fallbackResolvers];
    }
    if (_matchesHostSet(url, _tiktokHosts)) {
      final cobaltFirst = [
        ..._fallbackResolvers.where((r) => r.name == 'Cobalt'),
        ..._fallbackResolvers.where((r) => r.name != 'Cobalt'),
      ];
      return [..._resolvers, ...cobaltFirst];
    }
    if (_matchesHostSet(url, _overseasEngineFirstHosts) || preferFallback) {
      return [..._fallbackResolvers, ..._resolvers];
    }
    return [..._resolvers, ..._fallbackResolvers];
  }

  bool canResolve(String url) =>
      _resolvers.any((resolver) => resolver.canResolve(url)) ||
      _fallbackResolvers.any((resolver) => resolver.canResolve(url));

  String? summarize(String url) {
    for (final resolver in _resolvers) {
      final summary = resolver.summarize(url);
      if (summary != null) return summary;
    }
    for (final resolver in _fallbackResolvers) {
      final summary = resolver.summarize(url);
      if (summary != null) return summary;
    }
    return null;
  }

  /// 是否还存在可降级的备用解析器（阶段 C 起播失败自动降级前判断）
  bool hasAlternateResolver(
    String rawUrl, {
    required Set<String> excludeResolvers,
  }) {
    final url = rawUrl.trim();
    return _resolversForUrl(url).any(
      (r) => !excludeResolvers.contains(r.name) && r.canResolve(url),
    );
  }

  /// 按智能分流责任链依次尝试解析；前序失败时自动降级至下一个匹配的引擎
  /// [preferredQualityKey] 非空时，对支持按需切清晰度的解析器透传目标档位（如斗鱼 rate / B站直播 qn / Cobalt 画质）
  /// [excludeResolvers] 非空时跳过指定引擎（用于阶段 C 起播失败后自动降级到下一引擎）
  Future<ResolvedMedia> resolve(
    String rawUrl, {
    String? preferredQualityKey,
    Set<String> excludeResolvers = const {},
  }) async {
    final url = rawUrl.trim();
    final hasBuiltinMatch = _resolvers.any(
      (r) => !excludeResolvers.contains(r.name) && r.canResolve(url),
    );
    final matched = [
      for (final resolver in _resolversForUrl(url))
        if (!excludeResolvers.contains(resolver.name) &&
            resolver.canResolve(url))
          resolver,
    ];
    if (matched.isEmpty) {
      return ResolvedMedia(url: url, title: url);
    }

    // 仅通用兜底引擎命中且无专用内置解析器匹配时，先做轻量 HEAD 媒体类型嗅探：
    // 若服务端直接返回 video/*、audio/*、HLS/DASH，则跳过 Cobalt / yt-dlp 直通 libmpv
    if (!hasBuiltinMatch &&
        excludeResolvers.isEmpty &&
        await ResolverHttpHelper.probeDirectMediaContentType(url)) {
      return ResolvedMedia(url: url, title: url);
    }

    final errors = <String>[];
    for (final resolver in matched) {
      try {
        if (preferredQualityKey != null &&
            preferredQualityKey.isNotEmpty &&
            resolver is QualitySwitchableResolver) {
          final res =
              await resolver.resolveWithQuality(url, preferredQualityKey);
          return res.withResolverName(resolver.name);
        }
        final res = await resolver.resolve(url);
        return res.withResolverName(resolver.name);
      } catch (e) {
        errors.add('[${resolver.name}] $e');
      }
    }
    throw FormatException(errors.join('；'));
  }
}
