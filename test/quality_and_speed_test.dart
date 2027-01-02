import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:split_screen_player/core/models/grid_cell_spec.dart';
import 'package:split_screen_player/core/models/layout_state.dart';
import 'package:split_screen_player/core/models/slot_state.dart';
import 'package:split_screen_player/core/models/video_quality.dart';
import 'package:split_screen_player/features/controls/pane_gesture_feedback.dart';
import 'package:split_screen_player/providers/clipboard_banner_provider.dart';
import 'package:split_screen_player/providers/layout_provider.dart';
import 'package:split_screen_player/core/services/download_service.dart';
import 'package:split_screen_player/core/services/platform_actions_service.dart';
import 'package:split_screen_player/core/services/resolvers/bilibili_dash_parser.dart';
import 'package:split_screen_player/core/services/resolvers/cobalt_api_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/douyin_live_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/douyin_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/douyu_live_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/pornhub_parser.dart';
import 'package:split_screen_player/core/services/resolvers/video_source_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/yt_dlp_quality_parser.dart';
import 'package:split_screen_player/core/services/resolvers/yt_dlp_resolver.dart';
import 'package:split_screen_player/core/services/web_video_resolver.dart';
import 'package:split_screen_player/core/utils/video_url_detector.dart';
import 'package:split_screen_player/features/controls/pane_speed_badge.dart';

void main() {
  group('formatQualityLabel & formatTransferSpeed', () {
    test('formats standard heights and high fps', () {
      expect(formatQualityLabel(4320), '8K');
      expect(formatQualityLabel(2160), '4K');
      expect(formatQualityLabel(1440), '2K');
      expect(formatQualityLabel(1080), '1080p');
      expect(formatQualityLabel(1080, fps: 60), '1080p 60fps');
      expect(formatQualityLabel(720, fps: 30), '720p');
    });

    test('formats network transfer speed cleanly', () {
      expect(formatTransferSpeed(0), '');
      expect(formatTransferSpeed(-50), '');
      expect(formatTransferSpeed(512), '512 B/s');
      expect(formatTransferSpeed(860 * 1024), '860 KB/s');
      expect(formatTransferSpeed((3.4 * 1024 * 1024).round()), '3.4 MB/s');
    });
  });

  group('YtDlpQualityParser', () {
    final sampleJson = <String, dynamic>{
      'formats': [
        {
          'url': 'https://cdn.example/audio_m4a.m4a',
          'vcodec': 'none',
          'acodec': 'mp4a.40.2',
          'ext': 'm4a',
          'abr': 128,
        },
        {
          'url': 'https://cdn.example/360_mux.mp4',
          'vcodec': 'avc1.42001E',
          'acodec': 'mp4a.40.2',
          'height': 360,
          'fps': 30,
          'tbr': 500,
        },
        {
          'url': 'https://cdn.example/1080_av1.mp4',
          'vcodec': 'av01.0.08M.08',
          'acodec': 'none',
          'height': 1080,
          'fps': 30,
          'tbr': 2800,
        },
        {
          'url': 'https://cdn.example/1080_h264.mp4',
          'vcodec': 'avc1.640028',
          'acodec': 'none',
          'height': 1080,
          'fps': 30,
          'tbr': 2400,
        },
        {
          'url': 'https://cdn.example/4k_vp9.webm',
          'vcodec': 'vp9',
          'acodec': 'none',
          'height': 2160,
          'fps': 60,
          'tbr': 18000,
        },
        {
          'url': 'https://cdn.example/8k_av1.mp4',
          'vcodec': 'av01.0.16M.08',
          'acodec': 'none',
          'height': 4320,
          'fps': 60,
          'tbr': 35000,
        },
      ],
    };

    test('prefers H.264 over AV1 at same height and caps default max at 4K', () {
      final res = YtDlpQualityParser.extract(
        sampleJson,
        videoQuality: VideoQualityPreference.max,
      );
      expect(res.qualities.map((q) => q.height).toList(), [4320, 2160, 1080, 360]);
      // 默认 max 起播封顶 4K（8K 仍在菜单中供手动切换）
      expect(res.selected?.height, 2160);
      expect(res.selected?.audioUrl, 'https://cdn.example/audio_m4a.m4a');

      final q1080 = res.qualities.firstWhere((q) => q.height == 1080);
      expect(q1080.videoUrl, 'https://cdn.example/1080_h264.mp4');
      expect(q1080.audioUrl, 'https://cdn.example/audio_m4a.m4a');
    });

    test('respects 1080p quality preference', () {
      final res = YtDlpQualityParser.extract(
        sampleJson,
        videoQuality: VideoQualityPreference.fhd1080,
      );
      expect(res.selected?.height, 1080);
      expect(res.selected?.videoUrl, 'https://cdn.example/1080_h264.mp4');
    });

    test('YouTube prefers m3u8_native video and original high HLS audio over https DASH', () {
      final ytJson = <String, dynamic>{
        'extractor': 'youtube',
        'formats': [
          {
            'format_id': '140',
            'url': 'https://rr1.googlevideo.com/audio_140.m4a',
            'protocol': 'https',
            'vcodec': 'none',
            'acodec': 'mp4a.40.2',
            'ext': 'm4a',
            'abr': 129,
          },
          {
            'format_id': '234-0',
            'url': 'https://manifest.googlevideo.com/audio_ar_dub.m3u8',
            'protocol': 'm3u8_native',
            'vcodec': 'none',
            'acodec': null,
            'audio_ext': 'mp4',
            'ext': 'mp4',
            'format_note': 'العربية - dubbed-auto',
          },
          {
            'format_id': '233',
            'url': 'https://manifest.googlevideo.com/audio_low.m3u8',
            'protocol': 'm3u8_native',
            'vcodec': 'none',
            'acodec': null,
            'audio_ext': 'mp4',
            'ext': 'mp4',
            'format_note': 'Default, low',
          },
          {
            'format_id': '234-20',
            'url': 'https://manifest.googlevideo.com/audio_en_orig.m3u8',
            'protocol': 'm3u8_native',
            'vcodec': 'none',
            'acodec': null,
            'audio_ext': 'mp4',
            'ext': 'mp4',
            'format_note': 'American English - original (original)',
            'language_preference': 10,
          },
          {
            'format_id': '137',
            'url': 'https://rr1.googlevideo.com/1080_https.mp4',
            'protocol': 'https',
            'vcodec': 'avc1.640028',
            'acodec': 'none',
            'height': 1080,
            'fps': 30,
            'tbr': 1800,
          },
          {
            'format_id': '614',
            'url': 'https://manifest.googlevideo.com/1080_vp9.m3u8',
            'protocol': 'm3u8_native',
            'vcodec': 'vp09.00.40.08',
            'acodec': 'none',
            'height': 1080,
            'fps': 30,
            'tbr': 1900,
          },
          {
            'format_id': '270',
            'url': 'https://manifest.googlevideo.com/1080_avc.m3u8',
            'protocol': 'm3u8_native',
            'vcodec': 'avc1.640028',
            'acodec': 'none',
            'height': 1080,
            'fps': 30,
            'tbr': 1500,
          },
          {
            'format_id': '313',
            'url': 'https://rr1.googlevideo.com/2160_https.webm',
            'protocol': 'https',
            'vcodec': 'vp9',
            'acodec': 'none',
            'height': 2160,
            'fps': 30,
            'tbr': 8000,
          },
          {
            'format_id': '625',
            'url': 'https://manifest.googlevideo.com/2160_hls.m3u8',
            'protocol': 'm3u8_native',
            'vcodec': 'vp09.00.50.08',
            'acodec': 'none',
            'height': 2160,
            'fps': 30,
            'tbr': 9500,
          },
        ],
      };

      // 默认 preferHls=false：优先 HTTPS DASH 高速长连接
      final httpsRes = YtDlpQualityParser.extract(
        ytJson,
        videoQuality: VideoQualityPreference.max,
      );
      expect(httpsRes.selected?.height, 2160);
      expect(httpsRes.selected?.videoUrl, 'https://rr1.googlevideo.com/2160_https.webm');
      expect(httpsRes.selected?.audioUrl, 'https://rr1.googlevideo.com/audio_140.m4a');

      // 探活 403 回退 preferHls=true：无缝切换 m3u8_native 视频 + 原声高码率 HLS 音轨
      final res = YtDlpQualityParser.extract(
        ytJson,
        videoQuality: VideoQualityPreference.max,
        preferHls: true,
      );
      expect(res.selected?.height, 2160);
      expect(res.selected?.videoUrl, 'https://manifest.googlevideo.com/2160_hls.m3u8');
      expect(res.selected?.audioUrl, 'https://manifest.googlevideo.com/audio_en_orig.m3u8');

      final q1080 = res.qualities.firstWhere((q) => q.height == 1080);
      // 同为 m3u8_native 时仍优先 H.264 (270) 而非 VP9 (614)
      expect(q1080.videoUrl, 'https://manifest.googlevideo.com/1080_avc.m3u8');
      expect(q1080.audioUrl, 'https://manifest.googlevideo.com/audio_en_orig.m3u8');
    });
  });

  group('BilibiliDashParser', () {
    test('extracts DASH qualities with H.264 priority and highest audio', () {
      final data = <String, dynamic>{
        'dash': {
          'audio': [
            {'baseUrl': 'https://b.cdn/a_low.m4s', 'bandwidth': 64000},
            {'baseUrl': 'https://b.cdn/a_hi.m4s', 'bandwidth': 192000},
          ],
          'video': [
            {'baseUrl': 'https://b.cdn/1080_av1.m4s', 'height': 1080, 'codecid': 13, 'bandwidth': 3000000},
            {'baseUrl': 'https://b.cdn/1080_avc.m4s', 'height': 1080, 'codecid': 7, 'bandwidth': 2500000},
            {'baseUrl': 'https://b.cdn/720_avc.m4s', 'height': 720, 'codecid': 7, 'bandwidth': 1200000},
          ],
        },
      };
      final res = BilibiliDashParser.parseDashQualities(
        data,
        videoQuality: VideoQualityPreference.max,
      );
      expect(res.qualities.length, 2);
      expect(res.selected?.label, '1080p');
      expect(res.selected?.videoUrl, 'https://b.cdn/1080_avc.m4s');
      expect(res.selected?.audioUrl, 'https://b.cdn/a_hi.m4s');
    });
  });

  group('All-source multi-quality parsers', () {
    test('PornhubParser extracts all MP4 qualities descending', () {
      final items = [
        {'format': 'mp4', 'quality': '480', 'videoUrl': 'https://ph/480.mp4'},
        {'format': 'mp4', 'quality': '1080', 'videoUrl': 'https://ph/1080.mp4'},
        {'format': 'mp4', 'quality': '720', 'videoUrl': 'https://ph/720.mp4'},
      ];
      final res = PornhubParser.extractMp4Qualities(
        items,
        VideoQualityPreference.hd720,
      );
      expect(res.qualities.map((q) => q.label).toList(), ['1080p', '720p', '480p']);
      expect(res.selected?.label, '720p');
    });

    test('DouyinLiveResolver extracts multi-tier live qualities', () {
      const html = '''
        <title>测试主播 - 抖音直播</title>
        "flv":"https://pull-flv-l1.douyincdn.com/stage/stream-1_or4.flv"
        "flv2":"https://pull-flv-l1.douyincdn.com/stage/stream-1_hd.flv"
        "flv3":"https://pull-flv-l1.douyincdn.com/stage/stream-1_sd.flv"
      ''';
      final parsed = DouyinLiveResolver.parseRoomHtml(html, roomId: '12345');
      expect(parsed, isNotNull);
      expect(parsed!.qualities.map((q) => q.label).toList(), ['原画', '超清', '高清']);
      expect(parsed.activeLabel, '原画');
    });

    test('DouyuLiveResolver parses multirates with qualityKey', () {
      final data = <String, dynamic>{
        'rate': 0,
        'multirates': [
          {'name': '蓝光4M', 'rate': 0, 'bit': 4000},
          {'name': '超清', 'rate': 3, 'bit': 2000},
          {'name': '高清', 'rate': 2, 'bit': 900},
        ],
      };
      final res = DouyuLiveResolver.parseMultirates(
        data,
        'https://dy.cdn/live.flv',
      );
      expect(res.activeLabel, '蓝光4M');
      expect(res.qualities.length, 3);
      expect(res.qualities[0].videoUrl, 'https://dy.cdn/live.flv');
      expect(res.qualities[1].qualityKey, '3');
      expect(res.qualities[1].videoUrl, isNull);
    });

    test('CobaltApiResolver builds request body with quality override', () {
      const resolver = CobaltApiResolver(
        apiUrl: 'https://cobalt.example.com',
        videoQuality: VideoQualityPreference.max,
      );
      final body = resolver.buildRequestBody(
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        qualityOverride: '720',
      );
      expect(body['videoQuality'], '720');
      expect(CobaltApiResolver.standardQualities.length, 5);
    });
  });

  group('ClipboardBannerNotifier & SlotState rotation', () {
    test('dismiss/markHandled prevents duplicate re-detection until forced', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(clipboardBannerProvider.notifier);

      const url = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
      notifier.setDetected(url);
      expect(container.read(clipboardBannerProvider).detectedUrl, url);

      notifier.dismiss();
      expect(container.read(clipboardBannerProvider).detectedUrl, isNull);
      // 同一链接在未 force 时不会反复弹出
      notifier.setDetected(url);
      expect(container.read(clipboardBannerProvider).detectedUrl, isNull);
      // 手动点击检测按钮（force: true）时可再次展示
      notifier.setDetected(url, force: true);
      expect(container.read(clipboardBannerProvider).detectedUrl, url);
    });

    test('SlotState cycles rotation degrees 0 -> 90 -> 180 -> 270 -> 0', () {
      var slot = const SlotState(slotId: 0);
      expect(slot.rotationDegrees, 0);
      slot = slot.copyWith(rotationQuarterTurns: slot.rotationQuarterTurns + 1);
      expect(slot.rotationDegrees, 90);
      slot = slot.copyWith(rotationQuarterTurns: slot.rotationQuarterTurns + 1);
      expect(slot.rotationDegrees, 180);
      slot = slot.copyWith(rotationQuarterTurns: slot.rotationQuarterTurns + 1);
      expect(slot.rotationDegrees, 270);
      slot = slot.copyWith(rotationQuarterTurns: slot.rotationQuarterTurns + 1);
      expect(slot.rotationDegrees, 0);
    });

    testWidgets('PaneGestureFeedback renders long-press 2.0x and double-tap delta', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PaneGestureFeedback(
              isLongPressBoosting: true,
              boostRate: 2.0,
              doubleTapDeltaSeconds: 20,
            ),
          ),
        ),
      );
      expect(find.text('2.0x 快进中'), findsOneWidget);
      expect(find.text('+20s'), findsOneWidget);
    });
  });

  group('PlatformActionsService.buildRevealCommand', () {
    test('Windows splits /select, and path into two args to avoid Documents fallback', () {
      final cmd = PlatformActionsService.buildRevealCommand(
        'C:/Users/Administrator/Desktop/down/some personal update.webm',
        isWindows: true,
        isMacOS: false,
        isLinux: false,
        fileExists: true,
        isDirectory: false,
        parentExists: true,
      );
      expect(cmd, isNotNull);
      expect(cmd!.executable, 'explorer.exe');
      expect(
        cmd.arguments,
        ['/select,', r'C:\Users\Administrator\Desktop\down\some personal update.webm'],
      );
    });

    test('Windows falls back to parent directory when file was deleted', () {
      final cmd = PlatformActionsService.buildRevealCommand(
        r'C:\Users\Administrator\Desktop\down\deleted video.mp4',
        isWindows: true,
        isMacOS: false,
        isLinux: false,
        fileExists: false,
        isDirectory: false,
        parentExists: true,
      );
      expect(cmd, isNotNull);
      expect(cmd!.executable, 'explorer.exe');
      expect(cmd.arguments, [r'C:\Users\Administrator\Desktop\down']);
    });

    test('Linux opens parent dir for file, self for dir, and null if missing', () {
      final fileCmd = PlatformActionsService.buildRevealCommand(
        '/home/user/Downloads/some personal update.webm',
        isWindows: false,
        isMacOS: false,
        isLinux: true,
        fileExists: true,
        isDirectory: false,
        parentExists: true,
      );
      expect(fileCmd?.executable, 'xdg-open');
      expect(fileCmd?.arguments, ['/home/user/Downloads']);

      final dirCmd = PlatformActionsService.buildRevealCommand(
        '/home/user/Downloads',
        isWindows: false,
        isMacOS: false,
        isLinux: true,
        fileExists: false,
        isDirectory: true,
        parentExists: true,
      );
      expect(dirCmd?.arguments, ['/home/user/Downloads']);

      final missingCmd = PlatformActionsService.buildRevealCommand(
        '/nonexistent/dir/file.mp4',
        isWindows: false,
        isMacOS: false,
        isLinux: true,
        fileExists: false,
        isDirectory: false,
        parentExists: false,
      );
      expect(missingCmd, isNull);
    });

    test('macOS uses open -R for existing file and parent dir fallback when deleted', () {
      final fileCmd = PlatformActionsService.buildRevealCommand(
        '/Users/me/Downloads/some personal update.webm',
        isWindows: false,
        isMacOS: true,
        isLinux: false,
        fileExists: true,
        isDirectory: false,
        parentExists: true,
      );
      expect(fileCmd?.executable, 'open');
      expect(fileCmd?.arguments, ['-R', '/Users/me/Downloads/some personal update.webm']);

      final fallbackCmd = PlatformActionsService.buildRevealCommand(
        '/Users/me/Downloads/deleted.webm',
        isWindows: false,
        isMacOS: true,
        isLinux: false,
        fileExists: false,
        isDirectory: false,
        parentExists: true,
      );
      expect(fallbackCmd?.arguments, ['/Users/me/Downloads']);
    });
  });

  group('Round-3/4 hardening: Douyin filterReason & Stage-C fallback exclusion', () {
    test('DouyinResolver.parseSharePageDetail reports filter_reason for private videos', () {
      const html = '''
        <script>window._ROUTER_DATA = {"loaderData":{"video_(id)/page":{"videoInfoRes":{"item_list":[],"filter_list":[{"aweme_id":"123","filter_reason":"status_audit_self_see","detail_msg":""}]}}}}</script>
      ''';
      final detail = DouyinResolver.parseSharePageDetail(html);
      expect(detail.url, isNull);
      expect(detail.filterReason, 'status_audit_self_see');
    });

    test('extractVideoUrlFromText recognizes Bilibili bangumi ep/ss and rejects plain pages', () {
      expect(
        extractVideoUrlFromText('https://www.bilibili.com/bangumi/play/ep285051'),
        'https://www.bilibili.com/bangumi/play/ep285051',
      );
      expect(
        extractVideoUrlFromText('https://www.bilibili.com/bangumi/play/ss28505'),
        'https://www.bilibili.com/bangumi/play/ss28505',
      );
      expect(
        extractVideoUrlFromText('https://www.bilibili.com/'),
        isNull,
      );
    });

    test('YtDlpResolver.normalizeTargetUrl converts Douyin discover?modal_id to /video/<id>', () {
      expect(
        YtDlpResolver.normalizeTargetUrl(
          'https://www.douyin.com/discover?modal_id=7159502929156705567',
        ),
        'https://www.douyin.com/video/7159502929156705567',
      );
      expect(
        YtDlpResolver.normalizeTargetUrl(
          'https://www.youtube.com/watch?v=Sa5i1CCaZ34',
        ),
        'https://www.youtube.com/watch?v=Sa5i1CCaZ34',
      );
    });

    test('WebVideoResolver skips excluded resolver and attaches resolverName', () async {
      final primary = _FakeResolver('Primary', 'https://bad.cdn/403.mp4');
      final backup = _FakeResolver('Backup', 'https://good.cdn/200.mp4');
      final chain = WebVideoResolver(
        resolvers: [primary],
        fallbackResolvers: [backup],
      );

      final first = await chain.resolve('https://example.com/v/1');
      expect(first.resolverName, 'Primary');
      expect(first.url, 'https://bad.cdn/403.mp4');
      expect(
        chain.hasAlternateResolver(
          'https://example.com/v/1',
          excludeResolvers: {'Primary'},
        ),
        isTrue,
      );

      final second = await chain.resolve(
        'https://example.com/v/1',
        excludeResolvers: {'Primary'},
      );
      expect(second.resolverName, 'Backup');
      expect(second.url, 'https://good.cdn/200.mp4');
      expect(
        chain.hasAlternateResolver(
          'https://example.com/v/1',
          excludeResolvers: {'Primary', 'Backup'},
        ),
        isFalse,
      );
    });
  });

  group('DownloadService resume & retry', () {
    setUp(() {
      HttpOverrides.global = null;
    });

    test('auto-retries with Range 206 resume after mid-stream disconnect', () async {
      final payload = List<int>.generate(8192, (i) => i % 251);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var reqCount = 0;
      String? secondRangeHeader;
      server.listen((req) async {
        reqCount += 1;
        if (reqCount == 1) {
          // 模拟下载到一半连接异常中断（先写响应头 + 前 4096B，不足 contentLength=8192B 后直接断开 TCP）
          final socket = await req.response.detachSocket(writeHeaders: false);
          socket.write(
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: video/mp4\r\n'
            'Content-Length: ${payload.length}\r\n'
            'Connection: close\r\n\r\n',
          );
          socket.add(payload.sublist(0, 4096));
          await socket.flush();
          await Future<void>.delayed(const Duration(milliseconds: 30));
          socket.destroy();
          return;
        }
        secondRangeHeader = req.headers.value(HttpHeaders.rangeHeader);
        final start = secondRangeHeader == 'bytes=4096-' ? 4096 : 0;
        req.response.statusCode =
            start > 0 ? HttpStatus.partialContent : HttpStatus.ok;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-${payload.length - 1}/${payload.length}',
        );
        req.response.headers.contentLength = payload.length - start;
        req.response.add(payload.sublist(start));
        await req.response.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('ssp_dl_retry_');
      try {
        var retryCalls = 0;
        final savedPath = await DownloadService().downloadToFile(
          url: 'http://127.0.0.1:${server.port}/clip.mp4',
          preferredTitle: 'resume_test',
          customDirectory: tempDir.path,
          followSystemProxy: false,
          maxAutoRetries: 2,
          baseRetryDelay: const Duration(milliseconds: 20),
          cancelToken: DownloadCancelToken(),
          onRetry: (_, _, _) => retryCalls += 1,
          onProgress: (_, _) {},
        );
        expect(reqCount, 2);
        expect(retryCalls, 1);
        expect(secondRangeHeader, 'bytes=4096-');
        expect(File(savedPath).readAsBytesSync(), payload);
      } finally {
        await server.close(force: true);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      }
    });

    test('refreshes expired 403 URL via onRefreshSource and completes download', () async {
      final payload = List<int>.generate(2048, (i) => (i * 7) % 256);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/expired.mp4') {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('ssp_dl_403_');
      try {
        var refreshed = false;
        final savedPath = await DownloadService().downloadToFile(
          url: 'http://127.0.0.1:${server.port}/expired.mp4',
          preferredTitle: 'refresh_test',
          customDirectory: tempDir.path,
          followSystemProxy: false,
          maxAutoRetries: 1,
          baseRetryDelay: const Duration(milliseconds: 10),
          onRefreshSource: () async {
            refreshed = true;
            return (
              url: 'http://127.0.0.1:${server.port}/fresh.mp4',
              httpHeaders: const <String, String>{},
            );
          },
          cancelToken: DownloadCancelToken(),
          onProgress: (_, _) {},
        );
        expect(refreshed, isTrue);
        expect(File(savedPath).readAsBytesSync(), payload);
      } finally {
        await server.close(force: true);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      }
    });
  });

  group('Direct media URL bypass (Cobalt / yt-dlp anti-hijack)', () {
    setUp(() {
      HttpOverrides.global = null;
    });

    test('isDirectMediaUrl recognizes public /api/adult/stream & /stream paths', () {
      expect(
        ResolverHttpHelper.isDirectMediaUrl(
          Uri.parse(
            'https://finder.theysh.cn/api/adult/stream?rel=movies%2FADN-821.mp4&pt=abc&q=720p',
          ),
        ),
        isTrue,
      );
      expect(
        ResolverHttpHelper.isDirectMediaUrl(
          Uri.parse('https://media.example.com/custom/stream?id=42'),
        ),
        isTrue,
      );
      expect(
        ResolverHttpHelper.isDirectMediaUrl(
          Uri.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        ),
        isFalse,
      );
      // 剪贴板识别同样应命中 /api/adult/stream 等无后缀直链
      expect(
        extractVideoUrlFromText(
          '链接：https://finder.theysh.cn/api/adult/stream?rel=movies%2FADN-821.mp4&pt=abc&q=720p',
        ),
        'https://finder.theysh.cn/api/adult/stream?rel=movies%2FADN-821.mp4&pt=abc&q=720p',
      );
    });

    test('WebVideoResolver bypasses fallback resolver when HEAD returns video/mp4', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('video', 'mp4');
        await req.response.close();
      });
      try {
        final rawUrl = 'http://127.0.0.1:${server.port}/opaque-play-endpoint?id=99';
        final chain = WebVideoResolver(
          resolvers: const [],
          fallbackResolvers: const [
            _FakeResolver('Cobalt', 'https://should-not-be-called.invalid/x.mp4'),
          ],
        );
        final resolved = await chain.resolve(rawUrl);
        expect(resolved.url, rawUrl);
        expect(resolved.resolverName, isNull);
      } finally {
        await server.close(force: true);
      }
    });
  });

  group('LayoutNotifier shrink compaction', () {
    test('3-pane [empty, media, media] -> 2-pane keeps [1, 2] in visual order', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(layoutProvider.notifier);

      notifier.setLayoutType(SplitLayoutType.threeEqual);
      expect(container.read(layoutProvider).visibleSlotIds, [0, 1, 2]);

      notifier.setLayoutType(
        SplitLayoutType.twoEqual,
        occupiedSlotIds: {1, 2},
      );
      expect(container.read(layoutProvider).visibleSlotIds, [1, 2]);
      expect(container.read(layoutProvider).layoutSlotIds, [1, 2]);
    });

    test('preserves swapped visual order [2, 1, 0] -> 2-pane keeps [2, 1]', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(layoutProvider.notifier);

      notifier.setLayoutType(SplitLayoutType.threeEqual);
      notifier.swapSlots(0, 2);
      expect(container.read(layoutProvider).visibleSlotIds, [2, 1, 0]);

      notifier.setLayoutType(
        SplitLayoutType.twoEqual,
        occupiedSlotIds: {1, 2},
      );
      expect(container.read(layoutProvider).visibleSlotIds, [2, 1]);
    });

    test('3-pane all occupied -> 2-pane keeps first 2 and drops 3rd', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(layoutProvider.notifier);

      notifier.setLayoutType(SplitLayoutType.threeEqual);
      notifier.setLayoutType(
        SplitLayoutType.twoEqual,
        occupiedSlotIds: {0, 1, 2},
      );
      expect(container.read(layoutProvider).visibleSlotIds, [0, 1]);
    });

    test('4-pane customGrid -> 2-pane customGrid remaps cells to occupied [2, 3]', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(layoutProvider.notifier);

      notifier.applyCustomGrid(
        rows: 2,
        columns: 2,
        cells: GridCellSpec.uniform(rows: 2, columns: 2),
      );
      notifier.applyCustomGrid(
        rows: 1,
        columns: 2,
        cells: GridCellSpec.uniform(rows: 1, columns: 2),
        occupiedSlotIds: {2, 3},
      );
      expect(container.read(layoutProvider).visibleSlotIds, [2, 3]);
    });

    test('single-slot fullscreen keeps layoutSlotIds unchanged', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(layoutProvider.notifier);

      notifier.setLayoutType(SplitLayoutType.threeEqual);
      notifier.toggleFullscreen(1);
      expect(container.read(layoutProvider).visibleSlotIds, [1]);
      expect(container.read(layoutProvider).layoutSlotIds, [0, 1, 2]);
    });
  });
}

class _FakeResolver implements VideoSourceResolver {
  const _FakeResolver(this.name, this.streamUrl);

  @override
  final String name;
  final String streamUrl;

  @override
  bool canResolve(String url) => url.contains('example.com/v/');

  @override
  String? summarize(String url) => name;

  @override
  Future<ResolvedMedia> resolve(String url) async =>
      ResolvedMedia(url: streamUrl, title: name);
}
