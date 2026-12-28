import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:split_screen_player/core/models/app_settings.dart';
import 'package:split_screen_player/core/models/source_probe_result.dart';
import 'package:split_screen_player/core/services/cookie_store.dart';
import 'package:split_screen_player/core/services/cookie_transfer.dart';
import 'package:split_screen_player/core/services/resolvers/douyin_resolver.dart';
import 'package:split_screen_player/core/services/source_health_service.dart';
import 'package:split_screen_player/core/services/source_probe_discovery.dart';
import 'package:split_screen_player/core/services/web_video_resolver.dart';
import 'package:split_screen_player/core/utils/video_url_detector.dart';
import 'package:split_screen_player/features/settings/supported_sources_card.dart';
import 'package:split_screen_player/providers/source_health_provider.dart';

void main() {
  group('SourceProbeDiscovery parsers', () {
    test('extracts Bilibili popular, Bilibili live, Huya live, and viewkey URLs', () {
      expect(
        SourceProbeDiscovery.parseBilibiliPopularUrls({
          'data': {
            'list': [
              {'bvid': 'BV1abc123456'},
              {'bvid': 'BV1xyz987654'},
              {'bvid': 'BV1third0000'},
            ],
          },
        }),
        [
          'https://www.bilibili.com/video/BV1abc123456',
          'https://www.bilibili.com/video/BV1xyz987654',
        ],
      );

      expect(
        SourceProbeDiscovery.parseBilibiliLiveRoomUrls({
          'data': [
            {'roomid': 12345},
            {'roomid': 67890},
          ],
        }),
        ['https://live.bilibili.com/12345', 'https://live.bilibili.com/67890'],
      );

      expect(
        SourceProbeDiscovery.parseHuyaLiveRoomUrls({
          'data': {
            'datas': [
              {'profileRoom': '798'},
              {'profileRoom': '216357'},
            ],
          },
        }),
        ['https://www.huya.com/798', 'https://www.huya.com/216357'],
      );

      expect(
        SourceProbeDiscovery.parseViewKeyUrls(
          '<a href="view_video.php?viewkey=abc123">1</a>'
          '<a href="view_video.php?viewkey=abc123">dup</a>'
          '<a href="view_video.php?viewkey=def456">2</a>',
          hostPrefix: 'https://www.pornhub.com/view_video.php?viewkey=',
        ),
        [
          'https://www.pornhub.com/view_video.php?viewkey=abc123',
          'https://www.pornhub.com/view_video.php?viewkey=def456',
        ],
      );
    });
  });

  group('SourceHealthService classification & concurrency', () {
    test('classifies YouTube bot-check vs unreachable, 91porn auth wall, Cobalt, yt-dlp', () async {
      final discovery = SourceProbeDiscovery(
        getJsonOverride: (url, {headers = const {}}) async {
          if (url.contains('youtube.com/oembed')) {
            return {'title': 'Me at the zoo'};
          }
          if (url.contains('popular')) {
            return {
              'data': {
                'list': [
                  {'bvid': 'BV1test12345'},
                ],
              },
            };
          }
          return {'data': []};
        },
        fetchHtmlOverride: (url, {proxy, followSystemProxy = true, cookies}) async {
          return '<a href="view_video.php?viewkey=vk91">v</a>';
        },
      );

      final service = SourceHealthService(
        discovery: discovery,
        isDesktopOverride: () => false,
        resolveOverride: (id, url, settings, cookies) async {
          if (id == SourceProbeId.bilibiliVideo) {
            return ResolvedMedia(url: 'https://cdn/test.mp4', title: '测试视频');
          }
          if (id == SourceProbeId.youtube) {
            throw Exception('Sign in to confirm you are not a bot');
          }
          if (id == SourceProbeId.porn91) {
            throw const FormatException('请填写 91porn Cookie');
          }
          throw const SocketException('Connection reset');
        },
      );

      const settings = AppSettings();
      final bili = await service.probeOne(SourceProbeId.bilibiliVideo, settings);
      expect(bili.status, SourceProbeStatus.ok);
      expect(bili.resolvedTarget, 'https://www.bilibili.com/video/BV1test12345');

      final yt = await service.probeOne(SourceProbeId.youtube, settings);
      expect(yt.status, SourceProbeStatus.needsAttention);
      expect(yt.badgeText, '需换节点');

      final p91 = await service.probeOne(SourceProbeId.porn91, settings);
      expect(p91.status, SourceProbeStatus.needsAttention);
      expect(p91.badgeText, '需 Cookie');

      final cobalt = await service.probeOne(SourceProbeId.cobalt, settings);
      expect(cobalt.status, SourceProbeStatus.needsAttention);
      expect(cobalt.badgeText, '未配置');

      final ytdlp = await service.probeOne(SourceProbeId.ytDlp, settings);
      expect(ytdlp.status, SourceProbeStatus.skipped);
      expect(ytdlp.badgeText, '仅桌面');

      final x = await service.probeOne(SourceProbeId.twitter, settings);
      expect(x.status, SourceProbeStatus.failed);
      expect(x.badgeText, '网络受限');
    });

    test('enforces maxConcurrency and handles timeout + cancellation', () async {
      var active = 0;
      var peak = 0;
      final service = SourceHealthService(
        itemTimeout: const Duration(milliseconds: 120),
        isDesktopOverride: () => true,
        ytDlpDetectOverride: ({customPath}) async => '2026.12.12',
        cobaltTestOverride: (url, key) async => (ok: true, message: 'Cobalt v11'),
        discovery: SourceProbeDiscovery(
          getJsonOverride: (url, {headers = const {}}) async {
            if (url.contains('popular')) {
              return {
                'data': {
                  'list': [
                    {'bvid': 'BV1ok0000001'},
                  ],
                },
              };
            }
            if (url.contains('get_user_recommend')) {
              return {
                'data': [
                  {'roomid': 101},
                ],
              };
            }
            return {
              'data': {
                'datas': [
                  {'profileRoom': '202'},
                ],
              },
            };
          },
          fetchHtmlOverride: (url, {proxy, followSystemProxy = true, cookies}) async =>
              'view_video.php?viewkey=vk1',
        ),
        resolveOverride: (id, url, settings, cookies) async {
          active++;
          if (active > peak) peak = active;
          try {
            if (id == SourceProbeId.pornhub) {
              await Future<void>.delayed(const Duration(milliseconds: 250));
            } else {
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
            return ResolvedMedia(url: 'https://cdn/ok.mp4', title: id.label);
          } finally {
            active--;
          }
        },
      );

      final seen = <SourceProbeId, SourceProbeResult>{};
      await service.probeAll(
        const AppSettings(cobaltApiUrl: 'http://127.0.0.1:9000'),
        maxConcurrency: 3,
        onUpdate: (r) => seen[r.id] = r,
      );

      expect(peak, lessThanOrEqualTo(3));
      expect(seen.length, SourceProbeId.values.length);
      expect(seen[SourceProbeId.pornhub]!.status, SourceProbeStatus.failed);
      expect(seen[SourceProbeId.pornhub]!.badgeText, '超时');
      expect(seen[SourceProbeId.ytDlp]!.status, SourceProbeStatus.ok);
      expect(seen[SourceProbeId.cobalt]!.status, SourceProbeStatus.ok);
    });
  });

  group('SupportedSourcesCard widget integration', () {
    testWidgets('one-click check streams all results and fits 320px width with zero overflow', (tester) async {
      final fakeService = SourceHealthService(
        isDesktopOverride: () => true,
        ytDlpDetectOverride: ({customPath}) async => '2026.12.12',
        discovery: SourceProbeDiscovery(
          getJsonOverride: (url, {headers = const {}}) async {
            if (url.contains('popular')) {
              return {
                'data': {
                  'list': [
                    {'bvid': 'BV1demo12345'},
                  ],
                },
              };
            }
            if (url.contains('get_user_recommend')) {
              return {
                'data': [
                  {'roomid': 888},
                ],
              };
            }
            return {
              'data': {
                'datas': [
                  {'profileRoom': '798'},
                ],
              },
            };
          },
          fetchHtmlOverride: (url, {proxy, followSystemProxy = true, cookies}) async =>
              url.contains('iesdouyin') ? 'window._ROUTER_DATA' : 'view_video.php?viewkey=vkdemo',
        ),
        resolveOverride: (id, url, settings, cookies) async {
          if (id == SourceProbeId.porn91) {
            throw const FormatException('需要 91porn Cookie');
          }
          return ResolvedMedia(url: 'https://cdn/live.m3u8', title: '测试标题');
        },
      );

      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceHealthServiceProvider.overrideWithValue(fakeService),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: EdgeInsets.all(8),
                  child: SupportedSourcesCard(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('一键检测全部'), findsOneWidget);
      await tester.tap(find.byKey(const Key('supported-sources-refresh-button')));
      await tester.pumpAndSettle();

      // 验证汇总与状态渲染无溢出（11 项可探测：9 可用 + 2 需配置/验证）
      expect(find.textContaining('可用 9'), findsOneWidget);
      expect(find.textContaining('需配置/验证 2'), findsOneWidget);

      // 点击 91porn 行打开排查详情弹窗
      await tester.ensureVisible(find.byKey(const Key('source-row-porn91')));
      await tester.tap(find.byKey(const Key('source-row-porn91')));
      await tester.pumpAndSettle();
      expect(find.textContaining('排查建议：'), findsOneWidget);
      expect(find.text('重新检测'), findsOneWidget);
    });
  });

  group('Multi-cookie merge, Douyin/TikTok & smart routing', () {
    test('merges multiple Netscape cookies.txt files without overwriting', () {
      const bili =
          '.bilibili.com\tTRUE\t/\tTRUE\t0\tSESSDATA\tbili1\n';
      const p91 =
          '.91porn.com\tTRUE\t/\tFALSE\t0\tCLIPSHARE\tp91v1\n';
      final merged = CookieTransfer.mergeNetscape(bili, p91);
      expect(merged.addedCount, 1);
      expect(merged.totalCount, 2);
      final store = CookieStore.fromSources(fileContent: merged.content);
      expect(store.countFor('bilibili.com'), 1);
      expect(store.countFor('91porn.com'), 1);
    });

    test('parses Douyin share HTML watermark-free URL and Chinese clipboard share text', () {
      const html = '''
      <script>window._ROUTER_DATA = {"loaderData":{"video_(id)/page":{"videoInfoRes":{"item_list":[{"desc":"测试短视频","author":{"nickname":"创作者"},"video":{"play_addr":{"url_list":["https://aweme.snssdk.com/aweme/v1/playwm/?video_id=abc"]}}}]}}}}</script>
      ''';
      final parsed = DouyinResolver.parseSharePageHtml(html);
      expect(parsed, isNotNull);
      expect(parsed!.url, contains('/play/'));
      expect(parsed.title, '创作者：测试短视频');

      expect(
        extractVideoUrlFromText('复制此链接，打开抖音 https://v.douyin.com/iRNBHOk/，直接观看！'),
        'https://v.douyin.com/iRNBHOk/',
      );
      expect(
        extractVideoUrlFromText('Look at https://vm.tiktok.com/ZM8abcdef/'),
        'https://vm.tiktok.com/ZM8abcdef/',
      );
    });

    test('WebVideoResolver routes domestic sites locally and overseas sites to engine first', () async {
      final calls = <String>[];
      final builtinBili = _StubResolver('BiliLocal', 'bilibili.com', calls);
      final builtinYt = _StubResolver('YtLocal', 'youtube.com', calls);
      final cobalt = _StubResolver('CobaltJapan', '', calls, matchAll: true);

      final router = WebVideoResolver(
        resolvers: [builtinBili, builtinYt],
        fallbackResolvers: [cobalt],
        preferFallback: true,
      );

      await router.resolve('https://www.bilibili.com/video/BV1test12345');
      expect(calls, ['BiliLocal']);

      calls.clear();
      await router.resolve('https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(calls, ['CobaltJapan']);
    });
  });
}

class _StubResolver implements VideoSourceResolver {
  _StubResolver(this.name, this.hostNeedle, this.calls, {this.matchAll = false});

  @override
  final String name;
  final String hostNeedle;
  final List<String> calls;
  final bool matchAll;

  @override
  bool canResolve(String url) => matchAll || url.contains(hostNeedle);

  @override
  String? summarize(String url) => name;

  @override
  Future<ResolvedMedia> resolve(String url) async {
    calls.add(name);
    return ResolvedMedia(url: url, title: name);
  }
}
