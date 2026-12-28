import 'app_update_info.dart';
import 'grid_cell_spec.dart';
import 'layout_state.dart';
import 'media_item.dart';
import 'slot_state.dart';
import 'video_quality.dart';

/// 用户保存的自定义自由网格模板
class SavedGridTemplate {
  const SavedGridTemplate({
    required this.id,
    required this.name,
    required this.rows,
    required this.columns,
    required this.cells,
  });

  final String id;
  final String name;
  final int rows;
  final int columns;
  final List<GridCellSpec> cells;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'rows': rows,
        'columns': columns,
        'cells': cells.map((e) => e.toJson()).toList(),
      };

  factory SavedGridTemplate.fromJson(Map<String, dynamic> json) {
    final rows = ((json['rows'] as num?)?.toInt() ?? 2).clamp(1, 4);
    final columns = ((json['columns'] as num?)?.toInt() ?? 2).clamp(1, 4);
    final rawCells = json['cells'];
    final parsedCells = rawCells is List
        ? rawCells
            .whereType<Map<String, dynamic>>()
            .map(GridCellSpec.fromJson)
            .toList(growable: false)
        : const <GridCellSpec>[];

    return SavedGridTemplate(
      id: (json['id'] as String?) ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      name: (json['name'] as String?) ?? '自定义网格',
      rows: rows,
      columns: columns,
      cells: parsedCells.isNotEmpty
          ? parsedCells
          : GridCellSpec.uniform(rows: rows, columns: columns),
    );
  }
}

/// 应用级持久化设置
class AppSettings {
  const AppSettings({
    this.defaultLayout = SplitLayoutType.twoEqual,
    this.defaultAudioPolicy = AudioPolicy.allActive,
    this.backgroundPolicy = BackgroundPolicy.pauseAll,
    this.rememberLastSession = true,
    this.favoriteSources = const [],
    this.customGridTemplates = const [],
    this.downloadDirectory,
    this.maxConcurrentMobilePlayers = 4,
    this.enableYtDlp = true,
    this.ytDlpPath,
    this.cobaltApiUrl,
    this.cobaltApiKey,
    this.videoQuality = VideoQualityPreference.max,
    this.preferOpenSourceResolvers = false,
    this.networkProxy,
    this.followSystemProxy = true,
    this.ytDlpCookies,
    this.cookieFilePath,
    this.pastedCookies = const {},
    this.updateMirrorBaseUrl = AppUpdateConfig.defaultMirrorBaseUrl,
    this.updateProbeTimeoutMs = 3500,
    this.updateProbeMode = UpdateProbeMode.head,
  });

  final SplitLayoutType defaultLayout;
  final AudioPolicy defaultAudioPolicy;
  final BackgroundPolicy backgroundPolicy;
  final bool rememberLastSession;
  final List<MediaItem> favoriteSources;
  final List<SavedGridTemplate> customGridTemplates;
  final String? downloadDirectory;
  /// 移动端最大并发播放路数（0 表示不限制，默认 4 路防 iOS/Android 内存溢出）
  final int maxConcurrentMobilePlayers;
  /// 桌面端是否启用本机 yt-dlp 解析兜底
  final bool enableYtDlp;
  /// 可选自定义 yt-dlp 可执行文件路径（留空则自动查找系统 PATH）
  final String? ytDlpPath;
  /// 可选开源 Cobalt 远程解析服务地址（例如 http://192.168.1.178:9000）
  final String? cobaltApiUrl;
  /// 可选 Cobalt API Key（对应服务端 Api-Key 认证）
  final String? cobaltApiKey;
  /// 全局视频清晰度上限（默认最高可用；作用于 Cobalt 与内置解析器）
  final VideoQualityPreference videoQuality;
  /// 是否优先使用开源外部引擎（yt-dlp / Cobalt）替代内置直连解析
  final bool preferOpenSourceResolvers;
  /// 可选手动网络代理（如 http://127.0.0.1:7890），优先级高于系统代理；
  /// 同时作用于 yt-dlp 解析与 libmpv 播放取流
  final String? networkProxy;
  /// 未手动指定代理时，是否自动跟随操作系统代理设置（默认开启）
  final bool followSystemProxy;
  /// 可选 yt-dlp Cookies 来源：cookies.txt 文件路径，或浏览器名（firefox / chrome / edge 等）
  final String? ytDlpCookies;
  /// 跨端内置解析器使用的 Netscape cookies.txt 路径（桌面 / iOS / Android 均生效）
  final String? cookieFilePath;
  /// 跨端内置解析器使用的粘贴 Cookie：域名 → `name=value; name2=value2`
  final Map<String, String> pastedCookies;
  /// 更新镜像前缀地址（支持前缀代理如 https://ghfast.top 或 {url} 模板）
  final String updateMirrorBaseUrl;
  /// GitHub 直连可用性探测超时（毫秒，默认 3500）
  final int updateProbeTimeoutMs;
  /// GitHub 直连探测方式（HEAD / GET）
  final UpdateProbeMode updateProbeMode;

  AppSettings copyWith({
    SplitLayoutType? defaultLayout,
    AudioPolicy? defaultAudioPolicy,
    BackgroundPolicy? backgroundPolicy,
    bool? rememberLastSession,
    List<MediaItem>? favoriteSources,
    List<SavedGridTemplate>? customGridTemplates,
    String? downloadDirectory,
    bool clearDownloadDirectory = false,
    int? maxConcurrentMobilePlayers,
    bool? enableYtDlp,
    String? ytDlpPath,
    bool clearYtDlpPath = false,
    String? cobaltApiUrl,
    bool clearCobaltApiUrl = false,
    String? cobaltApiKey,
    bool clearCobaltApiKey = false,
    VideoQualityPreference? videoQuality,
    bool? preferOpenSourceResolvers,
    String? networkProxy,
    bool clearNetworkProxy = false,
    bool? followSystemProxy,
    String? ytDlpCookies,
    bool clearYtDlpCookies = false,
    String? cookieFilePath,
    bool clearCookieFilePath = false,
    Map<String, String>? pastedCookies,
    String? updateMirrorBaseUrl,
    int? updateProbeTimeoutMs,
    UpdateProbeMode? updateProbeMode,
  }) {
    return AppSettings(
      defaultLayout: defaultLayout ?? this.defaultLayout,
      defaultAudioPolicy: defaultAudioPolicy ?? this.defaultAudioPolicy,
      backgroundPolicy: backgroundPolicy ?? this.backgroundPolicy,
      rememberLastSession: rememberLastSession ?? this.rememberLastSession,
      favoriteSources: favoriteSources ?? this.favoriteSources,
      customGridTemplates: customGridTemplates ?? this.customGridTemplates,
      downloadDirectory: clearDownloadDirectory
          ? null
          : (downloadDirectory ?? this.downloadDirectory),
      maxConcurrentMobilePlayers:
          maxConcurrentMobilePlayers ?? this.maxConcurrentMobilePlayers,
      enableYtDlp: enableYtDlp ?? this.enableYtDlp,
      ytDlpPath: clearYtDlpPath ? null : (ytDlpPath ?? this.ytDlpPath),
      cobaltApiUrl:
          clearCobaltApiUrl ? null : (cobaltApiUrl ?? this.cobaltApiUrl),
      cobaltApiKey:
          clearCobaltApiKey ? null : (cobaltApiKey ?? this.cobaltApiKey),
      videoQuality: videoQuality ?? this.videoQuality,
      preferOpenSourceResolvers:
          preferOpenSourceResolvers ?? this.preferOpenSourceResolvers,
      networkProxy:
          clearNetworkProxy ? null : (networkProxy ?? this.networkProxy),
      followSystemProxy: followSystemProxy ?? this.followSystemProxy,
      ytDlpCookies:
          clearYtDlpCookies ? null : (ytDlpCookies ?? this.ytDlpCookies),
      cookieFilePath: clearCookieFilePath
          ? null
          : (cookieFilePath ?? this.cookieFilePath),
      pastedCookies: pastedCookies ?? this.pastedCookies,
      updateMirrorBaseUrl: updateMirrorBaseUrl ?? this.updateMirrorBaseUrl,
      updateProbeTimeoutMs: updateProbeTimeoutMs ?? this.updateProbeTimeoutMs,
      updateProbeMode: updateProbeMode ?? this.updateProbeMode,
    );
  }

  Map<String, dynamic> toJson() => {
        'defaultLayout': defaultLayout.name,
        'defaultAudioPolicy': defaultAudioPolicy.name,
        'backgroundPolicy': backgroundPolicy.name,
        'rememberLastSession': rememberLastSession,
        'favoriteSources': favoriteSources.map((e) => e.toJson()).toList(),
        'customGridTemplates':
            customGridTemplates.map((e) => e.toJson()).toList(),
        if (downloadDirectory != null && downloadDirectory!.isNotEmpty)
          'downloadDirectory': downloadDirectory,
        'maxConcurrentMobilePlayers': maxConcurrentMobilePlayers,
        'enableYtDlp': enableYtDlp,
        if (ytDlpPath != null && ytDlpPath!.isNotEmpty) 'ytDlpPath': ytDlpPath,
        if (cobaltApiUrl != null && cobaltApiUrl!.isNotEmpty)
          'cobaltApiUrl': cobaltApiUrl,
        if (cobaltApiKey != null && cobaltApiKey!.isNotEmpty)
          'cobaltApiKey': cobaltApiKey,
        'videoQuality': videoQuality.id,
        'preferOpenSourceResolvers': preferOpenSourceResolvers,
        if (networkProxy != null && networkProxy!.isNotEmpty)
          'networkProxy': networkProxy,
        'followSystemProxy': followSystemProxy,
        if (ytDlpCookies != null && ytDlpCookies!.isNotEmpty)
          'ytDlpCookies': ytDlpCookies,
        if (cookieFilePath != null && cookieFilePath!.isNotEmpty)
          'cookieFilePath': cookieFilePath,
        if (pastedCookies.isNotEmpty) 'pastedCookies': pastedCookies,
        'updateMirrorBaseUrl': updateMirrorBaseUrl,
        'updateProbeTimeoutMs': updateProbeTimeoutMs,
        'updateProbeMode': updateProbeMode.name,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawFavs = json['favoriteSources'];
    final favorites = rawFavs is List
        ? rawFavs
            .whereType<Map<String, dynamic>>()
            .map(MediaItem.fromJson)
            .where((item) => item.uri.isNotEmpty)
            .toList(growable: false)
        : const <MediaItem>[];

    final rawTemplates = json['customGridTemplates'];
    final templates = rawTemplates is List
        ? rawTemplates
            .whereType<Map<String, dynamic>>()
            .map(SavedGridTemplate.fromJson)
            .toList(growable: false)
        : const <SavedGridTemplate>[];

    final rawDir = (json['downloadDirectory'] as String?)?.trim();
    final rawLimit = (json['maxConcurrentMobilePlayers'] as num?)?.toInt() ?? 4;
    final rawYtDlpPath = (json['ytDlpPath'] as String?)?.trim();
    final rawCobaltUrl = (json['cobaltApiUrl'] as String?)?.trim();
    final rawCobaltKey = (json['cobaltApiKey'] as String?)?.trim();
    final rawProxy = (json['networkProxy'] as String?)?.trim();
    final rawCookies = (json['ytDlpCookies'] as String?)?.trim();
    final rawCookieFilePath = (json['cookieFilePath'] as String?)?.trim();
    final rawPasted = json['pastedCookies'];
    final pastedCookies = <String, String>{};
    if (rawPasted is Map) {
      rawPasted.forEach((key, value) {
        if (key is String && value is String && key.trim().isNotEmpty) {
          final v = value.trim();
          if (v.isNotEmpty) pastedCookies[key.trim()] = v;
        }
      });
    }
    final rawMirror = (json['updateMirrorBaseUrl'] as String?)?.trim();
    final rawProbeTimeout =
        (json['updateProbeTimeoutMs'] as num?)?.toInt() ?? 3500;

    return AppSettings(
      defaultLayout: SplitLayoutType.fromName(json['defaultLayout'] as String?),
      defaultAudioPolicy:
          AudioPolicy.fromName(json['defaultAudioPolicy'] as String?),
      backgroundPolicy:
          BackgroundPolicy.fromName(json['backgroundPolicy'] as String?),
      rememberLastSession: (json['rememberLastSession'] as bool?) ?? true,
      favoriteSources: favorites,
      customGridTemplates: templates,
      downloadDirectory: (rawDir != null && rawDir.isNotEmpty) ? rawDir : null,
      maxConcurrentMobilePlayers: rawLimit == 0 ? 0 : rawLimit.clamp(2, 6),
      enableYtDlp: (json['enableYtDlp'] as bool?) ?? true,
      ytDlpPath:
          (rawYtDlpPath != null && rawYtDlpPath.isNotEmpty) ? rawYtDlpPath : null,
      cobaltApiUrl:
          (rawCobaltUrl != null && rawCobaltUrl.isNotEmpty) ? rawCobaltUrl : null,
      cobaltApiKey:
          (rawCobaltKey != null && rawCobaltKey.isNotEmpty) ? rawCobaltKey : null,
      videoQuality: VideoQualityPreference.fromId(json['videoQuality'] as String?),
      preferOpenSourceResolvers:
          (json['preferOpenSourceResolvers'] as bool?) ?? false,
      networkProxy:
          (rawProxy != null && rawProxy.isNotEmpty) ? rawProxy : null,
      followSystemProxy: (json['followSystemProxy'] as bool?) ?? true,
      ytDlpCookies:
          (rawCookies != null && rawCookies.isNotEmpty) ? rawCookies : null,
      cookieFilePath: (rawCookieFilePath != null &&
              rawCookieFilePath.isNotEmpty)
          ? rawCookieFilePath
          : null,
      pastedCookies: Map<String, String>.unmodifiable(pastedCookies),
      updateMirrorBaseUrl: (rawMirror != null && rawMirror.isNotEmpty)
          ? rawMirror
          : AppUpdateConfig.defaultMirrorBaseUrl,
      updateProbeTimeoutMs: rawProbeTimeout.clamp(1000, 15000),
      updateProbeMode:
          UpdateProbeMode.fromName(json['updateProbeMode'] as String?),
    );
  }
}

/// 单个槽位上次会话快照
class SavedSlotSnapshot {
  const SavedSlotSnapshot({
    required this.slotId,
    required this.playlist,
    required this.currentIndex,
    required this.loopMode,
    required this.userVolume,
    required this.isMuted,
  });

  final int slotId;
  final List<MediaItem> playlist;
  final int currentIndex;
  final PlaylistLoopMode loopMode;
  final double userVolume;
  final bool isMuted;

  Map<String, dynamic> toJson() => {
        'slotId': slotId,
        'playlist': playlist.map((e) => e.toJson()).toList(),
        'currentIndex': currentIndex,
        'loopMode': loopMode.name,
        'userVolume': userVolume,
        'isMuted': isMuted,
      };

  factory SavedSlotSnapshot.fromJson(Map<String, dynamic> json) {
    final rawList = json['playlist'];
    final items = rawList is List
        ? rawList
            .whereType<Map<String, dynamic>>()
            .map(MediaItem.fromJson)
            .where((item) => item.uri.isNotEmpty)
            .toList(growable: false)
        : const <MediaItem>[];

    return SavedSlotSnapshot(
      slotId: (json['slotId'] as num?)?.toInt() ?? 0,
      playlist: items,
      currentIndex: (json['currentIndex'] as num?)?.toInt() ?? -1,
      loopMode: PlaylistLoopMode.fromName(json['loopMode'] as String?),
      userVolume: (json['userVolume'] as num?)?.toDouble() ?? 100.0,
      isMuted: (json['isMuted'] as bool?) ?? false,
    );
  }
}

/// 上次完整会话快照（布局 + 比例 + 自由网格 + 各槽位源）
class SavedSessionSnapshot {
  const SavedSessionSnapshot({
    required this.layoutType,
    required this.slotOrder,
    required this.twoPaneSplitRatio,
    required this.primarySplitRatio,
    required this.secondarySplitRatio,
    required this.slots,
    this.gridRows = 2,
    this.gridColumns = 2,
    this.gridCells = kDefaultGridCells,
  });

  final SplitLayoutType layoutType;
  final List<int> slotOrder;
  final double twoPaneSplitRatio;
  final double primarySplitRatio;
  final double secondarySplitRatio;
  final int gridRows;
  final int gridColumns;
  final List<GridCellSpec> gridCells;
  final List<SavedSlotSnapshot> slots;

  Map<String, dynamic> toJson() => {
        'layoutType': layoutType.name,
        'slotOrder': slotOrder,
        'twoPaneSplitRatio': twoPaneSplitRatio,
        'primarySplitRatio': primarySplitRatio,
        'secondarySplitRatio': secondarySplitRatio,
        'gridRows': gridRows,
        'gridColumns': gridColumns,
        'gridCells': gridCells.map((e) => e.toJson()).toList(),
        'slots': slots.map((e) => e.toJson()).toList(),
      };

  factory SavedSessionSnapshot.fromJson(Map<String, dynamic> json) {
    final rawOrder = json['slotOrder'];
    final parsedOrder = rawOrder is List
        ? rawOrder.whereType<num>().map((e) => e.toInt()).toList()
        : <int>[];
    final orderSet = <int>{};
    final normalizedOrder = <int>[];
    for (final id in parsedOrder) {
      if (id >= 0 && id < 16 && orderSet.add(id)) {
        normalizedOrder.add(id);
      }
    }
    for (final id in kDefaultSlotOrder) {
      if (orderSet.add(id)) normalizedOrder.add(id);
    }

    final gridRows = ((json['gridRows'] as num?)?.toInt() ?? 2).clamp(1, 4);
    final gridColumns =
        ((json['gridColumns'] as num?)?.toInt() ?? 2).clamp(1, 4);

    final rawCells = json['gridCells'];
    final parsedCells = rawCells is List
        ? rawCells
            .whereType<Map<String, dynamic>>()
            .map(GridCellSpec.fromJson)
            .toList(growable: false)
        : const <GridCellSpec>[];
    final validCells = parsedCells.isNotEmpty
        ? parsedCells
        : GridCellSpec.uniform(rows: gridRows, columns: gridColumns);

    final rawSlots = json['slots'];
    final slots = rawSlots is List
        ? rawSlots
            .whereType<Map<String, dynamic>>()
            .map(SavedSlotSnapshot.fromJson)
            .toList(growable: false)
        : const <SavedSlotSnapshot>[];

    return SavedSessionSnapshot(
      layoutType: SplitLayoutType.fromName(json['layoutType'] as String?),
      slotOrder: List<int>.unmodifiable(normalizedOrder),
      twoPaneSplitRatio:
          ((json['twoPaneSplitRatio'] as num?)?.toDouble() ?? 0.5)
              .clamp(0.2, 0.8),
      primarySplitRatio:
          ((json['primarySplitRatio'] as num?)?.toDouble() ?? 0.65)
              .clamp(0.2, 0.8),
      secondarySplitRatio:
          ((json['secondarySplitRatio'] as num?)?.toDouble() ?? 0.5)
              .clamp(0.2, 0.8),
      gridRows: gridRows,
      gridColumns: gridColumns,
      gridCells: validCells,
      slots: slots,
    );
  }
}
