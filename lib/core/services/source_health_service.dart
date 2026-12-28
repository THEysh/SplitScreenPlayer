import 'dart:async';

import '../models/app_settings.dart';
import '../models/source_probe_result.dart';
import 'cookie_store.dart';
import 'platform_actions_service.dart';
import 'resolvers/bilibili_live_resolver.dart';
import 'resolvers/bilibili_resolver.dart';
import 'resolvers/cobalt_api_resolver.dart';
import 'resolvers/douyin_live_resolver.dart';
import 'resolvers/douyu_live_resolver.dart';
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
    this.itemTimeout = const Duration(seconds: 22),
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
    void Function(SourceProbeId id, String url)? onTargetDiscovered,
    bool Function()? isCancelled,
    int maxConcurrency = 3,
    List<SourceProbeId> targets = SourceProbeId.values,
  }) async {
    final queue = List<SourceProbeId>.from(targets);
    final workers = maxConcurrency.clamp(1, queue.isEmpty ? 1 : queue.length);
    Future<void> runWorker() async {
      while (queue.isNotEmpty) {
        if (isCancelled?.call() == true) return;
        final id = queue.removeAt(0);
        final result = await probeOne(
          id,
          settings,
          onTargetDiscovered: onTargetDiscovered == null
              ? null
              : (url) {
                  if (isCancelled?.call() == true) return;
                  onTargetDiscovered(id, url);
                },
        );
        if (isCancelled?.call() == true) return;
        onUpdate(result);
      }
    }
    await Future.wait([for (var i = 0; i < workers; i++) runWorker()]);
  }

  /// 探测单个视频源
  Future<SourceProbeResult> probeOne(
    SourceProbeId id,
    AppSettings settings, {
    void Function(String url)? onTargetDiscovered,
  }) async {
    final sw = Stopwatch()..start();
    final cookies = CookieStore.fromSettings(settings);
    String? lastTarget;
    void recordTarget(String url) {
      lastTarget = url;
      onTargetDiscovered?.call(url);
    }

    try {
      final res = await _dispatchProbe(id, settings, cookies, sw, recordTarget)
          .timeout(itemTimeout);
      sw.stop();
      return res.copyWith(
        resolvedTarget: res.resolvedTarget ?? lastTarget,
        latencyMs: res.latencyMs ?? sw.elapsedMilliseconds,
        checkedAt: _clock(),
      );
    } on TimeoutException {
      sw.stop();
      return SourceProbeResult(
        id: id, status: SourceProbeStatus.failed, badgeText: '超时',
        summary: '连接超时（>${itemTimeout.inSeconds}s），请检查网络或代理设置',
        detail: '探测 ${id.label} 超过 ${itemTimeout.inSeconds} 秒未响应。'
            '${lastTarget != null ? '\n测试目标：$lastTarget' : ''}',
        hint: '若目标站点需代理，请开启「自动跟随系统代理」或配置本地 HTTP 代理。',
        resolvedTarget: lastTarget,
        latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
      );
    } catch (e) {
      sw.stop();
      return SourceProbeResult.fromError(
        id: id, error: e, hasSiteCookie: _hasSiteCookie(id, cookies),
        elapsedMs: sw.elapsedMilliseconds, checkedAt: _clock(),
      ).copyWith(resolvedTarget: lastTarget);
    }
  }

  bool _hasSiteCookie(SourceProbeId id, CookieStore c) => switch (id) {
        SourceProbeId.porn91 => c.hasCookiesFor('91porn.com'),
        SourceProbeId.pornhub => c.hasCookiesFor('pornhub.com'),
        SourceProbeId.bilibiliVideo => c.hasCookiesFor('bilibili.com'),
        _ => false,
      };

  Future<SourceProbeResult> _dispatchProbe(
    SourceProbeId id, AppSettings s, CookieStore c, Stopwatch sw,
    void Function(String url) onTarget,
  ) =>
      switch (id) {
        SourceProbeId.cobalt => _probeCobalt(s, sw, onTarget),
        SourceProbeId.ytDlp => _probeYtDlp(s, sw),
        SourceProbeId.youtube => _probeYouTube(s, c, sw, onTarget),
        SourceProbeId.tiktok => _probeTikTok(s, c, sw, onTarget),
        SourceProbeId.douyin => _probeDouyin(c, sw, onTarget),
        SourceProbeId.porn91 => _probePorn91(s, c, sw, onTarget),
        SourceProbeId.bilibiliVideo => _probeCandidates(
            id, s, c, sw, onTarget, _discovery.discoverBilibiliVideos,
            (m) => '${c.hasCookiesFor('bilibili.com') ? '已登录态 · ' : ''}实测可播：${m.title}',
          ),
        SourceProbeId.bilibiliLive => _probeCandidates(id, s, c, sw, onTarget, _discovery.discoverBilibiliLiveRooms, (m) => '实时在播流可用：${m.title}'),
        SourceProbeId.huyaLive => _probeCandidates(id, s, c, sw, onTarget, _discovery.discoverHuyaLiveRooms, (m) => '实时在播流可用：${m.title}'),
        SourceProbeId.douyuLive => _probeCandidates(id, s, c, sw, onTarget, _discovery.discoverDouyuLiveRooms, (m) => '实时在播流可用：${m.title}'),
        SourceProbeId.douyinLive => _probeCandidates(id, s, c, sw, onTarget, _discovery.discoverDouyinLiveRooms, (m) => '实时在播流可用：${m.title}'),
        SourceProbeId.twitter => _probeCandidates(id, s, c, sw, onTarget, () async => SourceProbeDiscovery.twitterEvergreenUrls, (m) => '实测解析成功：${m.title}'),
        SourceProbeId.pornhub => _probeCandidates(
            id, s, c, sw, onTarget,
            () => _discovery.discoverPornhubVideos(
              proxy: s.networkProxy, followSystemProxy: s.followSystemProxy, cookies: c,
            ),
            (m) => '动态首页实测可播：${m.title}',
          ),
      };

  Future<SourceProbeResult> _probeCandidates(
    SourceProbeId id, AppSettings s, CookieStore c, Stopwatch sw,
    void Function(String url) onTarget,
    Future<List<String>> Function() loader,
    String Function(ResolvedMedia) okSummary,
  ) async {
    final candidates = await loader();
    if (candidates.isEmpty) throw const FormatException('未能从平台公开列表发现可用测试样例');
    Object? lastError;
    for (final url in candidates) {
      onTarget(url);
      try {
        final media = await _resolveUrl(id, url, s, c);
        if (resolveOverride == null) {
          await _discovery.verifyStreamReadable(
            media,
            proxy: s.networkProxy,
            followSystemProxy: s.followSystemProxy,
          );
        }
        return SourceProbeResult(
          id: id, status: SourceProbeStatus.ok, badgeText: '可用',
          summary: okSummary(media),
          detail: '流地址解析且拉流验证成功（${media.isLive ? '直播流' : '点播流'}）\n测试目标：$url',
          resolvedTarget: url, latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
        );
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? const FormatException('候选样例均解析失败');
  }

  Future<SourceProbeResult> _probePorn91(
    AppSettings s, CookieStore c, Stopwatch sw, void Function(String) onTarget,
  ) async {
    final hasCookie = c.hasCookiesFor('91porn.com');
    Future<List<String>> load(bool classic) => _discovery.discoverPorn91Videos(
          proxy: s.networkProxy, followSystemProxy: s.followSystemProxy,
          cookies: c, preferClassic: classic,
        );
    try {
      return await _probeCandidates(
        SourceProbeId.porn91, s, c, sw, onTarget, () => load(!hasCookie),
        (m) => hasCookie ? '已登录态 · 实测可播：${m.title}' : '游客可播老视频（近期新视频需配 Cookie）',
      );
    } catch (e) {
      if (!hasCookie) rethrow;
      final classic = await _probeCandidates(SourceProbeId.porn91, s, c, sw, onTarget, () => load(true), (_) => '');
      return classic.copyWith(
        status: SourceProbeStatus.needsAttention, badgeText: 'Cookie 失效',
        summary: '仅老视频可播，近期新视频被拦截（请更新 91porn Cookie）',
        detail: '$e', hint: '在「登录凭证 → 91porn」粘贴最新 Cookie 后重测。',
      );
    }
  }

  Future<SourceProbeResult> _probeYouTube(
    AppSettings s, CookieStore c, Stopwatch sw, void Function(String) onTarget,
  ) async {
    try {
      return await _probeCandidates(
        SourceProbeId.youtube, s, c, sw, onTarget,
        () async => SourceProbeDiscovery.youtubeEvergreenUrls, (m) => '实测可播：${m.title}',
      );
    } catch (e) {
      if (!await _discovery.isYouTubeReachable()) rethrow;
      return SourceProbeResult(
        id: SourceProbeId.youtube, status: SourceProbeStatus.needsAttention,
        badgeText: '需换节点', summary: 'YouTube 网络可达，但当前出口 IP 触发防机器人验证',
        detail: '$e', hint: '建议配置 Cobalt 网关、切换代理节点或配置 YouTube Cookie。',
        latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
      );
    }
  }

  Future<SourceProbeResult> _probeTikTok(
    AppSettings s, CookieStore c, Stopwatch sw, void Function(String) onTarget,
  ) async {
    final hasEngine = (_isDesktop && s.enableYtDlp) || (s.cobaltApiUrl?.trim().isNotEmpty ?? false);
    if (!hasEngine && resolveOverride == null) {
      return SourceProbeResult(
        id: SourceProbeId.tiktok, status: SourceProbeStatus.needsAttention,
        badgeText: '需配置引擎', summary: '移动端需配置 Cobalt 网关，桌面端需启用本机 yt-dlp',
        hint: '在上方配置 Cobalt 远程解析网关（移动端）或启用本机 yt-dlp（桌面端）后重测。',
        latencyMs: 0, checkedAt: _clock(),
      );
    }
    return _probeCandidates(
      SourceProbeId.tiktok, s, c, sw, onTarget,
      () async => SourceProbeDiscovery.tiktokEvergreenUrls, (m) => '实测可播：${m.title}',
    );
  }

  Future<SourceProbeResult> _probeDouyin(
    CookieStore c, Stopwatch sw, void Function(String) onTarget,
  ) async {
    const target = 'https://www.iesdouyin.com/';
    onTarget(target);
    final ok = await _discovery.isDouyinShareReachable(cookies: c);
    return SourceProbeResult(
      id: SourceProbeId.douyin,
      status: ok ? SourceProbeStatus.ok : SourceProbeStatus.failed,
      badgeText: ok ? '可用' : '网络受限',
      summary: ok ? '本机直连抖音分享页正常（支持直接复制抖音分享口令入窗）' : '无法直连抖音分享网关（请检查大陆网络环境）',
      detail: ok ? '已直连验证 iesdouyin.com 移动分享网关（不经过远程海外服务器）' : null,
      hint: ok ? null : '抖音建议由手机/电脑大陆本机网络直连，桌面端也可搭配 yt-dlp + 抖音 Cookie。',
      resolvedTarget: target,
      latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
    );
  }

  Future<SourceProbeResult> _probeCobalt(
    AppSettings s, Stopwatch sw, void Function(String) onTarget,
  ) async {
    final url = s.cobaltApiUrl?.trim() ?? '';
    if (url.isEmpty) {
      return SourceProbeResult(
        id: SourceProbeId.cobalt, status: SourceProbeStatus.needsAttention,
        badgeText: '未配置', summary: '未配置 Cobalt 网关地址（填写后全端可用）',
        hint: '可在上方「开源视频源解析引擎 → Cobalt 远程解析网关」中配置。',
        latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
      );
    }
    onTarget(url);
    final res = await (cobaltTestOverride ??
        (u, k) => CobaltApiResolver.testConnection(apiUrl: u, apiKey: k))(url, s.cobaltApiKey);
    return SourceProbeResult(
      id: SourceProbeId.cobalt,
      status: res.ok ? SourceProbeStatus.ok : SourceProbeStatus.failed,
      badgeText: res.ok ? '在线' : '离线', summary: res.message,
      detail: '网关地址：$url\n响应：${res.message}',
      hint: res.ok ? null : '请确认远程 Cobalt 服务已启动且 Api-Key 正确。',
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
    return SourceProbeResult(
      id: SourceProbeId.ytDlp,
      status: ver == null ? SourceProbeStatus.needsAttention : SourceProbeStatus.ok,
      badgeText: ver == null ? '未安装' : '已就绪',
      summary: ver == null ? '未检测到本机 yt-dlp' : '版本 $ver',
      detail: ver == null ? null : '检测到本机可执行 yt-dlp，版本：$ver',
      hint: ver == null ? 'Windows 可执行 winget install yt-dlp 后重新检测，或在上方指定自定义路径。' : null,
      latencyMs: sw.elapsedMilliseconds, checkedAt: _clock(),
    );
  }

  Future<ResolvedMedia> _resolveUrl(
    SourceProbeId id, String url, AppSettings s, CookieStore c,
  ) {
    if (resolveOverride != null) return resolveOverride!(id, url, s, c);
    if (id == SourceProbeId.youtube || id == SourceProbeId.tiktok) {
      return WebVideoResolver.fromConfig(
        enableYtDlp: s.enableYtDlp && _isDesktop,
        ytDlpPath: s.ytDlpPath, cobaltApiUrl: s.cobaltApiUrl, cobaltApiKey: s.cobaltApiKey,
        videoQuality: s.videoQuality, preferOpenSourceResolvers: s.preferOpenSourceResolvers,
        proxy: s.networkProxy, followSystemProxy: s.followSystemProxy,
        ytDlpCookies: s.ytDlpCookies, cookieFilePath: s.cookieFilePath, cookies: c,
      ).resolve(url);
    }
    final VideoSourceResolver resolver = switch (id) {
      SourceProbeId.bilibiliVideo => BilibiliResolver(cookies: c, videoQuality: s.videoQuality),
      SourceProbeId.bilibiliLive => BilibiliLiveResolver(cookies: c),
      SourceProbeId.huyaLive => HuyaLiveResolver(cookies: c),
      SourceProbeId.douyuLive => DouyuLiveResolver(cookies: c, videoQuality: s.videoQuality),
      SourceProbeId.douyinLive => DouyinLiveResolver(cookies: c, videoQuality: s.videoQuality),
      SourceProbeId.twitter => const TwitterResolver(),
      SourceProbeId.pornhub => PornhubResolver(
          proxy: s.networkProxy, followSystemProxy: s.followSystemProxy,
          cookies: c, videoQuality: s.videoQuality,
        ),
      SourceProbeId.porn91 => Porn91Resolver(proxy: s.networkProxy, followSystemProxy: s.followSystemProxy, cookies: c),
      _ => throw StateError('非直调项：$id'),
    };
    return resolver.resolve(url);
  }
}
