import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 移动端屏幕方向锁定模式
enum OrientationLockMode {
  auto,
  landscape,
  portrait;

  String get label => switch (this) {
        OrientationLockMode.auto => '跟随系统',
        OrientationLockMode.landscape => '锁定横屏',
        OrientationLockMode.portrait => '锁定竖屏',
      };

  OrientationLockMode get next => switch (this) {
        OrientationLockMode.auto => OrientationLockMode.landscape,
        OrientationLockMode.landscape => OrientationLockMode.portrait,
        OrientationLockMode.portrait => OrientationLockMode.auto,
      };
}

/// 平台差异化系统能力统一封装（隔离平台判定，避免污染业务与 UI 层）
abstract final class PlatformActionsService {
  static bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static bool get isMobile =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// 解析跨平台安全的应用缓存子目录（桌面端用户目录、iOS Library/Caches、Android 临时目录）
  static Directory resolveCacheSubdirectory(String folderName) {
    if (isDesktop) {
      final home =
          Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return Directory(
          '$home${Platform.pathSeparator}.split_screen_player${Platform.pathSeparator}$folderName',
        );
      }
    }
    if (!kIsWeb && Platform.isIOS) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return Directory(
          '$home${Platform.pathSeparator}Library${Platform.pathSeparator}Caches${Platform.pathSeparator}$folderName',
        );
      }
    }
    return Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}SplitScreenPlayer${Platform.pathSeparator}$folderName',
    );
  }

  /// 移动端切换屏幕方向锁定
  static Future<void> applyOrientationLock(OrientationLockMode mode) async {
    if (!isMobile) return;
    final orientations = switch (mode) {
      OrientationLockMode.auto => const <DeviceOrientation>[],
      OrientationLockMode.landscape => const <DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      OrientationLockMode.portrait => const <DeviceOrientation>[
          DeviceOrientation.portraitUp,
        ],
    };
    await SystemChrome.setPreferredOrientations(orientations);
  }

  /// 桌面端在系统文件管理器中定位并选中指定文件
  static Future<bool> revealFileInFolder(String filePath) async {
    if (!isDesktop || filePath.isEmpty) return false;
    try {
      if (Platform.isWindows) {
        await Process.start(
          'explorer.exe',
          ['/select,$filePath'],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start(
          'open',
          ['-R', filePath],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isLinux) {
        final parent = File(filePath).parent.path;
        await Process.start(
          'xdg-open',
          [parent],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }
}
