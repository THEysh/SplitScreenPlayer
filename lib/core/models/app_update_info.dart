/// 更新线路类型：GitHub 直连 vs 镜像加速源
enum UpdateRoute {
  direct,
  mirror;

  String get label => switch (this) {
        UpdateRoute.direct => 'GitHub 直连',
        UpdateRoute.mirror => '镜像源',
      };
}

/// 网络可用性探测方式
enum UpdateProbeMode {
  head,
  get;

  String get label => switch (this) {
        UpdateProbeMode.head => 'HEAD（轻量）',
        UpdateProbeMode.get => 'GET（兼容）',
      };

  static UpdateProbeMode fromName(String? value) {
    return UpdateProbeMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => UpdateProbeMode.head,
    );
  }
}

/// 应用内更新状态机
enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  readyToInstall,
  installing,
  error;
}

/// 语义化版本模型（支持 v1.2.3、1.2.3+4、1.2.3-beta.1+5）
class SemVer implements Comparable<SemVer> {
  const SemVer({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease,
    this.buildNumber,
  });

  final int major;
  final int minor;
  final int patch;
  final String? preRelease;
  final int? buildNumber;

  static final RegExp _regex = RegExp(
    r'^[vV]?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?(?:\+(\d+))?$',
  );

  static SemVer? tryParse(String raw) {
    final trimmed = raw.trim();
    final match = _regex.firstMatch(trimmed);
    if (match == null) return null;
    return SemVer(
      major: int.parse(match.group(1)!),
      minor: int.parse(match.group(2)!),
      patch: int.tryParse(match.group(3) ?? '0') ?? 0,
      preRelease: match.group(4),
      buildNumber: match.group(5) != null ? int.tryParse(match.group(5)!) : null,
    );
  }

  static SemVer parse(String raw) {
    final parsed = tryParse(raw);
    if (parsed == null) {
      throw FormatException('无法解析语义化版本号：$raw');
    }
    return parsed;
  }

  String get coreVersion => '$major.$minor.$patch';

  String get displayVersion {
    final base = preRelease != null ? '$coreVersion-$preRelease' : coreVersion;
    return buildNumber != null ? 'v$base (build $buildNumber)' : 'v$base';
  }

  @override
  int compareTo(SemVer other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);

    // 正式版 > 预发布版（1.2.0 > 1.2.0-beta.1）
    final aPre = preRelease;
    final bPre = other.preRelease;
    if (aPre == null && bPre == null) return 0;
    if (aPre == null) return 1;
    if (bPre == null) return -1;

    final aParts = aPre.split('.');
    final bParts = bPre.split('.');
    final len = aParts.length < bParts.length ? aParts.length : bParts.length;
    for (var i = 0; i < len; i++) {
      final aNum = int.tryParse(aParts[i]);
      final bNum = int.tryParse(bParts[i]);
      final cmp = (aNum != null && bNum != null)
          ? aNum.compareTo(bNum)
          : aParts[i].compareTo(bParts[i]);
      if (cmp != 0) return cmp;
    }
    return aParts.length.compareTo(bParts.length);
  }

  bool operator >(SemVer other) => compareTo(other) > 0;
  bool operator <(SemVer other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SemVer &&
        other.major == major &&
        other.minor == minor &&
        other.patch == patch &&
        other.preRelease == preRelease &&
        other.buildNumber == buildNumber;
  }

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease, buildNumber);

  @override
  String toString() => displayVersion;
}

/// GitHub Release 附件产物
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;
}

/// 更新源与探测策略配置
class AppUpdateConfig {
  const AppUpdateConfig({
    this.owner = 'THEysh',
    this.repo = 'SplitScreenPlayer',
    this.directApiBaseUrl = 'https://api.github.com',
    this.mirrorBaseUrl = defaultMirrorBaseUrl,
    this.probeTimeoutMs = 3500,
    this.probeMode = UpdateProbeMode.head,
  });

  static const String defaultMirrorBaseUrl = 'https://ghfast.top';

  final String owner;
  final String repo;
  final String directApiBaseUrl;
  final String mirrorBaseUrl;
  final int probeTimeoutMs;
  final UpdateProbeMode probeMode;

  String get latestReleaseApiUrl {
    final base = directApiBaseUrl.endsWith('/')
        ? directApiBaseUrl.substring(0, directApiBaseUrl.length - 1)
        : directApiBaseUrl;
    return '$base/repos/$owner/$repo/releases/latest';
  }

  String get releasesPageUrl => 'https://github.com/$owner/$repo/releases';
}

/// 一次更新检查的完整结果快照
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.tagName,
    required this.latestVersion,
    required this.currentVersion,
    required this.releaseNotes,
    required this.htmlUrl,
    required this.assets,
    required this.routeUsed,
    required this.fallbackTriggered,
    this.probeLatencyMs,
    this.publishedAt,
    this.platformAsset,
  });

  final String tagName;
  final SemVer latestVersion;
  final SemVer currentVersion;
  final String releaseNotes;
  final String htmlUrl;
  final List<ReleaseAsset> assets;
  final UpdateRoute routeUsed;
  final bool fallbackTriggered;
  final int? probeLatencyMs;
  final DateTime? publishedAt;
  final ReleaseAsset? platformAsset;

  bool get hasUpdate => latestVersion > currentVersion;
}
