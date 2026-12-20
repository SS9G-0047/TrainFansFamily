import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppSettingsService extends ChangeNotifier {
  AppSettingsService._() {
    load();
  }

  static final AppSettingsService instance = AppSettingsService._();

  static const String _floatingOverlayKey = 'floating_overlay_enabled';
  static const String _homeWarningKey = 'home_warning_enabled';
  static const String _voiceBroadcastKey = 'voice_broadcast_enabled';
  static const String _followSystemThemeKey = 'follow_system_theme';
  static const String _timetableOnlineKey = 'timetable_online_query';
  /// 沿用旧键名，保留用户此前选过的颜色
  static const String _themeColorKey = 'button_theme_color';

  bool _floatingOverlayEnabled = false;
  bool _homeWarningEnabled = false;
  bool _voiceBroadcastEnabled = false;
  bool _followSystemTheme = true;
  bool _timetableOnlineQuery = false;
  int? _themeColorValue;
  bool _loaded = false;

  bool get floatingOverlayEnabled => _floatingOverlayEnabled;
  bool get homeWarningEnabled => _homeWarningEnabled;
  bool get voiceBroadcastEnabled => _voiceBroadcastEnabled;
  bool get followSystemTheme => _followSystemTheme;

  /// 自定义应用主题色；null 表示使用默认主题色（蓝色）
  Color? get themeColor =>
      _themeColorValue == null ? null : Color(_themeColorValue!);

  /// 时刻表查询是否走在线数据源（默认关闭，只用本地加密时刻表）
  bool get timetableOnlineQuery => _timetableOnlineQuery;
  bool get loaded => _loaded;

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    _floatingOverlayEnabled = sp.getBool(_floatingOverlayKey) ?? false;
    _homeWarningEnabled = sp.getBool(_homeWarningKey) ?? false;
    _voiceBroadcastEnabled = sp.getBool(_voiceBroadcastKey) ?? false;
    _followSystemTheme = sp.getBool(_followSystemThemeKey) ?? true;
    _timetableOnlineQuery = sp.getBool(_timetableOnlineKey) ?? false;
    final themeColorValue = sp.getInt(_themeColorKey);
    _themeColorValue = themeColorValue;
    _loaded = true;
    notifyListeners();
  }

  Future<void> setFloatingOverlayEnabled(bool value) async {
    if (_floatingOverlayEnabled == value) return;
    _floatingOverlayEnabled = value;
    notifyListeners();
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_floatingOverlayKey, value);
  }

  Future<void> setHomeWarningEnabled(bool value) async {
    if (_homeWarningEnabled == value) return;
    _homeWarningEnabled = value;
    notifyListeners();
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_homeWarningKey, value);
  }

  Future<void> setVoiceBroadcastEnabled(bool value) async {
    if (_voiceBroadcastEnabled == value) return;
    _voiceBroadcastEnabled = value;
    notifyListeners();
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_voiceBroadcastKey, value);
  }

  Future<void> setFollowSystemTheme(bool value) async {
    if (_followSystemTheme == value) return;
    _followSystemTheme = value;
    notifyListeners();
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_followSystemThemeKey, value);
  }

  Future<void> setTimetableOnlineQuery(bool value) async {
    if (_timetableOnlineQuery == value) return;
    _timetableOnlineQuery = value;
    notifyListeners();
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_timetableOnlineKey, value);
  }

  /// 设置自定义应用主题色，传 null 恢复默认。
  Future<void> setThemeColor(Color? value) async {
    final argb = value?.toARGB32();
    if (_themeColorValue == argb) return;
    _themeColorValue = argb;
    notifyListeners();
    final sp = await SharedPreferences.getInstance();
    if (argb == null) {
      await sp.remove(_themeColorKey);
    } else {
      await sp.setInt(_themeColorKey, argb);
    }
  }
}
