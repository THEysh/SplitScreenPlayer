import 'dart:async';

import '../models/app_settings.dart';
import '../models/source_probe_result.dart';
import 'cookie_store.dart';
import 'platform_actions_service.dart';
import 'resolvers/bilibili_live_resolver.dart';
import 'resolvers/bilibili_resolver.dart';
import 'resolvers/cobalt_api_resolver.dart';
import 'resolvers/huya_live_resolver.dart';
import 'resolvers/porn91_resolver.dart';
import 'resolvers/pornhub_resolver.dart';
import 'resolvers/twitter_resolver.dart';
import 'resolvers/yt_dlp_resolver.dart';
import 'source_probe_discovery.dart';
import 'web_video_resolver.dart';

typedef ResolverProbeFn = Future<ResolvedMedia> Function(
  SourceProbeId id, String url, AppSettings settings, CookieStore cookies,
);

/// 全端视频源真实健康探测服务：动态在架发现 + 并发限流(3) + 独立超时 + 五态分类。
class SourceHealthService {
  SourceHealthService({
    SourceProbeDiscovery? discovery,
    this.resolveOverride,
    this.cobaltTestOverride,
    this.ytDlpDetectOverride,
    this.isDesktopOverride,
    DateTime Function()? clock,
    this.itemTimeout = const Duration(seconds: 15),
  })  : _discovery = discovery ?? const SourceProbeDiscovery(),
        _clock = clock ?? DateTime.now;

  final SourceProbeDiscovery _discovery;
  final ResolverProbeFn? resolveOverride;
  final Future<({bool ok, String message})> Function(String, String?)?
      cobaltTestOverride;
  final Future<String?> Function({String? customPath})? ytDlpDetectOverride;
  final bool Function()? isDesktopOverride;
  final DateTime Function() _clock;
  final Duration itemTimeout;

  bool get _isDesktop =>
      isDesktopOverride?.call() ?? PlatformActionsService.isDesktop;

  /// 按有限并发（默认 3 路）探测全部可测源，每完成一项立即流式回调 [onUpdate]
  Future<void> probeAll(
    AppSettings settings, {
    required void Function(SourceProbeResult result) onUpdate,
    bool Function()? isCancelled,
    int maxConcurrency = 3,
    List<SourceProbeId> targets = SourceProbeId.values,
  }) async {
    final queue = List<SourceProbeId>.from(targets);
    final workers = maxConcurrency.clamp(1, queue.isEmpty ? 1 : queue.length);
    Future<void> runWorker() async {
      while (queue.isNotEmpty) {
        if (isCancelled?.call() == true) return;
        final result = await probeOne(queue.removeAt(0), settings);
        if (isCancelled?.call() == true) return;
        onUpdate(result);
      }
    }
    await Future.wait([for (var i = 0; i < workers; i++) runWorker()]);
  }

  /// 探测单个视频源
  Future<SourceProbeResult> probeOne(SourceProbeId id, AppSettings settings) async {
    final sw = Stopwatch()..start();
    final cookies = CookieStore.fromSettings(settings);
    try {
      final res =
          await _dispatchProbe(id, settings, cookies, sw).timeout(itemTimeout);
      sw.stop();
      return res.copyWith(
        latencyMs: res.latencyMs ?? sw.elapsedMilliseconds,
        checkedAt: _clock(),
      );
    } on TimeoutException {
      sw.stop();
      return SourceProbeResult(
        id: id,
        status: SourceProbeStatus.failed,
        badgeText: '超时',
        summary: '连接超时（>${itemTimeout.inSeconds}s），请检查网络或代理设置',
        detail: '探测 ${id.label} 超过 ${itemTimeout.inSeconds} 秒未响应。',
        hint: '若目标站点需代理，请开启「自动跟随系统代理」或配置本地 HTTP 代理。',
        latencyMs: sw.elapsedMilliseconds,
        checkedAt: _clock(),
      );
    } catch (e) {
      sw.stop();
      return SourceProbeResult.fromError(
        id: id, error: e, hasSiteCookie: _hasSiteCookie(id, cookies),
        elapsedMs: sw.elapsedMilliseconds, checkedAt: _clock(),
      );
    }
  }

  bool _hasSiteCookie(SourceProbeId id, CookieStore cookies) => switch (id) {
        SourceProbeId.porn91 => cookies.hasCookiesFor('91porn.com'),
        SourceProbeId.pornhub => cookies.hasCookiesFor('pornhub.com'),
        SourceProbeId.bilibiliVideo => cookies.hasCookiesFor('bilibili.com'),
        _ => false,
      };

  Future<SourceProbeResult> _dispatchProbe(
    SourceProbeId id, AppSettings s, CookieStore c, Stopwatch sw,
  ) =>
      switch (id) {
        SourceProbeId.cobalt => _probeCobalt(s, sw),
        SourceProbeId.ytDlp => _probeYtDlp(s, sw),
        SourceProbeId.youtube => _probeYouTube(s, c, sw),
        SourceProbeId.bilibiliVideo => _probeCandidates(
            id, s, c, sw, _discovery.discoverBilibiliVideos,
            (m) => '${c.hasCookiesFor('bilibili.com') ? '已登录态 · ' : ''}实测可播：${m.title}',
          ),
        SourceProbeId.bilibiliLive => _probeCandidates(
            id, s, c, sw, _discovery.discoverBilibiliLiveRooms,
            (m) => '实时在播流可用：${m.title}',
          ),
        SourceProbeId.huyaLive => _probeCandidates(
            id, s, c, sw, _discovery.discoverHuyaLiveRooms,
            (m) => '实时在播流可用：${m.title}',
          ),
        SourceProbeId.twitter => _probeCandidates(
            id, s, c, sw, () async => SourceProbeDiscovery.twitterEvergreenUrls,
            (m) => '实测解析成功：${m.title}',
          ),
        SourceProbeId.pornhub => _probeCandidates(
            id, s, c, sw,
            () => _discovery.discoverPornhubVideos(
              proxy: s.networkProxy,
              followSystemProxy: s.followSystemProxy,
              cookies: c,
            ),
            (m) => '动态首页实测可播：${m.title}',
          ),
        SourceProbeId.porn91 => _probeCandidates(
            id, s, c, sw,
            () => _discovery.discoverPorn91Videos(
              proxy: s.networkProxy,
              followSystemProxy: s.followSystemProxy,
              cookies: c,
            ),
            (m) => '动态首页实测可播：${m.title}',
          ),
      };

  Future<SourceProbeResult> _probeCandidates(
    SourceProbeId id, AppSettings s, CookieStore c, Stopwatch sw,
    Future<List<String>> Function() loader,
    String Function(ResolvedMedia) okSummary,
  ) async {
    final candidates = await loader();
    if (candidates.isEmpty) {
      throw const FormatException('未能从平台公开列表发现可用测试样例');
    }
    Object? lastError;
    for (final url in candidates) {
      try {
        final media = await _resolveUrl(id, url, s, c);
        return SourceProbeResult(
          id: id,
          status: SourceProbeStatus.ok,
          badgeText: '可用',
          summary: okSummary(media),
          detail: '流地址解析成功（${media.isLive ? '直播流' : '点播流'}）\n测试目标：$url',
          resolvedTarget: url,
          latencyMs: sw.elapsedMilliseconds,
          checkedAt: _clock(),
        );
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? const FormatException('候选样例均解析失败');
  }

  Future<SourceProbeResult> _probeYouTube(
    AppSettings s, CookieStore c, Stopwatch sw,
  ) async {
    try {
      return await _probeCandidates(
        SourceProbeId.youtube, s, c, sw,
        () async => SourceProbeDiscovery.youtubeEvergreenUrls,
        (m) => '实测可播：${m.title}',
      );
    } catch (e) {
      if (await _discovery.isYouTubeReachable()) {
        return SourceProbeResult(
          id: SourceProbeId.youtube,
          status: SourceProbeStatus.needsAttention,
          badgeText: '需换节点',
          summary: 'YouTube 网络可达，但当前出口 IP 触发防机器人验证',
          detail: '$e',
          hint: '建议切换代理节点，或配置 Cobalt 网关 / 桌面端 yt-dlp + YouTube Cookie。',
          latencyMs: sw.elapsedMilliseconds,
          checkedAt: _clock(),
        );
      }
      rethrow;
    }
  }

  Future<SourceProbeResult> _probeCobalt(AppSettings s, Stopwatch sw) async {
    final url = s.cobaltApiUrl?.trim() ?? '';
    if (url.isEmpty) {
      return SourceProbeResult(
        id: SourceProbeId.cobalt, status: SourceProbeStatus.needsAttention,
        badgeText: '未配置', summary: '未配置 Cobalt 网关地址（填写后全端可用）',
        hint: '可在上方「开源视频源解析引擎 → Cobalt 远程解析网关」中配置。',
        latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
      );
    }
    final tester = cobaltTestOverride ??
        (u, k) => CobaltApiResolver.testConnection(apiUrl: u, apiKey: k);
    final res = await tester(url, s.cobaltApiKey);
    return SourceProbeResult(
      id: SourceProbeId.cobalt,
      status: res.ok ? SourceProbeStatus.ok : SourceProbeStatus.failed,
      badgeText: res.ok ? '在线' : '离线', summary: res.message,
      detail: '网关地址：$url\n响应：${res.message}',
      hint: res.ok ? null : '请确认局域网/远程 Cobalt 服务已启动且 Api-Key 正确。',
      resolvedTarget: url, latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
    );
  }

  Future<SourceProbeResult> _probeYtDlp(AppSettings s, Stopwatch sw) async {
    if (!_isDesktop || !s.enableYtDlp) {
      return SourceProbeResult(
        id: SourceProbeId.ytDlp, status: SourceProbeStatus.skipped,
        badgeText: !_isDesktop ? '仅桌面' : '已关闭',
        summary: !_isDesktop ? '手机端不支持本地 yt-dlp，请使用内置解析器或 Cobalt' : '已在设置中关闭本机 yt-dlp 兜底',
        latencyMs: 0, checkedAt: _clock(),
      );
    }
    final ver = await (ytDlpDetectOverride ?? YtDlpResolver.detectVersion)(customPath: s.ytDlpPath);
    return ver == null
        ? SourceProbeResult(
            id: SourceProbeId.ytDlp, status: SourceProbeStatus.needsAttention,
            badgeText: '未安装', summary: '未检测到本机 yt-dlp，安装后可解锁上千个站点兜底',
            hint: 'Windows 可执行 winget install yt-dlp 后重新检测，或在上方指定自定义路径。',
            latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
          )
        : SourceProbeResult(
            id: SourceProbeId.ytDlp, status: SourceProbeStatus.ok,
            badgeText: '已就绪', summary: '版本 $ver · 覆盖斗鱼 / Twitch / 抖音 / 小红书等上千站',
            detail: '检测到本机可执行 yt-dlp，版本：$ver',
            latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
          );
  }

  Future<ResolvedMedia> _resolveUrl(
    SourceProbeId id, String url, AppSettings s, CookieStore c,
  ) {
    if (resolveOverride != null) return resolveOverride!(id, url, s, c);
    if (id == SourceProbeId.youtube) {
      // YouTube 与真实播放保持一致：按当前配置走 内置 ↔ 桌面 yt-dlp ↔ Cobalt 降级链
      return WebVideoResolver.fromConfig(
        enableYtDlp: s.enableYtDlp && _isDesktop,
        ytDlpPath: s.ytDlpPath,
        cobaltApiUrl: s.cobaltApiUrl,
        cobaltApiKey: s.cobaltApiKey,
        videoQuality: s.videoQuality,
        preferOpenSourceResolvers: s.preferOpenSourceResolvers,
        proxy: s.networkProxy,
        followSystemProxy: s.followSystemProxy,
        ytDlpCookies: s.ytDlpCookies,
        cookies: c,
      ).resolve(url);
    }
    final VideoSourceResolver resolver = switch (id) {
      SourceProbeId.bilibiliVideo =>
        BilibiliResolver(cookies: c, videoQuality: s.videoQuality),
      SourceProbeId.bilibiliLive => const BilibiliLiveResolver(),
      SourceProbeId.huyaLive => const HuyaLiveResolver(),
      SourceProbeId.twitter => const TwitterResolver(),
      SourceProbeId.pornhub => PornhubResolver(
          proxy: s.networkProxy,
          followSystemProxy: s.followSystemProxy,
          cookies: c,
          videoQuality: s.videoQuality,
        ),
      SourceProbeId.porn91 => Porn91Resolver(
          proxy: s.networkProxy,
          followSystemProxy: s.followSystemProxy,
          cookies: c,
        ),
      SourceProbeId.youtube || SourceProbeId.cobalt || SourceProbeId.ytDlp =>
        throw StateError('非直调项'),
    };
    return resolver.resolve(url);
  }
}
