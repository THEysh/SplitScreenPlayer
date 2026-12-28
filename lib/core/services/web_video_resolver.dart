import 'platform_actions_service.dart';
import 'cookie_store.dart';
import '../models/video_quality.dart';
import 'resolvers/bilibili_live_resolver.dart';
import 'resolvers/bilibili_resolver.dart';
import 'resolvers/cobalt_api_resolver.dart';
import 'resolvers/huya_live_resolver.dart';
import 'resolvers/porn91_resolver.dart';
import 'resolvers/pornhub_resolver.dart';
import 'resolvers/twitter_resolver.dart';
import 'resolvers/video_source_resolver.dart';
import 'resolvers/youtube_resolver.dart';
import 'resolvers/yt_dlp_resolver.dart';

export 'resolvers/video_source_resolver.dart'
    show ResolvedMedia, VideoSourceResolver;

/// 网页视频解析注册表：支持「专用快速解析 + 开源通用引擎（yt-dlp / Cobalt）」自动降级责任链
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
    CookieStore? cookies,
  }) {
    final fallbacks = <VideoSourceResolver>[
      if (enableYtDlp && PlatformActionsService.isDesktop)
        YtDlpResolver(
          executablePath: ytDlpPath,
          proxy: proxy,
          followSystemProxy: followSystemProxy,
          cookies: ytDlpCookies,
        ),
      if (cobaltApiUrl != null && cobaltApiUrl.trim().isNotEmpty)
        CobaltApiResolver(
          apiUrl: cobaltApiUrl,
          apiKey: cobaltApiKey,
          videoQuality: videoQuality,
        ),
    ];
    final builtins = <VideoSourceResolver>[
      const BilibiliLiveResolver(),
      const HuyaLiveResolver(),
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

  Iterable<VideoSourceResolver> get _orderedResolvers => preferFallback
      ? [..._fallbackResolvers, ..._resolvers]
      : [..._resolvers, ..._fallbackResolvers];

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

  /// 按责任链依次尝试解析；若前序解析器失败，自动降级至下一个匹配的开源引擎
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final url = rawUrl.trim();
    final matched = [
      for (final resolver in _orderedResolvers)
        if (resolver.canResolve(url)) resolver,
    ];
    if (matched.isEmpty) {
      return ResolvedMedia(url: url, title: url);
    }

    final errors = <String>[];
    for (final resolver in matched) {
      try {
        return await resolver.resolve(url);
      } catch (e) {
        errors.add('[${resolver.name}] $e');
      }
    }
    throw FormatException(errors.join('；'));
  }
}
