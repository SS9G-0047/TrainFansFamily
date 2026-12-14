// 使用条款同意状态
//
// 规则（与《使用条款》一致）：
//   - 未同意条款不得使用本应用，启动时强制阅读并同意；
//   - 用户可随时在「系统设置 - 使用条款」撤回同意，撤回后立即退回条款页，
//     须再次同意才能继续使用；
//   - 条款更新（[currentVersion] +1）时，旧版本的同意一律视为未同意，
//     需要重新阅读并同意；
//   - 行程功能的定位采集需要「单独同意」，与条款同意分开记录。

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TermsService extends ChangeNotifier {
  TermsService._();
  static final TermsService instance = TermsService._();

  /// 当前条款版本。**修改条款内容时必须 +1**，已同意的用户会被要求重新同意。
  static const int currentVersion = 2;

  /// 条款最后更新日期（展示用）
  static const String updatedAt = '2026/12/13';

  static const String _kVersion = 'terms_accepted_version';
  static const String _kAcceptedAt = 'terms_accepted_at';
  static const String _kTripConsent = 'terms_trip_location_consent';

  bool _ready = false;
  int _acceptedVersion = 0;
  int _acceptedAt = 0;
  bool _tripConsent = false;

  bool get ready => _ready;
  bool get accepted => _acceptedVersion >= currentVersion;

  DateTime? get acceptedAt => _acceptedAt == 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(_acceptedAt);

  /// 是否已单独同意行程功能的连续位置采集
  bool get tripConsent => _tripConsent;

  Future<void> initialize() async {
    if (_ready) return;
    try {
      final sp = await SharedPreferences.getInstance();
      _acceptedVersion = sp.getInt(_kVersion) ?? 0;
      _acceptedAt = sp.getInt(_kAcceptedAt) ?? 0;
      _tripConsent = sp.getBool(_kTripConsent) ?? false;
    } catch (_) {
      // 读不到就当未同意，强制走条款页
    } finally {
      _ready = true;
      notifyListeners();
    }
  }

  Future<void> accept() async {
    _acceptedVersion = currentVersion;
    _acceptedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_kVersion, _acceptedVersion);
      await sp.setInt(_kAcceptedAt, _acceptedAt);
    } catch (_) {
      // 写失败只影响下次启动，本次已同意
    }
  }

  /// 撤回同意：立即生效，本次使用中也会退回条款页
  Future<void> revoke() async {
    _acceptedVersion = 0;
    _acceptedAt = 0;
    _tripConsent = false;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove(_kVersion);
      await sp.remove(_kAcceptedAt);
      await sp.remove(_kTripConsent);
    } catch (_) {
      // 同上
    }
  }

  /// 记录行程定位采集的单独同意
  Future<void> grantTripConsent() async {
    if (_tripConsent) return;
    _tripConsent = true;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kTripConsent, true);
    } catch (_) {
      // 写失败只影响下次启动
    }
  }
}
