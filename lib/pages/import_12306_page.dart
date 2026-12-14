import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/ticket_12306_order.dart';
import '../models/trip_record.dart';
import '../services/ticket_12306/ticket_12306_auth_settings.dart';
import '../services/ticket_12306/ticket_12306_service.dart';
import '../services/trip_service.dart';
import 'ticket_12306_settings_page.dart';

/// 从 12306 导入行程：查询本机登录账号的订单/车票，勾选后写入行程记录。
///
/// 导入的行程只包含车次、起讫站、时间、席别、票价等票面信息，
/// 不含定位轨迹；导入后长期保留，只有用户删除或注销账号时才会消失。
class Import12306Page extends StatefulWidget {
  const Import12306Page({super.key});

  @override
  State<Import12306Page> createState() => _Import12306PageState();
}

class _Import12306PageState extends State<Import12306Page> {
  final Ticket12306Service _service = Ticket12306Service();
  final TripService _tripService = TripService.instance;

  Ticket12306Credentials? _credentials;
  bool _loadingCredentials = true;
  bool _credentialsExpired = false;
  List<Ticket12306Order> _orders = const [];
  final Set<String> _selectedKeys = {};
  final Set<String> _importedKeys = {};
  Set<String> _existingKeys = const {};
  bool _querying = false;
  bool _importing = false;
  bool _extendedLoaded = false;
  String? _message;
  bool _messageIsError = false;

  List<Ticket12306Order> get _selectableOrders => _orders
      .where(
        (order) =>
            order.canImport &&
            !_importedKeys.contains(order.dedupKey) &&
            !_existingKeys.contains(order.dedupKey),
      )
      .toList(growable: false);

  int get _existingCount => _orders
      .where(
        (order) => order.canImport && _existingKeys.contains(order.dedupKey),
      )
      .length;

  @override
  void initState() {
    super.initState();
    _loadCredentials();
  }

  @override
  void dispose() {
    _service.dispose();
    super.dispose();
  }

  Future<void> _loadCredentials() async {
    final credentials = await Ticket12306AuthSettings.load();
    if (!mounted) return;
    final usable = credentials?.isComplete ?? false;
    if (usable) _service.restoreCredentials(credentials!);
    setState(() {
      _credentials = usable ? credentials : null;
      _loadingCredentials = false;
      _credentialsExpired = credentials != null && !usable;
    });
    if (usable) await _loadTrips();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const Ticket12306SettingsPage()),
    );
    if (!mounted) return;
    final credentials = await Ticket12306AuthSettings.load();
    if (!mounted) return;
    final usable = credentials?.isComplete ?? false;
    if (usable) _service.restoreCredentials(credentials!);
    final changed = !_sameCredentials(
      _credentials,
      usable ? credentials : null,
    );
    setState(() {
      _credentials = usable ? credentials : null;
      _credentialsExpired = credentials != null && !usable;
      if (!usable || changed) {
        _orders = const [];
        _extendedLoaded = false;
        _selectedKeys.clear();
        _existingKeys = const {};
        _message = null;
        _messageIsError = false;
      }
    });
    if (usable && changed) await _loadTrips();
  }

  bool _sameCredentials(
    Ticket12306Credentials? first,
    Ticket12306Credentials? second,
  ) {
    if (first == null || second == null) return first == second;
    return jsonEncode(first.toJson()) == jsonEncode(second.toJson());
  }

  Set<String> _existingImportKeys(List<Ticket12306Order> orders) {
    final keys = _tripService.history
        .map((r) => r.importKey)
        .where((key) => key.isNotEmpty)
        .toSet();
    return orders
        .where((order) => keys.contains(order.dedupKey))
        .map((order) => order.dedupKey)
        .toSet();
  }

  Future<void> _loadTrips() async {
    final credentials = _credentials;
    if (credentials == null || _querying) return;
    setState(() {
      _querying = true;
      _selectedKeys.clear();
      _existingKeys = const {};
      _message = null;
      _messageIsError = false;
    });
    try {
      var invoiceVerified = credentials.invoiceVerified;
      String? warning;
      try {
        final state = await _service.checkCredentials();
        if (!mounted) return;
        if (!state.loginValid) {
          await _markCredentialsExpired();
          return;
        }
        if (credentials.invoiceVerified && !state.invoiceVerified) {
          warning = '人证核验凭证已过期，本次只加载近 1 个月订单，请前往设置重新核验';
        }
        invoiceVerified = state.invoiceVerified;
        if (invoiceVerified != credentials.invoiceVerified) {
          await _persistCredentials(invoiceVerified: invoiceVerified);
        }
      } catch (_) {
        // 检查失败不阻断查询，订单接口本身还会再判断一次登录状态。
      }
      if (!mounted) return;

      final orders = await _service.queryOrderTrips();
      if (!mounted) return;

      var merged = orders;
      var extendedLoaded = false;
      if (invoiceVerified) {
        try {
          merged = Ticket12306Service.mergeTrips(
            merged,
            await _service.queryPersonalTrips(),
          );
          extendedLoaded = true;
        } on Ticket12306AuthException {
          warning ??= '人证核验已失效，本次只加载了近期订单，请前往设置重新核验';
          invoiceVerified = false;
        } catch (error) {
          warning ??= '本人车票加载失败：$error';
        }
        if (invoiceVerified) {
          try {
            merged = Ticket12306Service.mergeTrips(
              merged,
              await _service.queryInvoiceTrips(),
            );
            extendedLoaded = true;
          } on Ticket12306AuthException {
            warning ??= '人证核验已失效，本次只加载了近期订单，请前往设置重新核验';
            invoiceVerified = false;
          } catch (error) {
            warning ??= '电子发票行程加载失败：$error';
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _orders = merged;
        _existingKeys = _existingImportKeys(merged);
        _extendedLoaded = extendedLoaded;
        _messageIsError = warning != null;
        _message =
            warning ??
            (merged.isEmpty ? '近 1 个月没有可导入行程' : '共查询到 ${merged.length} 张车票');
      });
      await _persistCredentials(invoiceVerified: invoiceVerified);
    } on Ticket12306AuthException {
      await _markCredentialsExpired();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _messageIsError = true;
        _message = '查询订单失败：$error';
      });
    } finally {
      if (mounted) setState(() => _querying = false);
    }
  }

  Future<void> _markCredentialsExpired() async {
    await Ticket12306AuthSettings.clear();
    _service.clearSession();
    if (!mounted) return;
    setState(() {
      _credentials = null;
      _credentialsExpired = true;
      _orders = const [];
      _extendedLoaded = false;
      _selectedKeys.clear();
      _existingKeys = const {};
      _message = null;
      _messageIsError = false;
    });
  }

  /// 查询会刷新 Cookie 有效期，顺手把最新凭证写回本机。
  Future<void> _persistCredentials({required bool invoiceVerified}) async {
    final credentials = _credentials;
    if (credentials == null) return;
    final updated = _service.exportCredentials(
      invoiceVerified: invoiceVerified,
      loginAt: credentials.loginAt,
    );
    if (updated.cookies.isEmpty) return;
    await Ticket12306AuthSettings.save(updated);
    if (!mounted) return;
    setState(() => _credentials = updated);
  }

  Future<void> _importSelected() async {
    final selected = _orders
        .where((order) => _selectedKeys.contains(order.dedupKey))
        .toList(growable: false);
    if (selected.isEmpty || _importing) return;

    setState(() {
      _importing = true;
      _message = null;
      _messageIsError = false;
    });
    try {
      final baseId = DateTime.now().microsecondsSinceEpoch;
      final added = await _tripService.addImportedTrips([
        for (var i = 0; i < selected.length; i++)
          _toTripRecord(selected[i], '${baseId}_$i'),
      ]);
      if (!mounted) return;
      if (added == 0) {
        setState(() {
          _message = '所选车票都已导入过';
          _messageIsError = false;
        });
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已导入 $added 条行程')));
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _messageIsError = true;
        _message = '导入失败：$error';
      });
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  TripRecord _toTripRecord(Ticket12306Order order, String id) {
    return TripRecord(
      id: id,
      tripType: TripType.train,
      tripName: '',
      identifier: order.trainCode,
      startedAt: order.startTime,
      endedAt: order.arriveTime,
      points: const [],
      source: TripSource.rail12306,
      fromStation: order.fromStation,
      toStation: order.toStation,
      seatType: order.seatType,
      seatName: order.seatNumber ?? '',
      price: order.price,
      railwayDistanceKm: order.distance,
      importKey: order.dedupKey,
      locationTracked: false,
    );
  }

  void _toggleAll(bool? selected) {
    setState(() {
      if (selected == true) {
        _selectedKeys.addAll(_selectableOrders.map((order) => order.dedupKey));
      } else {
        _selectedKeys.clear();
      }
    });
  }

  void _toggleOrder(Ticket12306Order order, bool? selected) {
    setState(() {
      if (selected == true) {
        _selectedKeys.add(order.dedupKey);
      } else {
        _selectedKeys.remove(order.dedupKey);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final credentials = _credentials;
    final selectable = _selectableOrders;
    final allSelected =
        selectable.isNotEmpty &&
        selectable.every((order) => _selectedKeys.contains(order.dedupKey));

    return Scaffold(
      appBar: AppBar(title: const Text('从 12306 导入')),
      body: _loadingCredentials
          ? const Center(child: CircularProgressIndicator())
          : credentials == null || _credentialsExpired
          ? _buildCredentialsProblem(scheme)
          : RefreshIndicator(
              onRefresh: _loadTrips,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                children: [
                  _buildAccountCard(scheme, credentials),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Icon(Icons.train_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '选择待导入车票',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: '重新查询',
                        onPressed: _querying || _importing ? null : _loadTrips,
                        icon: _querying
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '读取近 1 个月的 12306 订单；完成人证核验后可加载电子发票和本人车票。'
                    '勾选后一次性写入行程，不会重复导入。',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                  if (!credentials.invoiceVerified)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Card(
                        color: scheme.surfaceContainerHighest,
                        child: ListTile(
                          leading: const Icon(Icons.info_outline),
                          title: const Text('未完成人证核验'),
                          subtitle: const Text('只能导入近 1 个月订单；核验后可导入更早的车票'),
                          trailing: TextButton(
                            onPressed: _openSettings,
                            child: const Text('去核验'),
                          ),
                        ),
                      ),
                    ),
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _message!,
                        style: TextStyle(
                          color: _messageIsError
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (_querying)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  if (selectable.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: allSelected,
                      onChanged: _importing || _querying ? null : _toggleAll,
                      title: Text(
                        '全选可导入车票（${selectable.length}）'
                        '${_existingCount > 0 ? '，另有 $_existingCount 张已在历史行程中' : ''}',
                      ),
                    ),
                  ],
                  for (final order in _orders) ...[
                    _buildOrderTile(order),
                    const SizedBox(height: 6),
                  ],
                  if (_orders.isEmpty && !_querying)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: Text(
                          credentials.invoiceVerified
                              ? '近 1 个月没有查询到 12306 订单'
                              : '近 1 个月没有查询到订单，可完成人证核验后加载更早行程',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                ],
              ),
            ),
      bottomNavigationBar: credentials == null || _credentialsExpired
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                child: FilledButton.icon(
                  onPressed: _selectedKeys.isEmpty || _importing
                      ? null
                      : _importSelected,
                  icon: _importing
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_done),
                  label: Text('导入所选 ${_selectedKeys.length} 条行程'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildCredentialsProblem(ColorScheme scheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.account_circle_outlined,
              size: 56,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              _credentialsExpired ? '12306 登录已过期' : '还没有登录 12306',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              '登录后只读取你自己的订单与车票，凭证仅保存在本机。',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _openSettings,
              icon: const Icon(Icons.login),
              label: const Text('去登录'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAccountCard(
    ColorScheme scheme,
    Ticket12306Credentials credentials,
  ) {
    return Card(
      child: ListTile(
        leading: Icon(Icons.verified_user, color: scheme.primary),
        title: Text(
          credentials.username.isEmpty ? '已登录 12306' : credentials.username,
        ),
        subtitle: Text(
          _extendedLoaded
              ? '已加载订单、本人车票与电子发票'
              : credentials.invoiceVerified
              ? '已通过人证核验'
              : '仅加载近 1 个月订单',
        ),
        trailing: TextButton(
          onPressed: _openSettings,
          child: const Text('切换账号'),
        ),
      ),
    );
  }

  Widget _buildOrderTile(Ticket12306Order order) {
    final scheme = Theme.of(context).colorScheme;
    final imported = _importedKeys.contains(order.dedupKey);
    final exists = _existingKeys.contains(order.dedupKey);
    final enabled =
        order.canImport && !imported && !exists && !_importing && !_querying;
    final seat = order.seatDisplay;

    return Card(
      margin: EdgeInsets.zero,
      child: CheckboxListTile(
        value: _selectedKeys.contains(order.dedupKey),
        onChanged: enabled ? (value) => _toggleOrder(order, value) : null,
        controlAffinity: ListTileControlAffinity.leading,
        secondary: imported
            ? const Icon(Icons.check_circle, color: Colors.green)
            : null,
        title: Row(
          children: [
            Text(
              order.trainCode,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${order.fromStation} → ${order.toStation}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 2),
            Text(
              '${_formatDateTime(order.startTime)} 开'
              '${order.arriveTime == null ? '' : ' · ${_formatDateTime(order.arriveTime!)} 到'}',
            ),
            Text(
              [
                if (seat.isNotEmpty) seat,
                if (order.price > 0) '¥${order.price.toStringAsFixed(2)}',
                if (order.distance > 0)
                  '${order.distance.toStringAsFixed(0)} km',
                if (order.statusText.isNotEmpty) order.statusText,
              ].join(' · '),
            ),
            if (imported)
              Text('已导入', style: TextStyle(color: scheme.primary, fontSize: 12))
            else if (exists)
              Text(
                '历史行程中已有这张票',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              )
            else if (!order.canImport)
              Text(
                '该车票不可作为行程导入',
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
          ],
        ),
        isThreeLine: true,
      ),
    );
  }

  String _formatDateTime(DateTime value) {
    return '${value.year}-${_two(value.month)}-${_two(value.day)} '
        '${_two(value.hour)}:${_two(value.minute)}';
  }

  String _two(int value) => value.toString().padLeft(2, '0');
}
