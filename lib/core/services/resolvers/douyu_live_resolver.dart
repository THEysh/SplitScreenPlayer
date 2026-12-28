import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../models/video_quality.dart';
import '../cookie_store.dart';
import 'video_source_resolver.dart';

/// 斗鱼直播间纯 Dart 解析器（Win / iOS / Android 全端原生可用，国内本机直连）。
///
/// 通过 `wgapi/livenc/liveweb/websec/getEncryption` + 纯 Dart MD5 签名
/// 调用 `POST /lapi/live/getH5PlayV1/<rid>` 提取真实 FLV 直播流，无需 JS 引擎。
class DouyuLiveResolver implements VideoSourceResolver {
  const DouyuLiveResolver({
    this.cookies,
    this.videoQuality = VideoQualityPreference.max,
  });

  final CookieStore? cookies;
  final VideoQualityPreference videoQuality;

  static const String _defaultDid = '10000000000000000000000000001501';

  static final RegExp _roomPathRegex = RegExp(
    r'^https?://(?:(?:www|m)\.)?douyu\.com/(?:beta/)?(\d{1,12})(?:[/?#]|$)',
    caseSensitive: false,
  );
  static final RegExp _ridQueryRegex = RegExp(r'[?&]rid=(\d{1,12})');

  @override
  String get name => 'DouyuLive';

  String? extractRoomId(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final host = uri.host.toLowerCase();
    if (host != 'douyu.com' && !host.endsWith('.douyu.com')) return null;
    return _roomPathRegex.firstMatch(trimmed)?.group(1) ??
        _ridQueryRegex.firstMatch(trimmed)?.group(1);
  }

  @override
  bool canResolve(String url) => extractRoomId(url) != null;

  @override
  String? summarize(String url) {
    final id = extractRoomId(url);
    return id != null ? '斗鱼直播 · #$id' : null;
  }

  /// 纯 Dart 计算斗鱼 `getH5PlayV1` 的 `auth` MD5 签名（便于离线单测）
  static String computeAuthSignature({
    required String roomId,
    required String key,
    required String randStr,
    required int encTime,
    required int timestampSec,
    int isSpecial = 0,
  }) {
    var secret = randStr;
    for (var i = 0; i < encTime; i++) {
      secret = md5.convert(utf8.encode('$secret$key')).toString();
    }
    final salt = isSpecial == 1 ? '' : '$roomId$timestampSec';
    return md5.convert(utf8.encode('$secret$key$salt')).toString();
  }

  /// 按全局清晰度上限映射斗鱼 `rate` 档位（0 = 原画最高，3 = 高清，2 = 标清）
  static int rateForPreference(VideoQualityPreference pref) {
    final cap = pref.maxHeight;
    if (cap == null || cap >= 1080) return 0;
    return cap >= 720 ? 3 : 2;
  }

  Map<String, String> _headersFor(String url, {String referer = 'https://www.douyu.com/'}) {
    final cookie = cookies?.headerForUrl(url);
    return {
      'User-Agent': ResolverHttpHelper.defaultUserAgent,
      'Referer': referer,
      if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
    };
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final roomId = extractRoomId(rawUrl);
    if (roomId == null) {
      throw const FormatException('未能识别斗鱼直播间房号');
    }

    // 1. 查询直播间标题与开播状态（betard 同时将短号转换为真实房号）
    final infoUrl = 'https://www.douyu.com/betard/$roomId';
    final infoJson = await ResolverHttpHelper.getJson(
      infoUrl,
      headers: _headersFor(infoUrl),
    );
    final room = infoJson['room'];
    final realRid = (room is Map && room['room_id'] != null)
        ? room['room_id'].toString()
        : roomId;
    final roomName = (room is Map ? room['room_name'] as String? : null)?.trim() ??
        '斗鱼直播 #$realRid';
    final showStatus = (room is Map ? (room['show_status'] as num?)?.toInt() : null) ?? 0;
    if (showStatus != 1) {
      throw FormatException('斗鱼直播间「$roomName」当前未开播');
    }

    // 2. 获取动态加密参数并纯 Dart 计算 MD5 签名
    const encUrl =
        'https://www.douyu.com/wgapi/livenc/liveweb/websec/getEncryption?did=$_defaultDid';
    final encJson = await ResolverHttpHelper.getJson(
      encUrl,
      headers: _headersFor(encUrl),
    );
    final encDataObj = encJson['data'];
    if (encJson['error'] != 0 || encDataObj is! Map<String, dynamic>) {
      throw FormatException('获取斗鱼签名参数失败：${encJson['msg'] ?? encJson['error']}');
    }

    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final auth = computeAuthSignature(
      roomId: realRid,
      key: encDataObj['key'] as String,
      randStr: encDataObj['rand_str'] as String,
      encTime: (encDataObj['enc_time'] as num).toInt(),
      timestampSec: ts,
      isSpecial: (encDataObj['is_special'] as num?)?.toInt() ?? 0,
    );
    final encData = encDataObj['enc_data'] as String;
    final rate = rateForPreference(videoQuality);

    // 3. 请求真实 FLV 直播流
    final playUrl = 'https://www.douyu.com/lapi/live/getH5PlayV1/$realRid';
    final streamUrl = await _postPlayRequest(
      playUrl: playUrl,
      referer: 'https://www.douyu.com/$realRid',
      formBody:
          'enc_data=${Uri.encodeQueryComponent(encData)}'
          '&tt=$ts&did=$_defaultDid&auth=$auth&cdn=&rate=$rate&hevc=0&fa=0&ive=0',
    );

    return ResolvedMedia(
      url: streamUrl,
      title: '[直播] $roomName',
      httpHeaders: {
        'User-Agent': ResolverHttpHelper.defaultUserAgent,
        'Referer': 'https://www.douyu.com/$realRid',
      },
      isLive: true,
    );
  }

  Future<String> _postPlayRequest({
    required String playUrl,
    required String referer,
    required String formBody,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.postUrl(Uri.parse(playUrl));
      _headersFor(playUrl, referer: referer).forEach(req.headers.set);
      req.headers.set('Content-Type', 'application/x-www-form-urlencoded');
      req.write(formBody);
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final body = await utf8.decoder.bind(resp).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic> || decoded['error'] != 0) {
        final msg = decoded is Map ? (decoded['msg'] ?? decoded['error']) : body;
        throw FormatException('获取斗鱼直播流失败：$msg');
      }
      final data = decoded['data'];
      if (data is! Map<String, dynamic>) {
        throw const FormatException('斗鱼未返回直播流数据');
      }
      final rtmpUrl = (data['rtmp_url'] as String?)?.trim() ?? '';
      final rtmpLive = (data['rtmp_live'] as String?)?.trim() ?? '';
      if (rtmpUrl.isEmpty || rtmpLive.isEmpty) {
        throw const FormatException('斗鱼直播流地址为空');
      }
      return '$rtmpUrl/$rtmpLive';
    } finally {
      client.close(force: true);
    }
  }
}
