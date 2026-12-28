import '../cookie_store.dart';
import 'video_source_resolver.dart';

/// B站直播间公开流解析器（支持 `live.bilibili.com/<roomId>` 短号与真实房间号）
class BilibiliLiveResolver implements VideoSourceResolver {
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
  Future<ResolvedMedia> resolve(String rawUrl) async {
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

    // 2. 拉取公开 HLS/FLV 播放地址（优先 HLS 兼容 iOS/Android/桌面）
    final playUrl =
        'https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo'
        '?room_id=$realRoomId&protocol=0,1&format=0,1,2&codec=0,1&qn=10000&platform=h5&ptype=8';
    final playJson = await ResolverHttpHelper.getJson(
      playUrl,
      headers: _headersFor(playUrl),
    );

    final streamUrl = _extractBestLiveUrl(playJson);
    if (streamUrl == null || streamUrl.isEmpty) {
      // 回退 v1 playUrl 接口
      final v1UrlReq = 'https://api.live.bilibili.com/room/v1/Room/playUrl'
          '?cid=$realRoomId&qn=10000&platform=h5';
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
      url: streamUrl,
      title: '[直播] $roomTitle',
      httpHeaders: _headers,
      isLive: true,
    );
  }

  String? _extractBestLiveUrl(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is! Map<String, dynamic>) return null;
    final playurlInfo = data['playurl_info'];
    if (playurlInfo is! Map<String, dynamic>) return null;
    final playurl = playurlInfo['playurl'];
    if (playurl is! Map<String, dynamic>) return null;
    final streams = playurl['stream'];
    if (streams is! List) return null;

    String? fallbackUrl;
    for (final stream in streams) {
      if (stream is! Map<String, dynamic>) continue;
      final protocolName = stream['protocol_name'] as String?;
      final formats = stream['format'];
      if (formats is! List) continue;
      for (final format in formats) {
        if (format is! Map<String, dynamic>) continue;
        final codecs = format['codec'];
        if (codecs is! List) continue;
        for (final codec in codecs) {
          if (codec is! Map<String, dynamic>) continue;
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
          if (protocolName == 'http_hls') return fullUrl;
          fallbackUrl ??= fullUrl;
        }
      }
    }
    return fallbackUrl;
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
