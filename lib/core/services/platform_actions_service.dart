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

  static const MethodChannel _mobileAudioChannel =
      MethodChannel('split_screen_player/audio');

  /// 移动端（iOS / Android）切后台保持播放前：
  /// - iOS 激活独占 AVAudioSession + 写入锁屏 NowPlaying 元数据
  /// - Android 启动 mediaPlayback 前台服务与常驻通知防杀后台
  static Future<void> prepareMobileBackgroundAudio({
    required String title,
  }) async {
    if (!isMobile) return;
    try {
      await _mobileAudioChannel.invokeMethod<bool>(
        'prepareBackgroundAudio',
        {'title': title},
      );
    } catch (_) {
      // 测试环境或非原生容器忽略
    }
  }

  /// 移动端回到前台后停止后台通知 / 清理临时锁屏元数据
  static Future<void> clearMobileBackgroundAudio() async {
    if (!isMobile) return;
    try {
      await _mobileAudioChannel.invokeMethod<bool>('clearBackgroundAudio');
    } catch (_) {
      // 测试环境或非原生容器忽略
    }
  }

  /// 监听 iOS 锁屏 / 控制中心播放暂停远程指令
  static void setRemoteAudioCommandHandler(
    Future<void> Function(String command)? handler,
  ) {
    if (kIsWeb || !Platform.isIOS) return;
    _mobileAudioChannel.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              if (call.method == 'onRemoteCommand' &&
                  call.arguments is String) {
                await handler(call.arguments as String);
              }
            },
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

  /// 构造各桌面平台「定位文件 / 打开目录」命令与参数（纯函数便于跨平台单测）
  ///
  /// Windows 关键点：不能把 `'/select,$path'` 合并成单个参数，否则路径含空格时
  /// Dart 会将其整体加引号成 `"/select,C:\..."`，`explorer.exe` 无法识别并会
  /// 静默回退打开 `Documents`；必须拆成 `['/select,', normalizedPath]` 两个参数。
  static ({String executable, List<String> arguments})? buildRevealCommand(
    String rawPath, {
    required bool isWindows,
    required bool isMacOS,
    required bool isLinux,
    required bool fileExists,
    required bool isDirectory,
    required bool parentExists,
    String? parentPathOverride,
  }) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return null;

    if (isWindows) {
      final normalized = trimmed.replaceAll('/', '\\');
      final parent = (parentPathOverride ?? _parentDir(normalized, '\\'))
          .replaceAll('/', '\\');
      if (isDirectory) {
        return (executable: 'explorer.exe', arguments: [normalized]);
      }
      if (fileExists) {
        return (executable: 'explorer.exe', arguments: ['/select,', normalized]);
      }
      if (parentExists && parent.isNotEmpty) {
        return (executable: 'explorer.exe', arguments: [parent]);
      }
      return null;
    }

    final parent = parentPathOverride ?? _parentDir(trimmed, '/');
    if (isMacOS) {
      if (isDirectory) {
        return (executable: 'open', arguments: [trimmed]);
      }
      if (fileExists) {
        return (executable: 'open', arguments: ['-R', trimmed]);
      }
      if (parentExists && parent.isNotEmpty) {
        return (executable: 'open', arguments: [parent]);
      }
      return null;
    }

    if (isLinux) {
      if (isDirectory) {
        return (executable: 'xdg-open', arguments: [trimmed]);
      }
      if (parentExists && parent.isNotEmpty) {
        return (executable: 'xdg-open', arguments: [parent]);
      }
      return null;
    }

    return null;
  }

  static String _parentDir(String path, String sep) {
    final cleaned = path.endsWith(sep) && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    final idx = cleaned.lastIndexOf(sep);
    if (idx <= 0) return '';
    return cleaned.substring(0, idx);
  }

  /// 桌面端在系统文件管理器中定位并选中指定文件（若文件已移除则回退打开其所在目录）
  static Future<bool> revealFileInFolder(String filePath) async {
    if (!isDesktop || filePath.trim().isEmpty) return false;
    try {
      final normalized = Platform.isWindows
          ? filePath.trim().replaceAll('/', '\\')
          : filePath.trim();
      final isDir = Directory(normalized).existsSync();
      final fileExists = !isDir && File(normalized).existsSync();
      final parentDir = File(normalized).parent;
      final parentExists = parentDir.existsSync();
      final cmd = buildRevealCommand(
        normalized,
        isWindows: Platform.isWindows,
        isMacOS: Platform.isMacOS,
        isLinux: Platform.isLinux,
        fileExists: fileExists,
        isDirectory: isDir,
        parentExists: parentExists,
        parentPathOverride: parentDir.path,
      );
      if (cmd == null) return false;
      await Process.start(
        cmd.executable,
        cmd.arguments,
        mode: ProcessStartMode.detached,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
