import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_settings.dart';
import '../models/iptv_channel.dart';

/// 基于 SharedPreferences 的轻量持久化服务
class StorageService {
  static const _settingsKey = 'split_screen_player.settings.v1';
  static const _sessionKey = 'split_screen_player.session.v1';
  static const _iptvSourcesKey = 'split_screen_player.iptv_sources.v1';

  Future<AppSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_settingsKey);
    if (raw == null || raw.isEmpty) return const AppSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AppSettings.fromJson(decoded);
      }
    } catch (_) {
      // 忽略损坏的旧配置，回退默认值
    }
    return const AppSettings();
  }

  Future<void> saveSettings(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
  }

  Future<SavedSessionSnapshot?> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_sessionKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SavedSessionSnapshot.fromJson(decoded);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<void> saveSession(SavedSessionSnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sessionKey, jsonEncode(snapshot.toJson()));
  }

  Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sessionKey);
  }

  Future<List<IptvPlaylistSource>> loadIptvSources() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_iptvSourcesKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(IptvPlaylistSource.fromJson)
            .where((s) => s.uri.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      // 忽略损坏的旧数据
    }
    return const [];
  }

  Future<void> saveIptvSources(List<IptvPlaylistSource> sources) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _iptvSourcesKey,
      jsonEncode(sources.map((e) => e.toJson()).toList()),
    );
  }
}
