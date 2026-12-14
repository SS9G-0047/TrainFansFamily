import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/app_endpoints.dart';
import '../../models/trip_record.dart';
import '../trip_service.dart';
import 'account_service.dart';
import 'trip_sync_codec.dart';

/// 单条行程的云端存储状态。
enum TripCloudState {
  /// 当前未登录账号，不同步云端。
  localOnly,

  /// 已登录但还没上传完成。
  pending,

  /// 已上传云端，可在其他设备查看。
  synced,
}

extension TripCloudStateLabel on TripCloudState {
  String get label => switch (this) {
    TripCloudState.localOnly => '未登录',
    TripCloudState.pending => '待上云',
    TripCloudState.synced => '已上云',
  };
}

/// 行程自动云同步。
///
/// 登录后自动把本机行程（含轨迹与线路矢量）加密上传，并按服务端序号增量
/// 拉取其他设备的变更；未登录时完全不联网。同步是后台静默行为，
/// 失败只记录状态，不打扰用户。
class TripSyncService extends ChangeNotifier {
  TripSyncService._();

  static final TripSyncService instance = TripSyncService._();

  static const Duration _debounce = Duration(seconds: 5);
  static const int _maxRounds = 12;
  static const int _maxTripsPerRequest = 4;
  static const int _maxDeletesPerRequest = 20;
  static const int _maxRequestBytes = 3 * 1024 * 1024;

  final AccountService _account = AccountService.instance;
  final TripService _trips = TripService.instance;

  Timer? _timer;
  bool _started = false;
  bool _syncing = false;
  bool _wasLoggedIn = false;
  String? _error;
  DateTime? _lastSyncedAt;
  int _lastSyncedEntries = 0;

  int? _uid;
  int _since = 0;
  Map<String, int> _syncedRevs = {};

  bool get syncing => _syncing;
  String? get error => _error;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  int get lastSyncedEntries => _lastSyncedEntries;

  /// 本机行程总数。
  int get tripCount => _trips.history.length;

  /// 已上传到云端的行程数。
  int get syncedTripCount => _trips.history
      .where((trip) => cloudStateOf(trip) == TripCloudState.synced)
      .length;

  /// 某条行程当前的云端状态。
  TripCloudState cloudStateOf(TripRecord trip) {
    if (!_account.isLoggedIn) return TripCloudState.localOnly;
    if ((_syncedRevs[trip.id] ?? 0) >= trip.revision) {
      return TripCloudState.synced;
    }
    return TripCloudState.pending;
  }

  /// 登录后自动开始监听；重复调用无副作用。
  void initialize() {
    if (_started) return;
    _started = true;
    _wasLoggedIn = _account.isLoggedIn;
    _account.addListener(_onAccountChanged);
    _trips.addListener(_schedule);
    _schedule(delay: const Duration(seconds: 8));
    // 已登录时先把上次同步进度读出来，界面才能正确显示「已上云 / 待上云」。
    final uid = _account.user?.id;
    if (uid != null) _primeState(uid);
  }

  /// 用户手动触发同步。
  Future<void> syncNow() async {
    _timer?.cancel();
    final user = _account.user;
    if (user == null || _syncing || !_account.hasSession) return;
    await _ensureState(user.id);
    if (_uid != user.id) return;

    _syncing = true;
    _error = null;
    notifyListeners();
    var changed = 0;
    try {
      for (var round = 0; round < _maxRounds; round++) {
        final batch = _takeDirtyTrips();
        final tombstones = _trips.pendingTombstones
            .take(_maxDeletesPerRequest)
            .toList();
        final body = <String, dynamic>{
          'since': _since,
          'limit': 20,
          'trips': [
            for (final trip in batch)
              {
                'id': trip.id,
                'rev': trip.revision,
                'updatedAt': trip.updatedAt.millisecondsSinceEpoch,
                'payload': TripSyncCodec.encode(trip),
              },
          ],
          'deletes': [
            for (final tombstone in tombstones)
              {
                'id': tombstone.id,
                'rev': tombstone.revision,
                'updatedAt': tombstone.updatedAt.millisecondsSinceEpoch,
              },
          ],
        };

        final response = await _account.postAuthenticated(
          AppEndpoints.tripSyncPath,
          body,
        );
        if (response.statusCode == 401) {
          await _account.refresh();
          _error = '登录已过期，请重新登录';
          break;
        }
        final data = _decode(response);
        if (response.statusCode != 200 || data?['ok'] != true) {
          _error = _errorOf(data, response.statusCode);
          break;
        }

        final accepted = _stringSet(data!['accepted']);
        final rejected = data['rejected'];
        final rejectedIds = <String>{
          if (rejected is List)
            for (final item in rejected)
              if (item is Map) item['id']?.toString() ?? '',
        };
        for (final trip in batch) {
          if (accepted.contains(trip.id)) {
            _syncedRevs[trip.id] = trip.revision;
            changed++;
          } else if (!rejectedIds.contains(trip.id)) {
            // 服务端已有相同或更新的版本，视为已同步，避免反复重传。
            _syncedRevs[trip.id] = trip.revision;
          }
        }
        final ackedDeletes = {
          for (final tombstone in tombstones)
            if (accepted.contains(tombstone.id)) tombstone.id,
        };
        if (ackedDeletes.isNotEmpty) {
          await _trips.ackTombstones(ackedDeletes);
          changed += ackedDeletes.length;
        }

        changed += await _applyRemote(data['trips']);

        final nextSince = (data['next_since'] as num?)?.toInt() ?? _since;
        if (nextSince > _since) _since = nextSince;

        if (rejectedIds.isNotEmpty) {
          _error = '云端空间不足，部分行程未同步';
          break;
        }

        final hasMore = data['has_more'] == true;
        if (batch.isEmpty && tombstones.isEmpty && !hasMore) break;
        if (!hasMore && batch.isEmpty && tombstones.isEmpty) break;
      }
      _lastSyncedAt = DateTime.now();
      _lastSyncedEntries = changed;
      await _saveState();
    } catch (_) {
      _error = '同步失败，请检查网络后重试';
    } finally {
      _syncing = false;
      notifyListeners();
      // 首次登录可能要上传很多历史行程，单次轮数用完后稍后继续。
      if (_error == null && _hasPending()) {
        _schedule(delay: const Duration(seconds: 3));
      }
    }
  }

  // —— 内部实现 ——

  /// 读取该账号上次的同步进度，读完通知界面刷新状态标记。
  void _primeState(int uid) {
    unawaited(
      _ensureState(uid).then((_) {
        if (_uid == uid) notifyListeners();
      }),
    );
  }

  void _onAccountChanged() {
    final loggedIn = _account.isLoggedIn;
    if (loggedIn == _wasLoggedIn) return;
    _wasLoggedIn = loggedIn;
    if (loggedIn) {
      final uid = _account.user?.id;
      if (uid != null) _primeState(uid);
      _schedule(delay: const Duration(seconds: 1));
    } else {
      _timer?.cancel();
      _syncing = false;
      _error = null;
      _uid = null;
      _since = 0;
      _syncedRevs = {};
      _lastSyncedAt = null;
      _lastSyncedEntries = 0;
      notifyListeners();
    }
  }

  void _schedule({Duration delay = _debounce}) {
    if (!_started || !_account.isLoggedIn) return;
    _timer?.cancel();
    _timer = Timer(delay, syncNow);
  }

  bool _hasPending() {
    if (_trips.pendingTombstones.isNotEmpty) return true;
    for (final trip in _trips.history) {
      if ((_syncedRevs[trip.id] ?? 0) < trip.revision) return true;
    }
    return false;
  }

  List<TripRecord> _takeDirtyTrips() {
    final result = <TripRecord>[];
    var bytes = 0;
    for (final trip in _trips.history) {
      if (result.length >= _maxTripsPerRequest) break;
      final synced = _syncedRevs[trip.id] ?? 0;
      if (synced >= trip.revision) continue;
      final payload = TripSyncCodec.encode(trip);
      final size = utf8.encode(jsonEncode(payload)).length;
      if (result.isNotEmpty && bytes + size > _maxRequestBytes) break;
      result.add(trip);
      bytes += size;
    }
    return result;
  }

  Future<int> _applyRemote(dynamic rawTrips) async {
    if (rawTrips is! List) return 0;
    var changed = 0;
    final records = <TripRecord>[];
    final deleted = <String>[];
    for (final row in rawTrips) {
      if (row is! Map<String, dynamic>) continue;
      final id = row['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final revision = (row['rev'] as num?)?.toInt() ?? 1;
      if (row['deleted'] == true) {
        deleted.add(id);
        _syncedRevs.remove(id);
        continue;
      }
      final payload = row['payload'];
      if (payload is! Map<String, dynamic>) continue;
      final updatedMs = (row['updated_at'] as num?)?.toInt() ?? 0;
      final record = TripSyncCodec.decode(
        payload,
        id: id,
        revision: revision,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          updatedMs > 0 ? updatedMs : DateTime.now().millisecondsSinceEpoch,
        ),
      );
      if (record == null) continue;
      records.add(record);
    }

    if (deleted.isNotEmpty) {
      await _trips.applyCloudDeletions(deleted);
      changed += deleted.length;
    }
    if (records.isNotEmpty) {
      changed += await _trips.mergeCloudTrips(records);
      for (final record in records) {
        final index = _trips.history.indexWhere((r) => r.id == record.id);
        if (index >= 0 && _trips.history[index].revision <= record.revision) {
          _syncedRevs[record.id] = record.revision;
        }
      }
    }
    return changed;
  }

  Future<void> _ensureState(int uid) async {
    if (_uid == uid) return;
    _uid = uid;
    _since = 0;
    _syncedRevs = {};
    _lastSyncedAt = null;
    _lastSyncedEntries = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      _since = prefs.getInt('trip_sync_since_$uid') ?? 0;
      _lastSyncedEntries = prefs.getInt('trip_sync_count_$uid') ?? 0;
      final at = prefs.getInt('trip_sync_at_$uid');
      if (at != null) {
        _lastSyncedAt = DateTime.fromMillisecondsSinceEpoch(at);
      }
      final raw = prefs.getString('trip_sync_revs_$uid');
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            if (value is num) _syncedRevs[key.toString()] = value.toInt();
          });
        }
      }
    } catch (_) {
      // 读取失败时按首次同步处理。
    }
  }

  Future<void> _saveState() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('trip_sync_since_$uid', _since);
      await prefs.setString('trip_sync_revs_$uid', jsonEncode(_syncedRevs));
      if (_lastSyncedAt != null) {
        await prefs.setInt(
          'trip_sync_at_$uid',
          _lastSyncedAt!.millisecondsSinceEpoch,
        );
      }
      await prefs.setInt('trip_sync_count_$uid', _lastSyncedEntries);
    } catch (_) {
      // 忽略持久化失败，下次同步重新计算即可。
    }
  }

  Map<String, dynamic>? _decode(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Set<String> _stringSet(dynamic value) {
    if (value is! List) return {};
    return {for (final item in value) item.toString()};
  }

  String _errorOf(Map<String, dynamic>? data, int statusCode) {
    final message = data?['error']?.toString().trim() ?? '';
    if (message.isNotEmpty) return message;
    if (statusCode == 404) return '行程同步服务暂未开放';
    return '同步失败（$statusCode），请稍后重试';
  }
}
