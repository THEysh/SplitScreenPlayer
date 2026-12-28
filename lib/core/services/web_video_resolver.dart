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
    return WebVideoResolver(
      resolvers: builtins,
      fallbackResolvers: fallbacks,
      preferFallback: preferOpenSourceResolvers && fallbacks.isNotEmpty,
    );
  }

  final List<VideoSourceResolver> _resolvers;
  final List<VideoSourceResolver> _fallbackResolvers;
  final bool preferFallback;

  static const Set<String> _domesticHosts = {
    'bilibili.com',
    'b23.tv',
    'huya.com',
    'douyu.com',
    'douyin.com',
    'iesdouyin.com',
  };

  static const Set<String> _overseasEngineFirstHosts = {
    'youtube.com',
    'youtu.be',
    'tiktok.com',
  };

  static bool _matchesHostSet(String url, Set<String> domains) {
    final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
    if (host.isEmpty) return false;
    return domains.any((d) => host == d || host.endsWith('.$d'));
  }

  /// 国内外智能分流：
  /// - 国内站（B站 / 虎牙 / 抖音）：始终优先走本机内置直连，不绕远程海外 Cobalt；
  /// - 海外站（YouTube / TikTok）：配置了 yt-dlp / Cobalt 时优先走开源引擎直达；
  /// - 其余站点：遵循用户设置的 [preferFallback]。
  Iterable<VideoSourceResolver> _resolversForUrl(String url) {
    if (_fallbackResolvers.isEmpty) return _resolvers;
    if (_matchesHostSet(url, _domesticHosts)) {
      return [..._resolvers, ..._fallbackResolvers];
    }
    // TikTok 优先走内置 TikTokResolver（100% 无水印直链，无 webapp-prime 403）；失败再降级 Cobalt / yt-dlp
    if (_matchesHostSet(url, const {'tiktok.com'})) {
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

  /// 按智能分流责任链依次尝试解析；前序失败时自动降级至下一个匹配的引擎
  /// [preferredQualityKey] 非空时，对支持按需切清晰度的解析器透传目标档位（如斗鱼 rate / B站直播 qn / Cobalt 画质）
  Future<ResolvedMedia> resolve(
    String rawUrl, {
    String? preferredQualityKey,
  }) async {
    final url = rawUrl.trim();
    final matched = [
      for (final resolver in _resolversForUrl(url))
        if (resolver.canResolve(url)) resolver,
    ];
    if (matched.isEmpty) {
      return ResolvedMedia(url: url, title: url);
    }

    final errors = <String>[];
    for (final resolver in matched) {
      try {
        if (preferredQualityKey != null &&
            preferredQualityKey.isNotEmpty &&
            resolver is QualitySwitchableResolver) {
          return await resolver.resolveWithQuality(url, preferredQualityKey);
        }
        return await resolver.resolve(url);
      } catch (e) {
        errors.add('[${resolver.name}] $e');
      }
    }
    throw FormatException(errors.join('；'));
  }
}
