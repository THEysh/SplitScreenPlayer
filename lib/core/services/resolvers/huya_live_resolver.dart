import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../cookie_store.dart';
import 'video_source_resolver.dart';

/// 虎牙直播间纯 Dart 解析器（Win / iOS / Android 全端原生可用，内置 wsSecret 防盗链动态重签）
class HuyaLiveResolver implements VideoSourceResolver {
  const HuyaLiveResolver({this.cookies});

  final CookieStore? cookies;

  static final RegExp _roomRegex = RegExp(
    r'^https?://(?:(?:www|m)\.)?huya\.com/([0-9A-Za-z_-]+)(?:[/?#]|$)',
    caseSensitive: false,
  );
  static final RegExp _numericRegex = RegExp(r'^\d+$');
  static final RegExp _profileRoomRegex = RegExp(r'"lProfileRoom"\s*:\s*(\d+)');

  static const Set<String> _nonRoomPaths = {
    'g',
    'v',
    'l',
    'myfollow',
    'index',
    'download',
    'cache.php',
  };

  static const String _hySdkUserAgent =
      'HYSDK(Windows, 30000002)_APP(pc_exe&7060000&official)_SDK(trans&2.32.3.5646)';

  static const _mobileHeaders = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
    'Referer': 'https://m.huya.com/',
  };

  @override
  String get name => 'HuyaLive';

  String? extractRoomKey(String url) {
    final key = _roomRegex.firstMatch(url.trim())?.group(1);
    if (key == null || _nonRoomPaths.contains(key.toLowerCase())) return null;
    return key;
  }

  @override
  bool canResolve(String url) => extractRoomKey(url) != null;

  @override
  String? summarize(String url) {
    final key = extractRoomKey(url);
    return key != null ? '虎牙直播 · $key' : null;
  }

  Map<String, String> _headersFor(String url) {
    final cookie = cookies?.headerForUrl(url);
    return (cookie == null || cookie.isEmpty)
        ? _mobileHeaders
        : {..._mobileHeaders, 'Cookie': cookie};
  }

  @override
  Future<ResolvedMedia> resolve(String rawUrl) async {
    final roomKey = extractRoomKey(rawUrl);
    if (roomKey == null) {
      throw const FormatException('未能识别虎牙直播间地址');
    }

    var numericRoomId = roomKey;
    if (!_numericRegex.hasMatch(roomKey)) {
      final roomUrl = 'https://m.huya.com/$roomKey';
      final html = await ResolverHttpHelper.getText(
        roomUrl,
        headers: _headersFor(roomUrl),
      );
      final matched = _profileRoomRegex.firstMatch(html)?.group(1);
      if (matched == null) {
        throw FormatException('未能解析虎牙个性房间号「$roomKey」对应的真实房号');
      }
      numericRoomId = matched;
    }

    final profileUrl =
        'https://mp.huya.com/cache.php?m=Live&do=profileRoom&roomid=$numericRoomId';
    final json = await ResolverHttpHelper.getJson(
      profileUrl,
      headers: _headersFor(profileUrl),
    );
    if (json['status'] != 200 || json['data'] is! Map<String, dynamic>) {
      throw FormatException('获取虎牙直播间信息失败：${json['message'] ?? json['status']}');
    }

    final data = json['data'] as Map<String, dynamic>;
    final liveStatus = (data['liveStatus'] as String?)?.toUpperCase() ?? '';
    final liveData = data['liveData'] is Map<String, dynamic>
        ? data['liveData'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final nick = (liveData['nick'] as String?)?.trim() ?? '';
    final intro = (liveData['introduction'] as String?)?.trim() ?? '';
    final title = _buildTitle(nick, intro, numericRoomId);

    if (liveStatus != 'ON') {
      throw FormatException('虎牙直播间「$title」当前未开播');
    }

    final stream = data['stream'];
    final baseList = stream is Map<String, dynamic>
        ? stream['baseSteamInfoList']
        : null;
    if (baseList is! List || baseList.isEmpty) {
      throw const FormatException('未能获取虎牙直播流线路列表');
    }

    // 优先选择 TX / AL 节点（稳定性最高）
    Map<String, dynamic>? chosen;
    for (final preferred in const ['AL', 'TX', 'HS']) {
      for (final item in baseList) {
        if (item is Map<String, dynamic> &&
            (item['sCdnType'] as String?)?.toUpperCase() == preferred) {
          chosen = item;
          break;
        }
      }
      if (chosen != null) break;
    }
    chosen ??= baseList.whereType<Map<String, dynamic>>().firstOrNull;
    if (chosen == null) {
      throw const FormatException('未找到有效的虎牙直播线路');
    }

    final streamName = (chosen['sStreamName'] as String?)?.trim() ?? '';
    final flvUrl = (chosen['sFlvUrl'] as String?)?.trim() ?? '';
    final flvSuffix = (chosen['sFlvUrlSuffix'] as String?)?.trim() ?? 'flv';
    final flvAntiCode = (chosen['sFlvAntiCode'] as String?)?.trim() ?? '';
    final hlsUrl = (chosen['sHlsUrl'] as String?)?.trim() ?? '';
    final hlsSuffix = (chosen['sHlsUrlSuffix'] as String?)?.trim() ?? 'm3u8';
    final hlsAntiCode = (chosen['sHlsAntiCode'] as String?)?.trim() ?? '';

    if (streamName.isEmpty) {
      throw const FormatException('虎牙直播流名称为空');
    }

    final useFlv = flvUrl.isNotEmpty && flvAntiCode.isNotEmpty;
    final baseUrl = useFlv ? flvUrl : hlsUrl;
    final suffix = useFlv ? flvSuffix : hlsSuffix;
    final antiCode = useFlv ? flvAntiCode : hlsAntiCode;
    if (baseUrl.isEmpty || antiCode.isEmpty) {
      throw const FormatException('虎牙直播流地址或防盗链参数为空');
    }

    final signedQuery = buildSignedAntiCode(
      streamName: streamName,
      rawAntiCode: antiCode,
    );
    final finalUrl = '$baseUrl/$streamName.$suffix?$signedQuery';
    final qualities = _extractBitRateQualities(stream, finalUrl);

    return ResolvedMedia(
      url: finalUrl,
      title: '[直播] $title',
      httpHeaders: const {
        'User-Agent': _hySdkUserAgent,
        'Referer': 'https://www.huya.com/',
      },
      isLive: true,
      qualities: qualities,
      activeQualityLabel: qualities.firstOrNull?.label,
    );
  }

  /// 提取虎牙 `vMultiStreamInfo` 多码率档位（`&ratio=<iBitRate>` 可直切，无需重新签名）
  static List<MediaQualityOption> _extractBitRateQualities(
    Map<String, dynamic> stream,
    String baseSignedUrl,
  ) {
    final list = stream['vMultiStreamInfo'];
    if (list is! List || list.isEmpty) return const [];
    final result = <MediaQualityOption>[];
    final seen = <String>{};
    for (final item in list.whereType<Map<String, dynamic>>()) {
      final label = (item['sDisplayName'] as String?)?.trim() ?? '';
      if (label.isEmpty || !seen.add(label)) continue;
      final bitRate = (item['iBitRate'] as num?)?.toInt() ?? 0;
      final url =
          bitRate > 0 ? '$baseSignedUrl&ratio=$bitRate' : baseSignedUrl;
      result.add(MediaQualityOption(
        label: label,
        height: bitRate == 0 ? 1080 : (bitRate >= 2000 ? 720 : 480),
        videoUrl: url,
        bitrate: bitRate * 1000,
      ));
    }
    return List.unmodifiable(result);
  }

  /// 按虎牙客户端规则动态重签防盗链查询串（纯函数，便于单元测试）
  static String buildSignedAntiCode({
    required String streamName,
    required String rawAntiCode,
    int? nowMsOverride,
    int? uidOverride,
  }) {
    final params = Uri.splitQueryString(rawAntiCode);
    final rawFm = params['fm'] ?? '';
    final fs = params['fs'] ?? 'bgct';
    final ctype = params['ctype'] ?? 'tars_mp';
    final t = params['t'] ?? '102';

    final nowMs = nowMsOverride ?? DateTime.now().millisecondsSinceEpoch;
    final uid = uidOverride ?? (1460000000000 + Random().nextInt(10000000));
    final seqId = (uid + nowMs).toString();
    final wsTime = ((nowMs ~/ 1000) + 21600).toRadixString(16);

    final decodedFm = utf8.decode(base64Decode(Uri.decodeComponent(rawFm)));
    final prefix = decodedFm.split('_').first;
    final ss = md5.convert(utf8.encode('$seqId|$ctype|$t')).toString();
    final wsSecret = md5
        .convert(utf8.encode('${prefix}_${uid}_${streamName}_${ss}_$wsTime'))
        .toString();

    return Uri(
      queryParameters: {
        'wsSecret': wsSecret,
        'wsTime': wsTime,
        'seqid': seqId,
        'ctype': ctype,
        'ver': '1',
        'fs': fs,
        'u': uid.toString(),
        't': t,
        'sv': '2401090219',
        'sdk_sid': nowMs.toString(),
        'codec': '264',
      },
    ).query;
  }

  String _buildTitle(String nick, String intro, String roomId) {
    if (nick.isNotEmpty && intro.isNotEmpty && intro != '。') {
      return '$nick - $intro';
    }
    if (nick.isNotEmpty) return nick;
    if (intro.isNotEmpty) return intro;
    return '虎牙 #$roomId';
  }
}
