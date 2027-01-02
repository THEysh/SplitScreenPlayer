import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_screen_player/app.dart';
import 'package:split_screen_player/core/models/app_settings.dart';
import 'package:split_screen_player/core/models/media_item.dart';
import 'package:split_screen_player/core/models/video_quality.dart';
import 'package:split_screen_player/core/services/resolvers/bilibili_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/cobalt_api_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/video_source_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/yt_dlp_resolver.dart';
import 'package:split_screen_player/core/services/web_video_resolver.dart';
import 'package:split_screen_player/core/utils/video_url_detector.dart';
import 'package:split_screen_player/features/settings/video_quality_tile.dart';
import 'package:split_screen_player/providers/download_provider.dart';
import 'package:split_screen_player/providers/settings_provider.dart';

/// 本地真实 HTTP 测试桩：模拟 Cobalt v11 API 网关、无后缀局域网直播流与异常端点
class _LocalE2eHttpServer {
  late final HttpServer _server;
  String? lastAuthHeader;
  Map<String, dynamic>? lastCobaltBody;

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;

    if (path == '/cobalt/' && req.method == 'GET') {
      lastAuthHeader = req.headers.value('authorization');
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'cobalt': {'version': '11.7.0', 'url': '$baseUrl/cobalt'},
        }));
      await req.response.close();
      return;
    }

    if (path == '/cobalt/' && req.method == 'POST') {
      lastAuthHeader = req.headers.value('authorization');
      final raw = await utf8.decoder.bind(req).join();
      lastCobaltBody = jsonDecode(raw) as Map<String, dynamic>;
      final targetUrl = (lastCobaltBody?['url'] as String?) ?? '';

      if (targetUrl.contains('error-case')) {
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'status': 'error',
            'error': {'code': 'error.api.link.unsupported'},
          }));
      } else if (targetUrl.contains('v11-local')) {
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'status': 'local-processing',
            'type': 'proxy',
            'tunnel': ['$baseUrl/tunnel/v11.mp4'],
            'output': {'filename': 'v11_demo.mp4'},
          }));
      } else {
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'status': 'tunnel',
            'url': '$baseUrl/tunnel/resolved.mp4',
            'filename': 'cobalt_resolved.mp4',
          }));
      }
      await req.response.close();
      return;
    }

    if (path == '/html-block') {
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write('<!DOCTYPE html><html><body>Blocked</body></html>');
      await req.response.close();
      return;
    }

    req.response.statusCode = HttpStatus.notFound;
    await req.response.close();
  }
}

class _PassthroughHttpOverrides extends HttpOverrides {}

Future<void> _pumpRealNetwork(WidgetTester tester, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  late _LocalE2eHttpServer server;
  HttpOverrides? previousHttpOverrides;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = _PassthroughHttpOverrides();
    server = _LocalE2eHttpServer();
    await server.start();
  });

  tearDownAll(() async {
    await server.close();
    HttpOverrides.global = previousHttpOverrides;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('E2E-2: Cobalt 远程网关 + 降级链 + 局域网直链防误拦', () {
    test('Cobalt GET 连通性测试与 POST 解析（携带 Api-Key）', () async {
      final probe = await CobaltApiResolver.testConnection(
        apiUrl: '${server.baseUrl}/cobalt',
        apiKey: 'demo-key-123',
      );
      expect(probe.ok, isTrue);
      expect(probe.message, contains('11.7.0'));
      expect(server.lastAuthHeader, 'Api-Key demo-key-123');

      final resolver = CobaltApiResolver(
        apiUrl: '${server.baseUrl}/cobalt',
        apiKey: 'demo-key-123',
      );
      final resolved = await resolver.resolve('https://www.tiktok.com/@a/video/1');
      expect(resolved.url, '${server.baseUrl}/tunnel/resolved.mp4');
      expect(resolved.title, 'cobalt_resolved.mp4');
      expect(server.lastCobaltBody?['url'], 'https://www.tiktok.com/@a/video/1');
    });

    test('Cobalt 异常响应与 v11 local-processing 响应解析', () async {
      final resolver = CobaltApiResolver(apiUrl: '${server.baseUrl}/cobalt');

      await expectLater(
        resolver.resolve('https://example.com/error-case'),
        throwsA(isA<FormatException>()),
      );

      final v11 = await resolver.resolve('https://example.com/v11-local');
      expect(v11.url, '${server.baseUrl}/tunnel/v11.mp4');
      expect(v11.title, 'v11_demo.mp4');
    });

    test('主解析器失败时自动降级到真实本地 Cobalt HTTP 网关', () async {
      final chain = WebVideoResolver(
        resolvers: const [_AlwaysFailBiliMock()],
        fallbackResolvers: [
          CobaltApiResolver(apiUrl: '${server.baseUrl}/cobalt'),
        ],
      );

      final resolved = await chain.resolve(
        'https://www.bilibili.com/video/BV1GJ411x7h7',
      );
      expect(resolved.url, '${server.baseUrl}/tunnel/resolved.mp4');
    });

    test('【高风险回归】局域网无后缀直链（如 IPTV/NAS 流）不应被 yt-dlp 或 Cobalt 误拦截', () {
      const ytDlp = YtDlpResolver();
      final cobalt = CobaltApiResolver(apiUrl: '${server.baseUrl}/cobalt');

      // 局域网无扩展名流地址（家庭 IPTV 代理 / 自建转码极常见）
      const lanUrls = <String>[
        'http://192.168.1.178:44881/ch/cctv1',
        'http://10.0.0.5:8080/live/101',
        'http://127.0.0.1:9000/play/1',
        'http://localhost:8000/feed',
        'rtsp://192.168.1.20:554/stream1',
      ];
      for (final u in lanUrls) {
        expect(
          ytDlp.canResolve(u),
          isFalse,
          reason: 'yt-dlp 不应拦截局域网/直连协议流：$u',
        );
        expect(
          cobalt.canResolve(u),
          isFalse,
          reason: 'Cobalt 不应拦截局域网/直连协议流：$u',
        );
      }
    });

    test('上游返回 HTML 拦截页与缺失 yt-dlp 二进制均输出可读中文提示', () async {
      await expectLater(
        ResolverHttpHelper.getJson('${server.baseUrl}/html-block'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('非 JSON 内容'),
          ),
        ),
      );

      const missingYtDlp = YtDlpResolver(
        executablePath: 'nonexistent_yt_dlp_binary_ssp_test',
      );
      await expectLater(
        missingYtDlp.resolve('https://www.twitch.tv/esl_csgo'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('yt-dlp'),
          ),
        ),
      );
    });

    test('剪贴板识别扩展覆盖 YouTube / B站直播 / Twitch / 抖音 / 小红书，且不误报普通网页', () {
      expect(
        extractVideoUrlFromText('看直播 https://live.bilibili.com/6'),
        'https://live.bilibili.com/6',
      );
      expect(
        extractVideoUrlFromText('https://youtu.be/dQw4w9WgXcQ'),
        'https://youtu.be/dQw4w9WgXcQ',
      );
      expect(
        extractVideoUrlFromText('https://www.twitch.tv/esl_csgo'),
        'https://www.twitch.tv/esl_csgo',
      );
      expect(
        extractVideoUrlFromText('https://v.douyin.com/iRNBho6u/'),
        'https://v.douyin.com/iRNBho6u/',
      );
      expect(
        extractVideoUrlFromText('https://xhslink.com/a/abc123'),
        'https://xhslink.com/a/abc123',
      );
      expect(extractVideoUrlFromText('https://docs.flutter.dev/get-started'), isNull);
    });
  });

  group('E2E-3: 直播流防误下载闭环', () {
    test('DownloadsNotifier 拦截 isLive=true 的直播流并给出明确错误提示', () async {
      final container = ProviderContainer(
        overrides: [
          webVideoResolverProvider.overrideWithValue(
            WebVideoResolver(resolvers: const [_MockLiveResolver()]),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(downloadsProvider.notifier).startDownload(
            sourceUrl: 'https://live.example/room/1',
            title: '测试直播间',
          );

      final tasks = container.read(downloadsProvider);
      expect(tasks.length, 1);
      expect(tasks.first.errorMessage, contains('直播流暂不支持'));
    });
  });

  group('E2E-4: UI 交互闭环（设置页配置 Cobalt 持久化）', () {
    testWidgets('设置页配置 Cobalt 远程地址并持久化，且响应更新 webVideoResolverProvider', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SplitScreenPlayerApp(),
        ),
      );
      await tester.pumpAndSettle();

      // 打开设置页
      await tester.tap(find.byTooltip('设置与常用视频源'));
      await tester.pumpAndSettle();

      final cobaltConfigButton = find.byKey(const Key('cobalt-config-button'));
      await tester.scrollUntilVisible(cobaltConfigButton, 200);
      await tester.ensureVisible(cobaltConfigButton);
      await tester.pumpAndSettle();
      await tester.tap(cobaltConfigButton);
      await tester.pumpAndSettle();

      // 输入本地模拟 Cobalt 地址并测试连接
      final fields = find.byType(TextField);
      await tester.enterText(fields.first, '${server.baseUrl}/cobalt');
      await tester.enterText(fields.last, 'ui-test-key');
      await tester.tap(find.text('测试连接'));
      await tester.pump();
      await _pumpRealNetwork(tester);
      expect(find.textContaining('Cobalt v11.7.0'), findsOneWidget);

      // 保存并验证 settingsProvider 与 webVideoResolverProvider 立即联动
      await tester.tap(find.text('保存'));
      await tester.pump();
      await _pumpRealNetwork(tester, rounds: 3);

      final settings = container.read(settingsProvider);
      expect(settings.cobaltApiUrl, '${server.baseUrl}/cobalt');
      expect(settings.cobaltApiKey, 'ui-test-key');
      expect(
        container
            .read(webVideoResolverProvider)
            .canResolve('https://www.tiktok.com/@u/video/1'),
        isTrue,
      );
    });
  });

  group('E2E-5: MediaItem 直播态序列化向后兼容', () {
    test('旧版 JSON 无 isLive 字段时默认 false，新版 isLive=true 完整保留', () {
      final legacy = MediaItem.fromJson({
        'id': 'old-1',
        'title': '旧视频',
        'uri': 'https://a/b.mp4',
        'sourceType': 'networkUrl',
      });
      expect(legacy.isLive, isFalse);

      const live = MediaItem(
        id: 'live-1',
        title: 'CCTV-5',
        uri: 'http://a/cctv5.m3u8',
        sourceType: MediaSourceType.networkUrl,
        isLive: true,
      );
      final restored = MediaItem.fromJson(live.toJson());
      expect(restored.isLive, isTrue);
      expect(restored, live);
    });
  });

  group('E2E-6: 清晰度上限设置 + Cobalt 质量参数与错误码中文化', () {
    test('VideoQualityPreference 枚举值、默认与解析', () {
      expect(VideoQualityPreference.fromId(null), VideoQualityPreference.max);
      expect(VideoQualityPreference.fromId('unknown'), VideoQualityPreference.max);
      expect(
        VideoQualityPreference.fromId('2160'),
        VideoQualityPreference.uhd2160,
      );
      expect(VideoQualityPreference.fhd1080.cobaltValue, '1080');
      expect(VideoQualityPreference.max.maxHeight, isNull);
    });

    test('AppSettings 清晰度往返持久化且旧数据默认最高可用', () {
      expect(
        AppSettings.fromJson(const {}).videoQuality,
        VideoQualityPreference.max,
      );
      final settings = const AppSettings().copyWith(
        videoQuality: VideoQualityPreference.hd720,
      );
      expect(settings.toJson()['videoQuality'], '720');
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.videoQuality, VideoQualityPreference.hd720);
    });

    test('Cobalt 请求体按设置携带 videoQuality（默认 max）', () {
      const maxResolver = CobaltApiResolver(apiUrl: 'https://example.test');
      expect(maxResolver.buildRequestBody(' https://youtu.be/x '), {
        'url': 'https://youtu.be/x',
        'videoQuality': 'max',
        'filenameStyle': 'basic',
      });
      const uhdResolver = CobaltApiResolver(
        apiUrl: 'https://example.test',
        videoQuality: VideoQualityPreference.uhd2160,
      );
      expect(
        uhdResolver.buildRequestBody('https://youtu.be/x')['videoQuality'],
        '2160',
      );
    });

    test('Cobalt 错误码映射为可读中文提示并保留原始码', () {
      expect(
        () => CobaltApiResolver.parseResponse(
          {
            'status': 'error',
            'error': {'code': 'error.api.auth.key.missing'},
          },
          fallbackTitle: 'x',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('API Key'), contains('error.api.auth.key.missing')),
          ),
        ),
      );
      expect(
        () => CobaltApiResolver.parseResponse(
          {
            'status': 'error',
            'error': {'code': 'error.api.fetch.empty'},
          },
          fallbackTitle: 'x',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('未获取到'),
          ),
        ),
      );
    });

    test('Cobalt tunnel 响应解析出可播放地址与文件名标题', () {
      final media = CobaltApiResolver.parseResponse(
        {
          'status': 'tunnel',
          'url': 'https://cobalt.example/tunnel?id=1',
          'filename': 'Rick Astley - Never Gonna Give You Up (1080p, h264).mp4',
        },
        fallbackTitle: 'fallback',
      );
      expect(media.url, 'https://cobalt.example/tunnel?id=1');
      expect(media.title, contains('1080p'));
    });

    test('Bilibili 清晰度阶梯遵循设置上限', () {
      expect(
        BilibiliResolver.qualityLadderFor(
          VideoQualityPreference.max,
          loggedIn: true,
        ),
        [80, 64, 32, 16],
      );
      expect(
        BilibiliResolver.qualityLadderFor(
          VideoQualityPreference.hd720,
          loggedIn: true,
        ),
        [64, 32, 16],
      );
      expect(
        BilibiliResolver.qualityLadderFor(
          VideoQualityPreference.sd480,
          loggedIn: false,
        ),
        [32, 16],
      );
      expect(
        BilibiliResolver.qualityLadderFor(
          VideoQualityPreference.low144,
          loggedIn: false,
        ),
        [16],
      );
    });

    testWidgets('清晰度设置弹窗可切换并回显', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: VideoQualityTile()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('当前：最高可用'), findsOneWidget);

      await tester.tap(find.byKey(const Key('video-quality-config-button')));
      await tester.pumpAndSettle();
      expect(find.text('视频清晰度上限'), findsWidgets);

      await tester.tap(find.byKey(const Key('video-quality-option-720')));
      await tester.pumpAndSettle();
      expect(find.textContaining('当前：720p'), findsOneWidget);
    });
  });
}

class _AlwaysFailBiliMock implements VideoSourceResolver {
  const _AlwaysFailBiliMock();

  @override
  String get name => 'FailBili';

  @override
  bool canResolve(String url) => url.contains('bilibili.com');

  @override
  String? summarize(String url) => null;

  @override
  Future<ResolvedMedia> resolve(String url) async {
    throw const FormatException('mock bilibili api error');
  }
}

class _MockLiveResolver implements VideoSourceResolver {
  const _MockLiveResolver();

  @override
  String get name => 'MockLive';

  @override
  bool canResolve(String url) => url.contains('live.example');

  @override
  String? summarize(String url) => 'MockLive';

  @override
  Future<ResolvedMedia> resolve(String url) async {
    return const ResolvedMedia(
      url: 'https://live.example/hls/1.m3u8',
      title: '[直播] 测试直播间',
      isLive: true,
    );
  }
}
