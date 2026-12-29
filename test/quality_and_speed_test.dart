import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:split_screen_player/core/models/media_quality_option.dart';
import 'package:split_screen_player/core/models/slot_state.dart';
import 'package:split_screen_player/core/models/video_quality.dart';
import 'package:split_screen_player/features/controls/pane_gesture_feedback.dart';
import 'package:split_screen_player/providers/clipboard_banner_provider.dart';
import 'package:split_screen_player/core/services/resolvers/bilibili_dash_parser.dart';
import 'package:split_screen_player/core/services/resolvers/cobalt_api_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/douyin_live_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/douyu_live_resolver.dart';
import 'package:split_screen_player/core/services/resolvers/pornhub_parser.dart';
import 'package:split_screen_player/core/services/resolvers/yt_dlp_quality_parser.dart';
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
}
