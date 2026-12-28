import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_screen_player/app.dart';
import 'package:split_screen_player/core/models/app_settings.dart';
import 'package:split_screen_player/core/models/download_task.dart';
import 'package:split_screen_player/core/models/grid_cell_spec.dart';
import 'package:split_screen_player/core/models/iptv_channel.dart';
import 'package:split_screen_player/core/models/layout_state.dart';
import 'package:split_screen_player/core/models/media_item.dart';
import 'package:split_screen_player/core/models/slot_state.dart';
import 'package:split_screen_player/core/models/video_quality.dart';
import 'package:split_screen_player/core/services/download_service.dart';
import 'package:split_screen_player/core/services/cookie_store.dart';
import 'package:split_screen_player/core/services/cookie_transfer.dart';
import 'package:split_screen_player/core/services/m3u_parser.dart';
import 'package:split_screen_player/core/services/platform_actions_service.dart';
import 'package:split_screen_player/core/services/resolvers/bilibili_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/bilibili_live_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/cobalt_api_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/huya_live_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/porn91_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/pornhub_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/video_source_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/youtube_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/yt_dlp_resolver.dart';
import 'package:split_screen_player/core/services/storage_service.dart';
import 'package:split_screen_player/core/services/system_proxy_service.dart';
import 'package:split_screen_player/core/services/web_video_resolver.dart';
import 'package:split_screen_player/core/utils/time_formatter.dart';
import 'package:split_screen_player/core/utils/video_url_detector.dart';
import 'package:split_screen_player/features/settings/cookie_settings_section.dart';
import 'package:split_screen_player/features/settings/pasted_cookie_dialog.dart';
import 'package:split_screen_player/features/settings/supported_sources_card.dart';
import 'package:split_screen_player/providers/layout_provider.dart';
import 'package:split_screen_player/providers/slot_providers.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('formatDuration', () {
    test('formats minutes and seconds', () {
      expect(formatDuration(Duration.zero), '00:00');
      expect(formatDuration(const Duration(seconds: 65)), '01:05');
    });

    test('formats hours when >= 1 hour', () {
      expect(
        formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '01:02:03',
      );
    });
  });

  group('extractVideoUrlFromText', () {
    test('detects Jellyfin/FindHelper MKV stream URL even with quotes', () {
      const raw =
          '“http://192.168.1.178:44881/api/jf/stream/945cff7425bd688cfa11e92bd8a97f1b/video.mkv?pt=30e03561a9847c152c768472eecbd451\n”';
      expect(
        extractVideoUrlFromText(raw),
        'http://192.168.1.178:44881/api/jf/stream/945cff7425bd688cfa11e92bd8a97f1b/video.mkv?pt=30e03561a9847c152c768472eecbd451',
      );
    });

    test('detects Bilibili and Twitter/X web URLs and summarizes cleanly', () {
      const bili = 'https://www.bilibili.com/video/BV1GJ411x7h7?p=1';
      const xUrl = 'https://x.com/NASA/status/1777406782716457219?s=20';
      expect(extractVideoUrlFromText('快看 $bili'), bili);
      expect(extractVideoUrlFromText(xUrl), xUrl);
      expect(summarizeVideoUrl(bili), 'B站 · BV1GJ411x7h7');
      expect(summarizeVideoUrl(xUrl), 'X/Twitter · #1777406782716457219');
    });

    test('ignores plain non-video URLs', () {
      expect(extractVideoUrlFromText('https://github.com/THEysh'), isNull);
      expect(extractVideoUrlFromText('just some random text'), isNull);
    });
  });

  group('DownloadTask & DownloadService helpers', () {
    test('sanitizes filenames, infers extensions, and formats byte sizes', () {
      expect(
        DownloadService.sanitizeFileName('【官方】: Test / Video?*<>|'),
        '【官方】_ Test _ Video_',
      );
      expect(
        DownloadService.inferExtension('https://a.com/v/video.mkv?pt=1', null),
        '.mkv',
      );
      expect(
        DownloadService.inferExtension('https://a.com/stream', 'video/mp4'),
        '.mp4',
      );
      expect(DownloadTask.formatBytes(1536), '1.5 KB');
      expect(DownloadTask.formatBytes(10 * 1024 * 1024), '10.0 MB');
      expect(
        DownloadService.resolveDownloadDirectory(
          customPath: r'D:\MyVideos',
        ).path,
        r'D:\MyVideos',
      );
    });
  });

  testWidgets('Downloads sheet opens cleanly from top toolbar', (tester) async {
    tester.view.physicalSize = const Size(1280, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const ProviderScope(child: SplitScreenPlayerApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('下载管理'));
    await tester.pumpAndSettle();
    expect(find.text('下载管理 (0)'), findsOneWidget);
    expect(find.textContaining('保存目录：'), findsOneWidget);
  });

  group('WebVideoResolver plugin registry & fallback chain', () {
    test('yt-dlp args include proxy / cookies and Referer fallback works', () {
      const page = 'https://cn.pornhub.com/view_video.php?viewkey=abc123';
      final args = YtDlpResolver.buildArguments(
        page,
        proxy: 'http://127.0.0.1:7890',
        cookies: 'firefox',
      );
      expect(args.last, page);
      expect(args, containsAllInOrder(['--proxy', 'http://127.0.0.1:7890']));
      expect(args, containsAllInOrder(['--cookies-from-browser', 'firefox']));
      expect(args, contains('--flat-playlist'));
      expect(args, contains(YtDlpResolver.preferredFormatSelector));
      // 直连 HTTP 渐进 MP4（vcodec/acodec 可能为 null）必须排在 HLS 之前
      expect(
        YtDlpResolver.preferredFormatSelector.indexOf(
          'best[protocol^=http][ext=mp4][vcodec=none][acodec=none]',
        ),
        0,
      );

      final fileArgs = YtDlpResolver.buildArguments(
        page,
        cookies: r'D:\cookies.txt',
      );
      expect(fileArgs, containsAllInOrder(['--cookies', r'D:\cookies.txt']));
      expect(fileArgs, isNot(contains('--proxy')));

      final parsed = YtDlpResolver.parseInfoJson(
        {
          'title': '91 video',
          'url': 'https://cdn.example/v.mp4',
          'http_headers': {'User-Agent': 'UA'},
        },
        fallbackTitle: 'fallback',
        sourceUrl: 'https://www.91porn.com/view_video.php?viewkey=k1',
      );
      expect(
        parsed.httpHeaders['Referer'],
        'https://www.91porn.com/view_video.php?viewkey=k1',
      );
      expect(parsed.httpHeaders['User-Agent'], 'UA');

      final keep = YtDlpResolver.withRefererFallback(
        {'referer': 'https://a.com/'},
        'https://b.com/x',
      );
      expect(keep, {'referer': 'https://a.com/'});

      expect(
        () => YtDlpResolver.parseInfoJson(
          {'_type': 'playlist', 'entries': []},
          fallbackTitle: 'x',
        ),
        throwsFormatException,
      );
      expect(
        YtDlpResolver.describeError(
          'ERROR: Unsupported URL: https://www.91porn.com/',
        ),
        contains('具体视频播放页'),
      );
    });

    test('normalizes proxy input and detects mpv-compatible proxies', () {
      expect(
        ResolverHttpHelper.normalizeProxy('127.0.0.1:7890'),
        'http://127.0.0.1:7890',
      );
      expect(
        ResolverHttpHelper.normalizeProxy('socks5://127.0.0.1:1080/'),
        'socks5://127.0.0.1:1080',
      );
      expect(ResolverHttpHelper.normalizeProxy('ftp://x:1'), isNull);
      expect(ResolverHttpHelper.normalizeProxy('  '), isNull);
      expect(ResolverHttpHelper.isHttpProxy('http://127.0.0.1:7890'), isTrue);
      expect(ResolverHttpHelper.isHttpProxy('socks5://127.0.0.1:1080'), isFalse);

      final restored = AppSettings.fromJson(
        const AppSettings(
          networkProxy: 'http://127.0.0.1:7890',
          ytDlpCookies: 'firefox',
        ).toJson(),
      );
      expect(restored.networkProxy, 'http://127.0.0.1:7890');
      expect(restored.ytDlpCookies, 'firefox');
      expect(
        restored.copyWith(clearNetworkProxy: true).networkProxy,
        isNull,
      );
    });

    test('parses Windows / macOS / env system proxy settings', () {
      const winReg = '''
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ       http=127.0.0.1:7890;https=127.0.0.1:7890;socks=127.0.0.1:1080
''';
      expect(
        SystemProxyService.parseWindowsRegQuery(winReg),
        'http://127.0.0.1:7890',
      );
      expect(
        SystemProxyService.parseWindowsRegQuery(
          '    ProxyEnable    REG_DWORD    0x0\n    ProxyServer    REG_SZ    127.0.0.1:7890',
        ),
        isNull,
      );
      expect(
        SystemProxyService.parseWindowsProxyServer('127.0.0.1:7890'),
        'http://127.0.0.1:7890',
      );
      expect(
        SystemProxyService.parseWindowsProxyServer('socks=127.0.0.1:1080'),
        'socks5://127.0.0.1:1080',
      );
      const macOutput = '''
<dictionary> {
  HTTPEnable : 1
  HTTPPort : 7890
  HTTPProxy : 127.0.0.1
  SOCKSEnable : 1
  SOCKSPort : 1080
  SOCKSProxy : 127.0.0.1
}''';
      expect(SystemProxyService.parseMacScutil(macOutput), 'http://127.0.0.1:7890');
      expect(
        SystemProxyService.fromEnvironment(const {'all_proxy': 'socks5://127.0.0.1:1080'}),
        'socks5://127.0.0.1:1080',
      );
      expect(SystemProxyService.fromEnvironment(const {}), isNull);
    });

    test('clipboard detects Pornhub / 91porn video pages', () {
      const ph = 'https://cn.pornhub.com/view_video.php?viewkey=abc123';
      const p91 = 'https://www.91porn.com/view_video.php?viewkey=k1';
      expect(extractVideoUrlFromText('看 $ph'), ph);
      expect(extractVideoUrlFromText(p91), p91);
    });
    test('delegates to custom registered VideoSourceResolver', () async {
      final registry = WebVideoResolver(
        resolvers: [const _MockCustomResolver()],
      );
      expect(registry.canResolve('https://custom.example/watch/42'), isTrue);
      expect(registry.summarize('https://custom.example/watch/42'), 'Custom #42');
      final resolved = await registry.resolve('https://custom.example/watch/42');
      expect(resolved.url, 'https://cdn.example/42.mp4');
      expect(resolved.httpHeaders['X-Test'], '1');
    });

    test('automatically falls back to open-source engine when primary fails', () async {
      final chain = WebVideoResolver(
        resolvers: const [_FailingMockResolver()],
        fallbackResolvers: const [_MockCustomResolver()],
      );
      final resolved = await chain.resolve('https://custom.example/watch/99');
      expect(resolved.url, 'https://cdn.example/99.mp4');

      final preferFallbackChain = WebVideoResolver(
        resolvers: const [_FailingMockResolver()],
        fallbackResolvers: const [_MockCustomResolver()],
        preferFallback: true,
      );
      final resolved2 = await preferFallbackChain.resolve(
        'https://custom.example/watch/100',
      );
      expect(resolved2.url, 'https://cdn.example/100.mp4');
    });

    test('recognizes Bilibili Live, YouTube, and parses yt-dlp / Cobalt JSON', () {
      const biliLive = BilibiliLiveResolver();
      expect(biliLive.canResolve('https://live.bilibili.com/21452505'), isTrue);
      expect(biliLive.summarize('https://live.bilibili.com/21452505'), 'B站直播 · #21452505');

      const huya = HuyaLiveResolver();
      expect(huya.canResolve('https://www.huya.com/216357'), isTrue);
      expect(huya.canResolve('https://www.huya.com/lpl'), isTrue);
      expect(huya.canResolve('https://www.huya.com/g/lol'), isFalse);
      expect(huya.summarize('https://www.huya.com/216357'), '虎牙直播 · 216357');
      final signed = HuyaLiveResolver.buildSignedAntiCode(
        streamName: 'test_stream',
        rawAntiCode:
            'wsSecret=old&wsTime=6b3340a5&fm=RFdxOEJjSjNoNkRKdDZUWV8kMF8kMV8kMl8kMw%3D%3D&ctype=tars_mp&fs=bgct&t=102',
        nowMsOverride: 1700000000000,
        uidOverride: 1460000000001,
      );
      final signedParams = Uri.splitQueryString(signed);
      expect(signedParams['wsSecret']?.length, 32);
      expect(signedParams['u'], '1460000000001');
      expect(signedParams['seqid'], '3160000000001');
      expect(signedParams['ctype'], 'tars_mp');

      const yt = YouTubeResolver();
      expect(yt.canResolve('https://www.youtube.com/watch?v=dQw4w9WgXcQ'), isTrue);
      expect(yt.canResolve('https://youtu.be/dQw4w9WgXcQ?t=10'), isTrue);
      expect(yt.summarize('https://youtu.be/dQw4w9WgXcQ'), 'YouTube · dQw4w9WgXcQ');
      expect(yt.canResolve('https://example.com/dQw4w9WgXcQ'), isFalse);

      final ytDlpParsed = YtDlpResolver.parseInfoJson(
        {
          'title': 'Live Event',
          'is_live': true,
          'url': 'https://cdn.example/live.m3u8',
          'http_headers': {'Referer': 'https://twitch.tv/'},
        },
        fallbackTitle: 'fallback',
      );
      expect(ytDlpParsed.isLive, isTrue);
      expect(ytDlpParsed.url, 'https://cdn.example/live.m3u8');
      expect(ytDlpParsed.httpHeaders['Referer'], 'https://twitch.tv/');

      final cobaltTunnel = CobaltApiResolver.parseResponse(
        {
          'status': 'tunnel',
          'url': 'https://cobalt.local/tunnel/abc',
          'filename': 'demo.mp4',
        },
        fallbackTitle: 'fallback',
      );
      expect(cobaltTunnel.url, 'https://cobalt.local/tunnel/abc');
      expect(cobaltTunnel.title, 'demo.mp4');

      final cobaltPicker = CobaltApiResolver.parseResponse(
        {
          'status': 'picker',
          'picker': [
            {'type': 'photo', 'url': 'https://a/img.jpg'},
            {'type': 'video', 'url': 'https://a/clip.mp4'},
          ],
        },
        fallbackTitle: 'Tweet Clip',
      );
      expect(cobaltPicker.url, 'https://a/clip.mp4');
    });
  });

  group('M3uParser', () {
    test('parses standard #EXTM3U with group, logo, and VLC headers', () {
      const sample = '''
#EXTM3U
#EXTINF:-1 tvg-logo="https://img/1.png" group-title="体育赛事",CCTV-5 体育
#EXTVLCOPT:http-user-agent=CustomUA/1.0
#EXTVLCOPT:http-referrer=https://tv.example/
http://stream.example/cctv5.m3u8
#EXTINF:-1 group-title="新闻",BBC World
https://stream.example/bbc.m3u8
''';
      final channels = M3uParser.parse(sample);
      expect(channels.length, 2);
      expect(channels[0].name, 'CCTV-5 体育');
      expect(channels[0].group, '体育赛事');
      expect(channels[0].logoUrl, 'https://img/1.png');
      expect(channels[0].httpHeaders['User-Agent'], 'CustomUA/1.0');
      expect(channels[0].httpHeaders['Referer'], 'https://tv.example/');
      expect(channels[1].name, 'BBC World');
      expect(channels[1].group, '新闻');
    });

    test('parses Chinese TXT genre playlist format', () {
      const sample = '''
央视频道,#genre#
CCTV-1,http://192.168.1.2/cctv1.m3u8
卫视频道,#genre#
湖南卫视,rtmp://192.168.1.2/live/hunan
''';
      final channels = M3uParser.parse(sample);
      expect(channels.length, 2);
      expect(channels[0].group, '央视频道');
      expect(channels[0].name, 'CCTV-1');
      expect(channels[1].group, '卫视频道');
      expect(channels[1].url, 'rtmp://192.168.1.2/live/hunan');
    });
  });

  testWidgets('IPTV sheet opens cleanly from top toolbar', (tester) async {
    tester.view.physicalSize = const Size(1280, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const ProviderScope(child: SplitScreenPlayerApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('IPTV / M3U 频道'));
    await tester.pumpAndSettle();
    expect(find.text('IPTV / M3U 频道 (0)'), findsOneWidget);
    expect(find.text('导入本地 M3U / TXT'), findsOneWidget);
  });

  group('calculateEffectiveVolume', () {
    test('allActive respects per-slot mute and userVolume', () {
      const slot0 = SlotState(slotId: 0, userVolume: 80, isMuted: false);
      const slot1 = SlotState(slotId: 1, userVolume: 60, isMuted: true);

      expect(
        calculateEffectiveVolume(
          slot: slot0,
          audioPolicy: AudioPolicy.allActive,
          activeSlotId: 1,
        ),
        80.0,
      );
      expect(
        calculateEffectiveVolume(
          slot: slot1,
          audioPolicy: AudioPolicy.allActive,
          activeSlotId: 1,
        ),
        0.0,
      );
    });

    test('activeOnly mutes non-active slots without altering userVolume', () {
      const slot0 = SlotState(slotId: 0, userVolume: 75, isMuted: false);
      const slot1 = SlotState(slotId: 1, userVolume: 90, isMuted: false);

      expect(
        calculateEffectiveVolume(
          slot: slot0,
          audioPolicy: AudioPolicy.activeOnly,
          activeSlotId: 0,
        ),
        75.0,
      );
      expect(
        calculateEffectiveVolume(
          slot: slot1,
          audioPolicy: AudioPolicy.activeOnly,
          activeSlotId: 0,
        ),
        0.0,
      );
    });
  });

  group('resolveNextIndexAfterCompletion', () {
    const items = [
      MediaItem(
        id: '1',
        title: 'A',
        uri: 'https://example.com/a.mp4',
        sourceType: MediaSourceType.networkUrl,
      ),
      MediaItem(
        id: '2',
        title: 'B',
        uri: 'https://example.com/b.mp4',
        sourceType: MediaSourceType.networkUrl,
      ),
    ];

    test('single repeats current index', () {
      const slot = SlotState(
        slotId: 0,
        playlist: items,
        currentIndex: 0,
        loopMode: PlaylistLoopMode.single,
      );
      expect(resolveNextIndexAfterCompletion(slot), 0);
    });

    test('sequentialLoop wraps around to index 0', () {
      const slot = SlotState(
        slotId: 0,
        playlist: items,
        currentIndex: 1,
        loopMode: PlaylistLoopMode.sequentialLoop,
      );
      expect(resolveNextIndexAfterCompletion(slot), 0);
    });

    test('none stops at end of playlist', () {
      const slotMiddle = SlotState(
        slotId: 0,
        playlist: items,
        currentIndex: 0,
        loopMode: PlaylistLoopMode.none,
      );
      const slotEnd = SlotState(
        slotId: 0,
        playlist: items,
        currentIndex: 1,
        loopMode: PlaylistLoopMode.none,
      );
      expect(resolveNextIndexAfterCompletion(slotMiddle), 1);
      expect(resolveNextIndexAfterCompletion(slotEnd), isNull);
    });
  });

  group('LayoutNotifier', () {
    test('switches layouts, swaps slots, clamps split ratios, and toggles fullscreen', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(layoutProvider.notifier);
      notifier.setLayoutType(SplitLayoutType.threeEqual);
      notifier.setActiveSlot(2);
      expect(container.read(layoutProvider).activeSlotId, 2);

      notifier.setLayoutType(SplitLayoutType.twoEqual);
      expect(container.read(layoutProvider).activeSlotId, 0);
      expect(container.read(layoutProvider).visibleSlotIds, [0, 1]);

      notifier.makeMasterSlot(2);
      expect(container.read(layoutProvider).slotOrder.first, 2);

      notifier.updatePrimaryRatio(0.95);
      expect(container.read(layoutProvider).primarySplitRatio, 0.8);
      notifier.resetSplitRatios();
      expect(container.read(layoutProvider).primarySplitRatio, 0.65);

      notifier.toggleFullscreen(1);
      expect(container.read(layoutProvider).visibleSlotIds, [1]);
      notifier.exitFullscreen();
      expect(container.read(layoutProvider).fullscreenSlotId, isNull);
    });
  });

  group('Platform-differentiated helpers', () {
    test('findSlotToPauseForConcurrencyLimit pauses oldest non-active slot', () {
      expect(
        findSlotToPauseForConcurrencyLimit(
          playingOrder: [0, 1, 2, 3],
          activeSlotId: 3,
          maxConcurrent: 4,
        ),
        isNull,
      );
      expect(
        findSlotToPauseForConcurrencyLimit(
          playingOrder: [0, 1, 2, 3, 4],
          activeSlotId: 0,
          maxConcurrent: 4,
        ),
        1,
      );
      expect(
        findSlotToPauseForConcurrencyLimit(
          playingOrder: [2, 0, 1, 3, 4],
          activeSlotId: 4,
          maxConcurrent: 4,
        ),
        2,
      );
      expect(
        findSlotToPauseForConcurrencyLimit(
          playingOrder: [0, 1, 2, 3, 4],
          activeSlotId: 0,
          maxConcurrent: 0,
        ),
        isNull,
      );
    });

    test('OrientationLockMode cycles auto -> landscape -> portrait -> auto', () {
      expect(OrientationLockMode.auto.next, OrientationLockMode.landscape);
      expect(OrientationLockMode.landscape.next, OrientationLockMode.portrait);
      expect(OrientationLockMode.portrait.next, OrientationLockMode.auto);
    });
  });

  group('Porn91Resolver page decoding', () {
    const resolver = Porn91Resolver();
    const page = 'https://www.91porn.com/view_video.php?viewkey=9ff4f2be02ddd8c95cc9'
        '&page=1&c=b9a6Z0rn4y7S10OA4YPgjWE0ZPLdMMofraWxY_C-&viewtype=basic&category=top';

    test('matches 91porn video pages and extracts viewkey', () {
      expect(resolver.canResolve(page), isTrue);
      expect(Porn91Resolver.extractViewKey(page), '9ff4f2be02ddd8c95cc9');
      expect(resolver.canResolve('https://www.91porn.com/index.php'), isFalse);
      expect(resolver.summarize(page), '91porn · 9ff4f2be02');
    });

    test('extracts c token from listing html', () {
      const listing =
          '<a href="view_video.php?viewkey=abc123&c=TOKEN_xyz-1&viewtype=&category=">x</a>';
      expect(Porn91Resolver.extractCToken(listing), 'TOKEN_xyz-1');
    });

    test('decodes strencode2 payload into source url and title', () {
      const encoded =
          '%3Csource%20src%3D%27https%3A%2F%2Fcdn.example%2Fv.mp4%3Fst%3Dabc%26e%3D1%27%20type%3D%27video%2Fmp4%27%3E';
      const html = '<h4 class="login_register_header">Test Title</h4>'
          '<script>document.write(strencode2("$encoded"))</script>';
      expect(
        Porn91Resolver.parseSourceUrl(html),
        'https://cdn.example/v.mp4?st=abc&e=1',
      );
      expect(Porn91Resolver.parseTitle(html), 'Test Title');
    });

    test('accepts cookie store and hd page links', () {
      final store = CookieStore.fromSources(
        pasted: {'91porn.com': 'PHPSESSID=p1'},
      );
      final withCookies = Porn91Resolver(cookies: store);
      expect(
        withCookies.canResolve(
          'https://www.91porn.com/view_video_hd.php?viewkey=abc123',
        ),
        isTrue,
      );
      expect(withCookies.cookies!.hasCookiesFor('91porn.com'), isTrue);
    });
  });

  group('PornhubResolver page decoding', () {
    const resolver = PornhubResolver();
    const page =
        'https://www.pornhub.com/view_video.php?viewkey=6a101445e0001';
    const flashvarsHtml = '''
<html><head>
<meta property="og:title" content="Test &amp; Title" />
<script>
var flashvars_485493935 = {"video_title":"Test &amp; Title","mediaDefinitions":[
{"height":"1080","format":"hls","videoUrl":"https://hv-h.phncdn.com/hls/1080/master.m3u8?h=1","quality":"1080"},
{"height":"720","format":"hls","videoUrl":"https://hv-h.phncdn.com/hls/720/master.m3u8?h=2","quality":"720"},
{"height":"240","format":"hls","videoUrl":"https://hv-h.phncdn.com/hls/240/master.m3u8?h=3","quality":"240"},
{"height":"2160","width":"3840","format":"mp4","remote":"True","videoUrl":"https://www.pornhub.com/video/get_media?s=token&v=6a101445e0001","quality":"[]"}
]};
</script>
</head><body></body></html>
''';

    test('matches Pornhub video/embed pages and extracts viewkey', () {
      expect(resolver.canResolve(page), isTrue);
      expect(PornhubResolver.extractViewKey(page), '6a101445e0001');
      expect(
        PornhubResolver.extractViewKey('https://www.pornhub.com/embed/abc123xyz'),
        'abc123xyz',
      );
      expect(resolver.canResolve('https://www.pornhub.com/'), isFalse);
      expect(resolver.canResolve('https://example.com/view_video.php?viewkey=x'), isFalse);
      expect(resolver.summarize(page), 'Pornhub · 6a101445e0');
    });

    test('parses mediaDefinitions, remote entry and title', () {
      final defs = PornhubResolver.parseMediaDefinitions(flashvarsHtml);
      expect(defs, hasLength(4));
      expect(
        PornhubResolver.parseRemoteMediaUrl(defs),
        'https://www.pornhub.com/video/get_media?s=token&v=6a101445e0001',
      );
      expect(PornhubResolver.parseTitle(flashvarsHtml), 'Test & Title');
      expect(
        PornhubResolver.parseTitle(
          '<title>Another Title - Pornhub.com</title>',
        ),
        'Another Title',
      );
    });

    test('picks direct MP4 by quality preference', () {
      final items = [
        {'format': 'mp4', 'height': 240, 'videoUrl': 'https://cdn/240.mp4'},
        {'format': 'mp4', 'height': 480, 'videoUrl': 'https://cdn/480.mp4'},
        {'format': 'mp4', 'height': 720, 'videoUrl': 'https://cdn/720.mp4'},
        {'format': 'mp4', 'height': 1080, 'videoUrl': 'https://cdn/1080.mp4'},
      ];
      expect(
        PornhubResolver.pickBestMp4Url(items, VideoQualityPreference.max),
        'https://cdn/1080.mp4',
      );
      expect(
        PornhubResolver.pickBestMp4Url(items, VideoQualityPreference.hd720),
        'https://cdn/720.mp4',
      );
      expect(
        PornhubResolver.pickBestMp4Url(items, VideoQualityPreference.sd480),
        'https://cdn/480.mp4',
      );
      expect(
        PornhubResolver.pickBestMp4Url(items, VideoQualityPreference.low144),
        'https://cdn/240.mp4',
      );
    });

    test('falls back to HLS ladder by quality preference', () {
      final defs = PornhubResolver.parseMediaDefinitions(flashvarsHtml);
      expect(
        PornhubResolver.pickBestHlsUrl(defs, VideoQualityPreference.max),
        'https://hv-h.phncdn.com/hls/1080/master.m3u8?h=1',
      );
      expect(
        PornhubResolver.pickBestHlsUrl(defs, VideoQualityPreference.sd480),
        'https://hv-h.phncdn.com/hls/240/master.m3u8?h=3',
      );
    });

    test('merges page session cookies over stored cookies', () {
      final session = PornhubResolver.parseSetCookiePairs([
        'ua=f51bb; expires=Tue, 29 Dec 2026 07:08:46 GMT; path=/; domain=pornhub.com; secure',
        'platform=pc; path=/',
      ]);
      expect(session['ua'], 'f51bb');
      expect(session['platform'], 'pc');
      expect(
        PornhubResolver.mergeCookieHeader('ss=old; keep=1', session),
        'ss=old; keep=1; ua=f51bb; platform=pc',
      );
      expect(PornhubResolver.mergeCookieHeader(null, {}), isNull);
    });

    test('registered in default resolver chain and honors quality setting', () {
      expect(WebVideoResolver().canResolve(page), isTrue);
      expect(WebVideoResolver().summarize(page), 'Pornhub · 6a101445e0');
      final resolverWithPref = const PornhubResolver(
        videoQuality: VideoQualityPreference.hd720,
      );
      expect(resolverWithPref.videoQuality, VideoQualityPreference.hd720);
    });
  });

  group('CookieStore', () {
    test('parses Netscape cookies and matches per browser rules', () {
      const content = '# Netscape HTTP Cookie File\n'
          '.bilibili.com\tTRUE\t/\tTRUE\t0\tSESSDATA\tabc%2Cdef\n'
          '#HttpOnly_.91porn.com\tTRUE\t/\tFALSE\t0\tPHPSESSID\txyz\n'
          'bilibili.com\tTRUE\t/video\tFALSE\t0\tvideoonly\tv0\n'
          'bilibili.com\tTRUE\t/\tFALSE\t4102444800\tfresh\tv2\n'
          'bilibili.com\tTRUE\t/\tFALSE\t1\tgone\tdead\n';
      final now = DateTime.utc(2026, 12, 28);
      final store = CookieStore.fromSources(fileContent: content, now: now);
      expect(store.length, 4);

      final videoUri =
          Uri.parse('https://www.bilibili.com/video/BV1xx411c7mD');
      final httpsHeader = store.headerFor(videoUri, now: now)!;
      expect(httpsHeader, startsWith('videoonly=v0; '));
      expect(httpsHeader, contains('SESSDATA=abc%2Cdef'));
      expect(httpsHeader, contains('fresh=v2'));
      expect(httpsHeader, isNot(contains('gone=')));

      // Secure Cookie 不走 http；/video 路径 Cookie 不匹配根路径
      expect(
        store.headerFor(Uri.parse('http://www.bilibili.com/'), now: now),
        'fresh=v2',
      );
      // 子域匹配与不同站隔离
      expect(
        store.headerFor(Uri.parse('https://www.91porn.com/index.php'), now: now),
        'PHPSESSID=xyz',
      );
      expect(
        store.headerFor(Uri.parse('https://example.com/'), now: now),
        isNull,
      );
    });

    test('parses pasted cookie strings and scopes them by domain', () {
      final store = CookieStore.fromSources(
        pasted: {
          'bilibili.com': ' SESSDATA=s1; bili_jct=j1 ',
          '.91porn.com': 'PHPSESSID=p1',
        },
      );
      expect(
        store.headerForUrl('https://api.bilibili.com/x/web-interface/nav'),
        'SESSDATA=s1; bili_jct=j1',
      );
      expect(
        store.headerForUrl('https://www.91porn.com/index.php'),
        'PHPSESSID=p1',
      );
      expect(store.headerForUrl('https://example.com/'), isNull);
      expect(store.hasCookiesFor('bilibili.com'), isTrue);
    });

    test('AppSettings round-trips cookie fields', () {
      const settings = AppSettings(
        cookieFilePath: r'C:\tmp\cookies.txt',
        pastedCookies: {'bilibili.com': 'SESSDATA=x'},
      );
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.cookieFilePath, r'C:\tmp\cookies.txt');
      expect(restored.pastedCookies['bilibili.com'], 'SESSDATA=x');
      expect(
        restored.copyWith(clearCookieFilePath: true).cookieFilePath,
        isNull,
      );
      expect(CookieStore.hasAnySource(restored), isTrue);
      expect(CookieStore.hasAnySource(const AppSettings()), isFalse);
    });

    test('Bilibili buildPlayUrlUrl differs for guest and logged-in', () {
      const query = 'bvid=BV1xx411c7mD&cid=1';
      final guest = BilibiliResolver.buildPlayUrlUrl(
        query: query,
        qn: 64,
        loggedIn: false,
      );
      expect(guest, contains('qn=64'));
      expect(guest, contains('platform=html5'));
      final logged = BilibiliResolver.buildPlayUrlUrl(
        query: query,
        qn: 80,
        loggedIn: true,
      );
      expect(logged, contains('qn=80'));
      expect(logged, contains('platform=pc'));
    });

    test('exports Netscape cookies.txt and filters by domain', () {
      final store = CookieStore.fromSources(
        pasted: {
          'bilibili.com': 'SESSDATA=s1; bili_jct=j1',
          '.91porn.com': 'PHPSESSID=p1',
        },
      );
      final exported = CookieTransfer.exportNetscape(store);
      expect(exported, startsWith('# Netscape HTTP Cookie File'));
      expect(
        exported,
        contains('.bilibili.com\tTRUE\t/\tFALSE\t0\tSESSDATA\ts1'),
      );
      expect(
        exported,
        contains('.91porn.com\tTRUE\t/\tFALSE\t0\tPHPSESSID\tp1'),
      );
      // 导出后可被重新解析且条数一致
      expect(CookieStore.parseNetscape(exported).length, store.length);

      final biliOnly =
          CookieTransfer.exportNetscape(store, domain: 'bilibili.com');
      expect(biliOnly, contains('SESSDATA\ts1'));
      expect(biliOnly, isNot(contains('PHPSESSID')));
    });

    test('parses clipboard cookie formats and detects domains', () {
      expect(
        CookieTransfer.looksLikeNetscape(
          '# Netscape HTTP Cookie File\n'
          '.bilibili.com\tTRUE\t/\tFALSE\t0\tSESSDATA\tabc\n',
        ),
        isTrue,
      );
      expect(
        CookieTransfer.looksLikeNetscape('SESSDATA=abc; bili_jct=def'),
        isFalse,
      );

      expect(
        CookieTransfer.normalizeCookieInput(
          'Cookie: SESSDATA=abc; bili_jct=def',
        ),
        'SESSDATA=abc; bili_jct=def',
      );
      expect(
        CookieTransfer.normalizeCookieInput(
          "curl 'https://example.com' -H 'Cookie: a=1; b=2'",
        ),
        'a=1; b=2',
      );
      expect(
        CookieTransfer.detectDomainForCookie('SESSDATA=abc; bili_jct=def'),
        'bilibili.com',
      );
      expect(
        CookieTransfer.detectDomainForCookie(
          'PHPSESSID=p',
          rawText: 'https://www.91porn.com/',
        ),
        '91porn.com',
      );
      expect(
        CookieTransfer.detectDomainForCookie('accessAgeDisclaimerPH=1'),
        'pornhub.com',
      );
      expect(CookieTransfer.detectDomainForCookie('foo=bar'), isNull);
    });
  });

  testWidgets('CookieSettingsSection exposes cross-platform actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: CookieSettingsSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('登录凭证（Cookies，全端通用）'), findsOneWidget);
    expect(find.byKey(const Key('cookie-import-button')), findsOneWidget);
    expect(find.byKey(const Key('cookie-paste-button')), findsOneWidget);
    expect(find.byKey(const Key('cookie-clipboard-button')), findsNothing);
    expect(find.byKey(const Key('cookie-bili-login-button')), findsNothing);
    expect(find.byKey(const Key('cookie-platform-badge-bilibili.com')), findsOneWidget);
    expect(find.byKey(const Key('cookie-platform-badge-youtube.com')), findsOneWidget);
    expect(find.byKey(const Key('cookie-platform-badge-tiktok.com')), findsOneWidget);
    expect(find.byKey(const Key('cookie-platform-badge-douyin.com')), findsOneWidget);

    await tester.tap(find.byKey(const Key('cookie-paste-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).at(1),
      'SESSDATA=abc; bili_jct=def',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('B站 · 2条'), findsOneWidget);
    expect(find.byKey(const Key('cookie-export-button')), findsOneWidget);
    expect(find.byKey(const Key('cookie-clear-button')), findsOneWidget);
  });

  testWidgets('PastedCookieDialog quick chips switch domain and saved cookie', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PastedCookieDialog(
            existing: {
              'bilibili.com': 'SESSDATA=old',
              'pornhub.com': 'sessid=p',
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('pasted-cookie-domain-chip-bilibili.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('pasted-cookie-domain-chip-91porn.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('pasted-cookie-domain-chip-pornhub.com')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const Key('pasted-cookie-domain-chip-pornhub.com')),
    );
    await tester.pumpAndSettle();
    final fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[0].controller!.text, 'pornhub.com');
    expect(fields[1].controller!.text, 'sessid=p');
  });

  testWidgets('SupportedSourcesCard lists current source statuses', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: SupportedSourcesCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('支持视频源（当前状态）'), findsOneWidget);
    expect(
      find.byKey(const Key('supported-sources-refresh-button')),
      findsOneWidget,
    );
    expect(find.text('一键检测全部'), findsOneWidget);
    expect(find.text('B站视频'), findsOneWidget);
    expect(find.text('91porn'), findsOneWidget);
    expect(find.text('Pornhub'), findsOneWidget);
    expect(find.text('Cobalt 远程解析'), findsOneWidget);
    expect(find.text('yt-dlp（仅桌面端）'), findsOneWidget);
    expect(find.text('IPTV / M3U 订阅'), findsOneWidget);
    expect(find.text('TikTok'), findsOneWidget);
    expect(find.text('抖音视频'), findsOneWidget);
    expect(find.text('抖音直播'), findsOneWidget);
    expect(find.text('斗鱼直播'), findsOneWidget);
    expect(find.textContaining('共 17 项'), findsOneWidget);
  });

  group('StorageService', () {
    test('persists and restores AppSettings and SavedSessionSnapshot', () async {
      final storage = StorageService();
      const fav = MediaItem(
        id: 'fav-1',
        title: 'Sample',
        uri: 'https://example.com/sample.mp4',
        sourceType: MediaSourceType.networkUrl,
      );

      await storage.saveSettings(
        const AppSettings(
          defaultLayout: SplitLayoutType.threeEqual,
          defaultAudioPolicy: AudioPolicy.activeOnly,
          backgroundPolicy: BackgroundPolicy.keepPlaying,
          rememberLastSession: true,
          downloadDirectory: r'D:\Downloads\SplitScreen',
          maxConcurrentMobilePlayers: 3,
          enableYtDlp: false,
          ytDlpPath: r'C:\tools\yt-dlp.exe',
          cobaltApiUrl: 'http://192.168.1.178:9000',
          cobaltApiKey: 'secret-key',
          preferOpenSourceResolvers: true,
          favoriteSources: [fav],
        ),
      );

      final loaded = await storage.loadSettings();
      expect(loaded.defaultLayout, SplitLayoutType.threeEqual);
      expect(SplitLayoutType.fromName('masterDetail'), SplitLayoutType.threeEqual);
      expect(loaded.defaultAudioPolicy, AudioPolicy.activeOnly);
      expect(loaded.backgroundPolicy, BackgroundPolicy.keepPlaying);
      expect(loaded.downloadDirectory, r'D:\Downloads\SplitScreen');
      expect(loaded.maxConcurrentMobilePlayers, 3);
      expect(loaded.enableYtDlp, isFalse);
      expect(loaded.ytDlpPath, r'C:\tools\yt-dlp.exe');
      expect(loaded.cobaltApiUrl, 'http://192.168.1.178:9000');
      expect(loaded.cobaltApiKey, 'secret-key');
      expect(loaded.preferOpenSourceResolvers, isTrue);
      expect(loaded.favoriteSources, [fav]);

      final iptvSource = IptvPlaylistSource(
        id: 'src-1',
        name: '家庭直播',
        uri: 'http://192.168.1.178/iptv.m3u',
        isLocalFile: false,
        channelCount: 12,
        updatedAt: DateTime(2026, 12, 28),
      );
      await storage.saveIptvSources([iptvSource]);
      final loadedIptv = await storage.loadIptvSources();
      expect(loadedIptv.length, 1);
      expect(loadedIptv.first.name, '家庭直播');
      expect(loadedIptv.first.channelCount, 12);

      await storage.saveSession(
        const SavedSessionSnapshot(
          layoutType: SplitLayoutType.threeEqual,
          slotOrder: [1, 0, 2],
          twoPaneSplitRatio: 0.4,
          primarySplitRatio: 0.7,
          secondarySplitRatio: 0.45,
          slots: [
            SavedSlotSnapshot(
              slotId: 0,
              playlist: [fav],
              currentIndex: 0,
              loopMode: PlaylistLoopMode.sequentialLoop,
              userVolume: 85,
              isMuted: false,
            ),
          ],
        ),
      );

      final session = await storage.loadSession();
      expect(session, isNotNull);
      expect(session!.slotOrder.take(3).toList(), [1, 0, 2]);
      expect(session.primarySplitRatio, 0.7);
      expect(session.slots.first.playlist.first.uri, fav.uri);
    });
  });

  group('GridCellSpec', () {
    test('generates uniform grid, merges region, and splits back', () {
      final base = GridCellSpec.uniform(rows: 3, columns: 3);
      expect(base.length, 9);

      final merged = GridCellSpec.mergeRegion(
        currentCells: base,
        rows: 3,
        columns: 3,
        startRow: 0,
        startCol: 0,
        endRow: 1,
        endCol: 1,
      );
      expect(merged.length, 6);
      final bigCell = merged.firstWhere((c) => c.row == 0 && c.col == 0);
      expect(bigCell.rowSpan, 2);
      expect(bigCell.colSpan, 2);

      final split = GridCellSpec.splitCell(
        currentCells: merged,
        targetSlotId: bigCell.slotId,
      );
      expect(split.length, 9);
    });

    test('LayoutNotifier applies custom grid and swaps grid cells', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final cells = GridCellSpec.uniform(rows: 2, columns: 2);
      final notifier = container.read(layoutProvider.notifier);
      notifier.applyCustomGrid(rows: 2, columns: 2, cells: cells);

      expect(container.read(layoutProvider).layoutType, SplitLayoutType.customGrid);
      expect(container.read(layoutProvider).visibleSlotIds, [0, 1, 2, 3]);

      notifier.swapSlots(0, 3);
      expect(container.read(layoutProvider).visibleSlotIds, [3, 1, 2, 0]);
    });
  });

  testWidgets('Tapping 自由网格 opens full-page GridDesignerPage and saves template', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const ProviderScope(child: SplitScreenPlayerApp()));
    await tester.pumpAndSettle();

    // 顶部不再有冗余的「设计网格」按钮
    expect(find.textContaining('设计网格'), findsNothing);

    // 点击「自由网格」直接进入独立全屏设计页
    await tester.tap(find.text('自由网格'));
    await tester.pumpAndSettle();
    expect(find.text('内置快捷模板'), findsOneWidget);

    await tester.tap(find.text('1大+5小 (3×3)'));
    await tester.pumpAndSettle();

    // 保存为自定义模板
    await tester.tap(find.text('保存模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('我的自定义模板 (1)'), findsOneWidget);

    // 应用并播放，返回主工作区
    await tester.tap(find.text('应用并播放'));
    await tester.pumpAndSettle();
    expect(find.text('自由网格 (3×3)'), findsOneWidget);

    // 在自由网格模式下再次点击「自由网格 (3×3)」可重新进入设计页
    await tester.tap(find.text('自由网格 (3×3)'));
    await tester.pumpAndSettle();
    expect(find.text('内置快捷模板'), findsOneWidget);
  });

  testWidgets('iPhone 375x812 portrait renders all pages & dialogs with zero overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const ProviderScope(child: SplitScreenPlayerApp()));
    await tester.pumpAndSettle();

    // 点击「自由网格」直接进入全屏设计页
    await tester.ensureVisible(find.text('自由网格'));
    await tester.tap(find.text('自由网格'));
    await tester.pumpAndSettle();

    expect(find.text('行数：'), findsOneWidget);
    expect(find.text('列数：'), findsOneWidget);
    final addIcons = find.byIcon(Icons.add_circle_outline);
    expect(addIcons, findsNWidgets(2));
    await tester.tap(addIcons.last);
    await tester.pumpAndSettle();
    expect(find.textContaining('6窗'), findsWidgets);

    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();

    // 打开设置页及添加常用源弹窗
    await tester.tap(find.byTooltip('设置与常用视频源'));
    await tester.pumpAndSettle();
    expect(find.text('设置与偏好'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('开源视频源解析引擎'), 200);
    expect(find.text('开源视频源解析引擎'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('添加常用源'), 200);
    await tester.ensureVisible(find.text('添加常用源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加常用源'));
    await tester.pumpAndSettle();
    expect(find.text('添加常用视频源'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('Top toolbar collapses and restores cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const ProviderScope(child: SplitScreenPlayerApp()));
    await tester.pumpAndSettle();

    expect(find.text('SplitScreenPlayer'), findsOneWidget);

    await tester.tap(find.byTooltip('收起顶部工具栏 (T)'));
    await tester.pumpAndSettle();
    expect(find.text('展开工具栏'), findsOneWidget);
    expect(find.text('SplitScreenPlayer'), findsNothing);

    await tester.tap(find.text('展开工具栏'));
    await tester.pumpAndSettle();
    expect(find.text('SplitScreenPlayer'), findsOneWidget);
  });

  testWidgets('Workspace switches layouts and opens SettingsPage', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const ProviderScope(child: SplitScreenPlayerApp()));
    await tester.pumpAndSettle();

    expect(find.text('SplitScreenPlayer'), findsOneWidget);
    expect(find.textContaining('窗口 1'), findsWidgets);
    expect(find.textContaining('窗口 2'), findsWidgets);
    expect(find.textContaining('窗口 3'), findsNothing);

    await tester.tap(find.text('3窗等分'));
    await tester.pumpAndSettle();
    expect(find.textContaining('窗口 3'), findsWidgets);
    expect(find.text('3窗主从'), findsNothing);

    await tester.tap(find.byTooltip('设置与常用视频源'));
    await tester.pumpAndSettle();
    expect(find.text('设置与偏好'), findsOneWidget);
    expect(find.text('后台 / 切屏播放策略'), findsOneWidget);
    expect(find.text('开源视频源解析引擎'), findsOneWidget);
    expect(find.textContaining('快捷键速查'), findsNothing);
  });

  testWidgets('Multi-screen responsive matrix (320px to 1280px) has zero overflow', (
    tester,
  ) async {
    const sizes = <Size>[
      Size(320, 568), // iPhone SE 极窄竖屏
      Size(812, 375), // iPhone 横屏
      Size(768, 1024), // iPad 竖屏
      Size(1280, 760), // 桌面端
    ];

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    for (final size in sizes) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        const ProviderScope(child: SplitScreenPlayerApp()),
      );
      await tester.pumpAndSettle();

      // 切换常规布局模式验证零溢出
      for (final label in const ['3窗等分', '2窗分屏']) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      // 点击「自由网格」进入独立设计页并应用返回
      await tester.ensureVisible(find.textContaining('自由网格'));
      await tester.tap(find.textContaining('自由网格'));
      await tester.pumpAndSettle();
      expect(find.text('内置快捷模板'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pumpAndSettle();

      // 收起并展开顶部工具栏
      await tester.tap(find.byTooltip('收起顶部工具栏 (T)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('展开工具栏'));
      await tester.pumpAndSettle();
    }
  });
}

class _FailingMockResolver implements VideoSourceResolver {
  const _FailingMockResolver();

  @override
  String get name => 'FailingPrimary';

  @override
  bool canResolve(String url) => url.startsWith('https://custom.example/watch/');

  @override
  String? summarize(String url) => null;

  @override
  Future<ResolvedMedia> resolve(String url) async {
    throw const FormatException('simulated upstream error');
  }
}

class _MockCustomResolver implements VideoSourceResolver {
  const _MockCustomResolver();

  @override
  String get name => 'MockCustom';

  @override
  bool canResolve(String url) => url.startsWith('https://custom.example/watch/');

  @override
  String? summarize(String url) =>
      canResolve(url) ? 'Custom #${url.split('/').last}' : null;

  @override
  Future<ResolvedMedia> resolve(String url) async {
    final id = url.split('/').last;
    return ResolvedMedia(
      url: 'https://cdn.example/$id.mp4',
      title: 'Custom Video $id',
      httpHeaders: const {'X-Test': '1'},
    );
  }
}
