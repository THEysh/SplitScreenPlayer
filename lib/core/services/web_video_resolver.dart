import 'resolvers/bilibili_resolver.dart';
import 'resolvers/twitter_resolver.dart';
import 'resolvers/video_source_resolver.dart';

export 'resolvers/video_source_resolver.dart'
    show ResolvedMedia, VideoSourceResolver;

/// 网页视频解析注册表：统一调度各平台解析插件，支持按需注册扩展
class WebVideoResolver {
  WebVideoResolver({List<VideoSourceResolver>? resolvers})
      : _resolvers = List<VideoSourceResolver>.unmodifiable(
          resolvers ??
              const <VideoSourceResolver>[
                BilibiliResolver(),
                TwitterResolver(),
              ],
        );

  final List<VideoSourceResolver> _resolvers;

  bool canResolve(String url) =>
      _resolvers.any((resolver) => resolver.canResolve(url));

  String? summarize(String url) {
    for (final resolver in _resolvers) {
      final summary = resolver.summarize(url);
      if (summary != null) return summary;
    }
    return null;
  }

  Future<ResolvedMedia> resolve(String rawUrl) async {
    final url = rawUrl.trim();
    for (final resolver in _resolvers) {
      if (resolver.canResolve(url)) {
        return resolver.resolve(url);
      }
    }
    return ResolvedMedia(url: url, title: url);
  }
}
