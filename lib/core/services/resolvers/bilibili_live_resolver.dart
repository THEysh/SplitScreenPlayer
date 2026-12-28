import '../cookie_store.dart';
import 'video_source_resolver.dart';

/// B站直播间公开流解析器（支持 `live.bilibili.com/<roomId>` 短号与真实房间号）
class BilibiliLiveResolver implements QualitySwitchableResolver {
  const BilibiliLiveResolver({this.cookies});

  final CookieStore? cookies;

  static final RegExp _roomRegex = RegExp(
    r'^https?://live\.bilibili\.com/(?:h5/|blanc/)?(\d+)',
    caseSensitive: false,
  );

  static const _headers = <String, String>{
    'User-Agent': ResolverHttpHelper.defaultUserAgent,
    'Referer': 'https://live.bilibili.com/',
  };

  @override
  String get name => 'BilibiliLive';

  String? extractRoomId(String url) =>
      _roomRegex.firstMatch(url.trim())?.group(1);

  @override
  bool canResolve(String url) => extractRoomId(url) != null;

  @override
  String? summarize(String url) {
    final id = extractRoomId(url);
    return id != null ? 'B站直播 · #$id' : null;
  }

  Map<String, String> _headersFor(String url) {
    final cookie = cookies?.headerForUrl(url);
    return (cookie == null || cookie.isEmpty)
        ? _headers
        : {..._headers, 'Cookie': cookie};
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) => _resolveInternal(rawUrl);

  @override
  Future<ResolvedMedia> resolveWithQuality(String rawUrl, String qualityKey) =>
      _resolveInternal(rawUrl, qnOverride: int.tryParse(qualityKey.trim()));

  Future<ResolvedMedia> _resolveInternal(
    String rawUrl, {
    int? qnOverride,
  }) async {
    final shortId = extractRoomId(rawUrl);
    if (shortId == null) {
      throw const FormatException('未能识别 B站直播房间号');
    }

    // 1. 获取房间基本信息（将短号转换为真实 room_id，并读取直播间标题与开播状态）
    final infoUrl =
        'https://api.live.bilibili.com/room/v1/Room/get_info?room_id=$shortId';
    final infoJson = await ResolverHttpHelper.getJson(
      infoUrl,
      headers: _headersFor(infoUrl),
    );
    if (infoJson['code'] != 0 || infoJson['data'] is! Map<String, dynamic>) {
      throw FormatException(
        '获取 B站直播间信息失败：${infoJson['message'] ?? infoJson['code']}',
      );
    }

    final roomData = infoJson['data'] as Map<String, dynamic>;
    final realRoomId = (roomData['room_id'] as num?)?.toInt() ?? int.parse(shortId);
    final liveStatus = (roomData['live_status'] as num?)?.toInt() ?? 0;
    final roomTitle = (roomData['title'] as String?)?.trim() ?? 'B站直播 #$shortId';
    if (liveStatus != 1) {
      throw FormatException('直播间「$roomTitle」当前未开播');
    }

    final targetQn = qnOverride ?? 10000;
    // 2. 拉取公开 HLS/FLV 播放地址（优先 HLS 兼容 iOS/Android/桌面）
    final playUrl =
        'https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo'
        '?room_id=$realRoomId&protocol=0,1&format=0,1,2&codec=0,1&qn=$targetQn&platform=h5&ptype=8';
    final playJson = await ResolverHttpHelper.getJson(
      playUrl,
      headers: _headersFor(playUrl),
    );

    final extracted = _extractBestLiveInfo(playJson);
    if (extracted == null || extracted.url.isEmpty) {
      // 回退 v1 playUrl 接口
      final v1UrlReq = 'https://api.live.bilibili.com/room/v1/Room/playUrl'
          '?cid=$realRoomId&qn=$targetQn&platform=h5';
      final v1Json = await ResolverHttpHelper.getJson(
        v1UrlReq,
        headers: _headersFor(v1UrlReq),
      );
      final v1Url = _extractV1Url(v1Json);
      if (v1Url == null || v1Url.isEmpty) {
        throw const FormatException('未能获取到公开直播流地址');
      }
      return ResolvedMedia(
        url: v1Url,
        title: '[直播] $roomTitle',
        httpHeaders: _headers,
        isLive: true,
      );
    }

    return ResolvedMedia(
      url: extracted.url,
      title: '[直播] $roomTitle',
      httpHeaders: _headers,
      isLive: true,
      qualities: extracted.qualities,
      activeQualityLabel: extracted.activeLabel,
    );
  }

  ({String url, List<MediaQualityOption> qualities, String? activeLabel})?
      _extractBestLiveInfo(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is! Map<String, dynamic>) return null;
    final playurlInfo = data['playurl_info'];
    if (playurlInfo is! Map<String, dynamic>) return null;
    final playurl = playurlInfo['playurl'];
    if (playurl is! Map<String, dynamic>) return null;
    final streams = playurl['stream'];
    if (streams is! List) return null;

    final qnDesc = <int, String>{};
    final descList = playurl['g_qn_desc'];
    if (descList is List) {
      for (final d in descList.whereType<Map<String, dynamic>>()) {
        final qn = (d['qn'] as num?)?.toInt();
        final desc = (d['desc'] as String?)?.trim();
        if (qn != null && desc != null && desc.isNotEmpty) qnDesc[qn] = desc;
      }
    }

    String? bestUrl;
    Map<String, dynamic>? bestCodec;
    for (final stream in streams.whereType<Map<String, dynamic>>()) {
      final protocolName = stream['protocol_name'] as String?;
      final formats = stream['format'];
      if (formats is! List) continue;
      for (final format in formats.whereType<Map<String, dynamic>>()) {
        final codecs = format['codec'];
        if (codecs is! List) continue;
        for (final codec in codecs.whereType<Map<String, dynamic>>()) {
          final baseUrl = codec['base_url'] as String?;
          final urlInfoList = codec['url_info'];
          if (baseUrl == null || urlInfoList is! List || urlInfoList.isEmpty) {
            continue;
          }
          final firstInfo = urlInfoList.first;
          if (firstInfo is! Map<String, dynamic>) continue;
          final host = (firstInfo['host'] as String?) ?? '';
          final extra = (firstInfo['extra'] as String?) ?? '';
          if (host.isEmpty) continue;
          final fullUrl = '$host$baseUrl$extra';
          if (protocolName == 'http_hls') {
            bestUrl = fullUrl;
            bestCodec = codec;
            break;
          }
          bestUrl ??= fullUrl;
          bestCodec ??= codec;
        }
        if (bestUrl != null && protocolName == 'http_hls') break;
      }
      if (bestUrl != null && protocolName == 'http_hls') break;
    }
    if (bestUrl == null) return null;

    final currentQn = (bestCodec?['current_qn'] as num?)?.toInt();
    final acceptQn = (bestCodec?['accept_qn'] as List?)
            ?.whereType<num>()
            .map((e) => e.toInt())
            .toList() ??
        const <int>[];
    acceptQn.sort((a, b) => b.compareTo(a));
    final qualities = [
      for (final qn in acceptQn)
        MediaQualityOption(
          label: qnDesc[qn] ?? '画质 $qn',
          height: qn >= 10000 ? 1080 : (qn >= 400 ? 720 : 480),
          videoUrl: qn == currentQn ? bestUrl : null,
          qualityKey: '$qn',
        ),
    ];
    final activeLabel =
        currentQn != null ? (qnDesc[currentQn] ?? '画质 $currentQn') : null;
    return (
      url: bestUrl,
      qualities: List.unmodifiable(qualities),
      activeLabel: activeLabel,
    );
  }

  String? _extractV1Url(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is! Map<String, dynamic>) return null;
    final durl = data['durl'];
    if (durl is List && durl.isNotEmpty && durl.first is Map<String, dynamic>) {
      return (durl.first as Map<String, dynamic>)['url'] as String?;
    }
    return null;
  }
}
