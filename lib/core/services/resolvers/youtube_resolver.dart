import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'video_source_resolver.dart';

/// YouTube 公开视频与直播解析器（基于活跃开源库 youtube_explode_dart，Win / iOS / Android 全端原生可用）
class YouTubeResolver implements VideoSourceResolver {
  const YouTubeResolver();

  @override
  String get name => 'YouTube';

  String? extractVideoId(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final host = uri.host.toLowerCase();
    final isYouTubeHost = host == 'youtu.be' ||
        host == 'youtube.com' ||
        host.endsWith('.youtube.com');
    if (!isYouTubeHost) return null;
    return VideoId.parseVideoId(trimmed);
  }

  @override
  bool canResolve(String url) => extractVideoId(url) != null;

  @override
  String? summarize(String url) {
    final id = extractVideoId(url);
    return id != null ? 'YouTube · $id' : null;
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final videoId = extractVideoId(rawUrl);
    if (videoId == null) {
      throw const FormatException('未能识别有效的 YouTube 视频 ID');
    }

    final yt = YoutubeExplode();
    try {
      final video = await yt.videos
          .get(videoId)
          .timeout(const Duration(seconds: 15));

      if (video.isLive) {
        final hlsUrl = await yt.videos.streams
            .getHttpLiveStreamUrl(video.id)
            .timeout(const Duration(seconds: 15));
        return ResolvedMedia(
          url: hlsUrl,
          title: '[直播] ${video.title}',
          httpHeaders: const {
            'User-Agent': ResolverHttpHelper.defaultUserAgent,
          },
          isLive: true,
        );
      }

      StreamManifest manifest;
      try {
        manifest = await yt.videos.streams
            .getManifest(video.id)
            .timeout(const Duration(seconds: 18));
      } catch (_) {
        manifest = await yt.videos.streams
            .getManifest(
              video.id,
              ytClients: const [
                YoutubeApiClient.androidVr,
                YoutubeApiClient.tv,
              ],
            )
            .timeout(const Duration(seconds: 18));
      }

      // 优先提取 DASH 音画分离全档位（1080p/720p/480p/360p），其次回退 muxed / hls
      if (manifest.videoOnly.isNotEmpty && manifest.audioOnly.isNotEmpty) {
        final bestAudio = manifest.audioOnly.withHighestBitrate().url.toString();
        final byHeight = <int, MediaQualityOption>{};
        for (final v in manifest.videoOnly) {
          final h = v.videoResolution.height;
          if (h <= 0) continue;
          final opt = MediaQualityOption(
            label: formatQualityLabel(h),
            height: h,
            videoUrl: v.url.toString(),
            audioUrl: bestAudio,
            bitrate: v.bitrate.bitsPerSecond,
          );
          final prev = byHeight[h];
          if (prev == null || opt.bitrate > prev.bitrate) byHeight[h] = opt;
        }
        if (byHeight.isNotEmpty) {
          final heights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
          final qualities = [for (final h in heights) byHeight[h]!];
          final chosen = qualities.firstWhere(
            (q) => q.height <= 1080,
            orElse: () => qualities.first,
          );
          return ResolvedMedia(
            url: chosen.videoUrl!,
            audioUrl: chosen.audioUrl,
            title: video.title,
            httpHeaders: const {'User-Agent': ResolverHttpHelper.defaultUserAgent},
            qualities: List.unmodifiable(qualities),
            activeQualityLabel: chosen.label,
          );
        }
      }

      if (manifest.muxed.isNotEmpty) {
        final bestMuxed = manifest.muxed.withHighestBitrate();
        return ResolvedMedia(
          url: bestMuxed.url.toString(),
          title: video.title,
          httpHeaders: const {
            'User-Agent': ResolverHttpHelper.defaultUserAgent,
          },
        );
      }

      if (manifest.hls.isNotEmpty) {
        final bestHls = manifest.hls.withHighestBitrate();
        return ResolvedMedia(
          url: bestHls.url.toString(),
          title: video.title,
          httpHeaders: const {
            'User-Agent': ResolverHttpHelper.defaultUserAgent,
          },
        );
      }

      throw const FormatException('未找到可直接播放的 YouTube 音画合一视频流');
    } finally {
      yt.close();
    }
  }
}
