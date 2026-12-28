import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:split_screen_player/app.dart';
import 'package:split_screen_player/core/models/app_settings.dart';
import 'package:split_screen_player/core/models/app_update_info.dart';
import 'package:split_screen_player/core/services/app_update_service.dart';
import 'package:split_screen_player/core/services/download_service.dart';
import 'package:split_screen_player/core/services/storage_service.dart';
import 'package:split_screen_player/providers/settings_provider.dart';
import 'package:split_screen_player/providers/update_provider.dart';

class _PassthroughHttpOverrides extends HttpOverrides {}

class _MockGitHubReleaseServer {
  late final HttpServer _server;

  int directHeadStatus = HttpStatus.ok;
  int directGetStatus = HttpStatus.ok;
  int mirrorGetStatus = HttpStatus.ok;
  int directHeadDelayMs = 0;
  int mirrorAssetStatus = HttpStatus.ok;
  int directAssetStatus = HttpStatus.ok;
  String releaseTag = 'v1.2.0';
  String releaseBody = '## 新版本亮点\n- 新增自动更新检查与镜像回退';

  final List<String> requestLog = [];

  String get baseUrl => 'http://127.0.0.1:${_server.port}';
  String get mirrorBaseUrl => '$baseUrl/mirror';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
  }

  Future<void> close() => _server.close(force: true);

  void reset({
    int directHeadStatus = HttpStatus.ok,
    int directGetStatus = HttpStatus.ok,
    int mirrorGetStatus = HttpStatus.ok,
    int directHeadDelayMs = 0,
    int mirrorAssetStatus = HttpStatus.ok,
    int directAssetStatus = HttpStatus.ok,
    String releaseTag = 'v1.2.0',
  }) {
    this.directHeadStatus = directHeadStatus;
    this.directGetStatus = directGetStatus;
    this.mirrorGetStatus = mirrorGetStatus;
    this.directHeadDelayMs = directHeadDelayMs;
    this.mirrorAssetStatus = mirrorAssetStatus;
    this.directAssetStatus = directAssetStatus;
    this.releaseTag = releaseTag;
    requestLog.clear();
  }

  Map<String, dynamic> _releasePayload() => {
        'tag_name': releaseTag,
        'body': releaseBody,
        'html_url': 'https://github.com/THEysh/SplitScreenPlayer/releases/tag/$releaseTag',
        'published_at': '2026-12-28T12:00:00Z',
        'assets': [
          {
            'name': 'SplitScreenPlayer-$releaseTag-windows-x64.zip',
            'browser_download_url': '$baseUrl/downloads/win.zip',
            'size': 2048,
          },
          {
            'name': 'SplitScreenPlayer-$releaseTag-android-release.apk',
            'browser_download_url': '$baseUrl/downloads/app.apk',
            'size': 2048,
          },
          {
            'name': 'SplitScreenPlayer-$releaseTag-ios-unsigned.ipa',
            'browser_download_url': '$baseUrl/downloads/app.ipa',
            'size': 2048,
          },
        ],
      };

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    requestLog.add('${req.method} $path');

    // Direct API endpoint
    if (path == '/repos/THEysh/SplitScreenPlayer/releases/latest') {
      if (req.method == 'HEAD') {
        if (directHeadDelayMs > 0) {
          await Future<void>.delayed(Duration(milliseconds: directHeadDelayMs));
        }
        req.response.statusCode = directHeadStatus;
        await req.response.close();
        return;
      }
      req.response.statusCode = directGetStatus;
      if (directGetStatus == HttpStatus.ok) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(_releasePayload()));
      }
      await req.response.close();
      return;
    }

    // Mirror API endpoint
    if (path.startsWith('/mirror/') && path.endsWith('/releases/latest')) {
      req.response.statusCode = mirrorGetStatus;
      if (mirrorGetStatus == HttpStatus.ok) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(_releasePayload()));
      }
      await req.response.close();
      return;
    }

    // Mirror asset download
    if (path.startsWith('/mirror/') && path.contains('/downloads/')) {
      req.response.statusCode = mirrorAssetStatus;
      if (mirrorAssetStatus == HttpStatus.ok) {
        final bytes = List<int>.filled(2048, 0x4D); // 'M'
        req.response.contentLength = bytes.length;
        req.response.add(bytes);
      }
      await req.response.close();
      return;
    }

    // Direct asset download
    if (path.startsWith('/downloads/')) {
      req.response.statusCode = directAssetStatus;
      if (directAssetStatus == HttpStatus.ok) {
        final bytes = List<int>.filled(2048, 0x44); // 'D'
        req.response.contentLength = bytes.length;
        req.response.add(bytes);
      }
      await req.response.close();
      return;
    }

    req.response.statusCode = HttpStatus.notFound;
    await req.response.close();
  }
}

void main() {
  late _MockGitHubReleaseServer server;
  HttpOverrides? previousHttpOverrides;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = _PassthroughHttpOverrides();
    server = _MockGitHubReleaseServer();
    await server.start();
  });

  tearDownAll(() async {
    await server.close();
    HttpOverrides.global = previousHttpOverrides;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'SplitScreenPlayer',
      packageName: 'com.splitscreen.split_screen_player',
      version: '1.1.0',
      buildNumber: '2',
      buildSignature: '',
    );
    server.reset();
  });

  group('UP-1: SemVer 语义化版本解析与比较', () {
    test('正确解析 v 前缀、build 号、预发布标签并执行严格大小比较', () {
      final v100 = SemVer.parse('v1.0.0');
      final v110 = SemVer.parse('1.1.0+2');
      final v120Beta1 = SemVer.parse('v1.2.0-beta.1');
      final v120Beta2 = SemVer.parse('v1.2.0-beta.2');
      final v120Rc1 = SemVer.parse('v1.2.0-rc.1');
      final v120 = SemVer.parse('v1.2.0');

      expect(v110 > v100, isTrue);
      expect(v120Beta1 > v110, isTrue);
      expect(v120Beta2 > v120Beta1, isTrue);
      expect(v120Rc1 > v120Beta2, isTrue);
      expect(v120 > v120Rc1, isTrue);
      expect(SemVer.parse('1.1.0+2').compareTo(SemVer.parse('1.1.0+9')), 0);
      expect(v110.displayVersion, 'v1.1.0 (build 2)');

      expect(SemVer.tryParse('not-a-version'), isNull);
      expect(() => SemVer.parse('bad'), throwsFormatException);
    });
  });

  group('UP-2: 镜像地址拼装、三端产物匹配与设置持久化', () {
    test('支持前缀代理与 {url} 模板，并按 Windows/Android/iOS 精准匹配资产', () {
      expect(
        AppUpdateService.buildMirrorUrl(
          'https://api.github.com/repos/a/b/releases/latest',
          'https://ghfast.top/',
        ),
        'https://ghfast.top/https://api.github.com/repos/a/b/releases/latest',
      );
      expect(
        AppUpdateService.buildMirrorUrl(
          'https://github.com/a/b/file.apk',
          'https://mirror.local/proxy?u={url}',
        ),
        'https://mirror.local/proxy?u=https://github.com/a/b/file.apk',
      );

      const assets = [
        ReleaseAsset(name: 'App-windows-x64.zip', downloadUrl: 'u1', sizeBytes: 10),
        ReleaseAsset(name: 'App-android-release.apk', downloadUrl: 'u2', sizeBytes: 10),
        ReleaseAsset(name: 'App-ios-unsigned.ipa', downloadUrl: 'u3', sizeBytes: 10),
      ];
      expect(
        AppUpdateService.matchAssetForPlatform(assets, 'windows')?.name,
        'App-windows-x64.zip',
      );
      expect(
        AppUpdateService.matchAssetForPlatform(assets, 'android')?.name,
        'App-android-release.apk',
      );
      expect(
        AppUpdateService.matchAssetForPlatform(assets, 'ios')?.name,
        'App-ios-unsigned.ipa',
      );
    });

    test('更新源配置（镜像地址、探测超时、探测方式）完整持久化与恢复', () async {
      final storage = StorageService();
      await storage.saveSettings(
        const AppSettings(
          updateMirrorBaseUrl: 'https://mirror.example.com',
          updateProbeTimeoutMs: 5000,
          updateProbeMode: UpdateProbeMode.get,
        ),
      );
      final loaded = await storage.loadSettings();
      expect(loaded.updateMirrorBaseUrl, 'https://mirror.example.com');
      expect(loaded.updateProbeTimeoutMs, 5000);
      expect(loaded.updateProbeMode, UpdateProbeMode.get);
    });
  });

  group('UP-3: 网络自适应探测与「直连 ↔ 镜像」双向回退链', () {
    final service = AppUpdateService();
    const currentV110 = SemVer(major: 1, minor: 1, patch: 0, buildNumber: 2);

    AppUpdateConfig buildConfig({
      int probeTimeoutMs = 1500,
      UpdateProbeMode probeMode = UpdateProbeMode.head,
    }) =>
        AppUpdateConfig(
          directApiBaseUrl: server.baseUrl,
          mirrorBaseUrl: server.mirrorBaseUrl,
          probeTimeoutMs: probeTimeoutMs,
          probeMode: probeMode,
        );

    test('场景 A：GitHub 直连正常 -> 优先走直连并记录延迟，正确识别有更新 / 已是最新', () async {
      final info = await service.checkForUpdates(
        currentVersion: currentV110,
        config: buildConfig(),
        targetPlatformOverride: 'windows',
      );
      expect(info.routeUsed, UpdateRoute.direct);
      expect(info.fallbackTriggered, isFalse);
      expect(info.probeLatencyMs, isNotNull);
      expect(info.hasUpdate, isTrue);
      expect(info.platformAsset?.name, endsWith('.zip'));

      server.reset(releaseTag: 'v1.1.0');
      final upToDate = await service.checkForUpdates(
        currentVersion: currentV110,
        config: buildConfig(),
        targetPlatformOverride: 'android',
      );
      expect(upToDate.hasUpdate, isFalse);
      expect(upToDate.platformAsset?.name, endsWith('.apk'));
    });

    test('场景 B：GitHub 直连超时 -> 自动切换镜像源成功', () async {
      server.reset(directHeadDelayMs: 600);
      final info = await service.checkForUpdates(
        currentVersion: currentV110,
        config: buildConfig(probeTimeoutMs: 120),
        targetPlatformOverride: 'ios',
      );
      expect(info.routeUsed, UpdateRoute.mirror);
      expect(info.fallbackTriggered, isFalse);
      expect(info.hasUpdate, isTrue);
      expect(info.platformAsset?.name, endsWith('.ipa'));
    });

    test('场景 C：直连探测通过但直连 GET 失败 -> 自动回退至镜像源', () async {
      server.reset(
        directHeadStatus: HttpStatus.ok,
        directGetStatus: HttpStatus.badGateway,
        mirrorGetStatus: HttpStatus.ok,
      );
      final info = await service.checkForUpdates(
        currentVersion: currentV110,
        config: buildConfig(),
      );
      expect(info.routeUsed, UpdateRoute.mirror);
      expect(info.fallbackTriggered, isTrue);
    });

    test('场景 D：直连探测不可用先走镜像，镜像失败 -> 自动回退至直连成功', () async {
      server.reset(
        directHeadStatus: HttpStatus.serviceUnavailable,
        mirrorGetStatus: HttpStatus.badGateway,
        directGetStatus: HttpStatus.ok,
      );
      final info = await service.checkForUpdates(
        currentVersion: currentV110,
        config: buildConfig(),
      );
      expect(info.routeUsed, UpdateRoute.direct);
      expect(info.fallbackTriggered, isTrue);
    });

    test('场景 E：直连与镜像双双失败或 tag 非法 -> 抛出清晰中文错误', () async {
      server.reset(
        directHeadStatus: HttpStatus.serviceUnavailable,
        directGetStatus: HttpStatus.serviceUnavailable,
        mirrorGetStatus: HttpStatus.badGateway,
      );
      await expectLater(
        service.checkForUpdates(
          currentVersion: currentV110,
          config: buildConfig(),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('直连与镜像均不可用'),
          ),
        ),
      );

      server.reset(releaseTag: 'invalid-tag');
      await expectLater(
        service.checkForUpdates(
          currentVersion: currentV110,
          config: buildConfig(),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('无法解析语义化版本号'),
          ),
        ),
      );
    });
  });

  group('UP-4: 产物下载、镜像失败回退直连与取消清理', () {
    test('镜像下载 502 时自动回退直连下载并校验完整字节与进度回调', () async {
      server.reset(
        mirrorAssetStatus: HttpStatus.badGateway,
        directAssetStatus: HttpStatus.ok,
      );
      final tempDir = await Directory.systemTemp.createTemp('ssp_upd_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final service = AppUpdateService();
      final asset = ReleaseAsset(
        name: 'SplitScreenPlayer-v1.2.0-windows-x64.zip',
        downloadUrl: '${server.baseUrl}/downloads/win.zip',
        sizeBytes: 2048,
      );

      var lastReceived = 0;
      final res = await service.downloadAsset(
        asset: asset,
        config: AppUpdateConfig(
          directApiBaseUrl: server.baseUrl,
          mirrorBaseUrl: server.mirrorBaseUrl,
        ),
        preferredRoute: UpdateRoute.mirror,
        targetDirectoryOverride: tempDir,
        onProgress: (received, _) => lastReceived = received,
      );

      expect(res.routeUsed, UpdateRoute.direct);
      expect(lastReceived, 2048);
      final file = File(res.filePath);
      expect(file.existsSync(), isTrue);
      expect(file.lengthSync(), 2048);
    });

    test('取消下载不会残留损坏文件或 .part 临时文件', () async {
      final tempDir = await Directory.systemTemp.createTemp('ssp_upd_cancel_');
      addTearDown(() => tempDir.delete(recursive: true));

      final token = DownloadCancelToken()..cancel();
      final service = AppUpdateService();
      final asset = ReleaseAsset(
        name: 'test.apk',
        downloadUrl: '${server.baseUrl}/downloads/app.apk',
        sizeBytes: 2048,
      );

      await expectLater(
        service.downloadAsset(
          asset: asset,
          config: AppUpdateConfig(
            directApiBaseUrl: server.baseUrl,
            mirrorBaseUrl: server.mirrorBaseUrl,
          ),
          preferredRoute: UpdateRoute.direct,
          cancelToken: token,
          targetDirectoryOverride: tempDir,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(tempDir.listSync(), isEmpty);
    });
  });

  group('UP-5: 设置页 UI 与 UpdateNotifier 状态机闭环', () {
    testWidgets('设置页展示真实版本号、可保存更新源设置并驱动完整状态机', (tester) async {
      tester.view.physicalSize = const Size(1280, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fakeService = _FakeUpdateService();
      final container = ProviderContainer(
        overrides: [
          appUpdateServiceProvider.overrideWithValue(fakeService),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SplitScreenPlayerApp(),
        ),
      );
      await tester.pumpAndSettle();

      // 进入设置页并滚动到「版本与更新」卡片
      await tester.tap(find.byTooltip('设置与常用视频源'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('版本与更新'), 200);
      await tester.ensureVisible(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('当前版本：v1.1.0 (build 2)'), findsOneWidget);

      // 测试「更新源设置」弹窗持久化
      await tester.tap(find.text('更新源设置'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.first, 'https://custom-mirror.example');
      await tester.enterText(fields.last, '4500');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(
        container.read(settingsProvider).updateMirrorBaseUrl,
        'https://custom-mirror.example',
      );
      expect(container.read(settingsProvider).updateProbeTimeoutMs, 4500);

      // 点击「检查更新」-> 发现新版本 -> 显示 Release Notes 与下载按钮
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.textContaining('发现新版本：v1.2.0'), findsOneWidget);
      expect(find.textContaining('镜像源'), findsWidgets);

      // 点击「下载更新」-> 进入 readyToInstall 状态
      await tester.ensureVisible(find.textContaining('下载更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('下载更新'));
      await tester.pumpAndSettle();
      expect(find.text('立即安装 / 打开包'), findsOneWidget);
    });
  });
}

class _FakeUpdateService extends AppUpdateService {
  @override
  Future<SemVer> getCurrentVersion() async =>
      const SemVer(major: 1, minor: 1, patch: 0, buildNumber: 2);

  @override
  Future<AppUpdateInfo> checkForUpdates({
    required SemVer currentVersion,
    required AppUpdateConfig config,
    String? targetPlatformOverride,
  }) async {
    return AppUpdateInfo(
      tagName: 'v1.2.0',
      latestVersion: const SemVer(major: 1, minor: 2, patch: 0),
      currentVersion: currentVersion,
      releaseNotes: '- 镜像自适应更新测试',
      htmlUrl: 'https://github.com/THEysh/SplitScreenPlayer/releases/tag/v1.2.0',
      assets: const [
        ReleaseAsset(
          name: 'SplitScreenPlayer-v1.2.0-windows-x64.zip',
          downloadUrl: 'https://example.com/win.zip',
          sizeBytes: 4096,
        ),
      ],
      routeUsed: UpdateRoute.mirror,
      fallbackTriggered: true,
      platformAsset: const ReleaseAsset(
        name: 'SplitScreenPlayer-v1.2.0-windows-x64.zip',
        downloadUrl: 'https://example.com/win.zip',
        sizeBytes: 4096,
      ),
    );
  }

  @override
  Future<({String filePath, UpdateRoute routeUsed})> downloadAsset({
    required ReleaseAsset asset,
    required AppUpdateConfig config,
    required UpdateRoute preferredRoute,
    DownloadCancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
    Directory? targetDirectoryOverride,
  }) async {
    onProgress?.call(4096, 4096);
    return (filePath: r'C:\temp\fake_update.zip', routeUsed: UpdateRoute.mirror);
  }
}
