import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_endpoints.dart';

/// 单条公告（滚动公告与弹窗公告共用）
class Announcement {
  final String id;

  /// notice / warning / critical
  final String type;

  /// 服务端给出的类型中文名，如「提醒」「警告」
  final String typeLabel;

  /// Markdown 原文
  final String markdown;

  /// 服务端渲染好的 HTML（本端不解析，仅保留字段）
  final String html;

  final String updatedAt;

  const Announcement({
    required this.id,
    required this.type,
    required this.typeLabel,
    required this.markdown,
    required this.html,
    required this.updatedAt,
  });

  factory Announcement.fromJson(Map<String, dynamic> json) {
    return Announcement(
      id: json['id']?.toString() ?? '',
      type: json['type'] as String? ?? 'notice',
      typeLabel: json['typeLabel'] as String? ?? '',
      markdown: json['markdown'] as String? ?? '',
      html: json['html'] as String? ?? '',
      updatedAt: json['updatedAt']?.toString() ?? '',
    );
  }

  /// 去掉 Markdown 标记后的纯文本，用于顶部滚动条
  String get plainText {
    var text = markdown.replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '');
    text = text.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]*\)'),
      (m) => m[1] ?? '',
    );
    text = text.replaceAllMapped(
      RegExp(r'^\s{0,3}(#{1,6}|>|[-+*]|\d+\.)\s+', multiLine: true),
      (_) => '',
    );
    text = text.replaceAll(RegExp(r'[`*_~]'), '');
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return text;
  }
}

/// 公告接口返回结构
class AnnouncementFeed {
  final List<Announcement> tickers;
  final Announcement? popup;

  const AnnouncementFeed({required this.tickers, this.popup});

  factory AnnouncementFeed.fromJson(Map<String, dynamic> json) {
    final rawTickers = json['tickers'];
    final tickers = <Announcement>[
      if (rawTickers is List)
        for (final item in rawTickers)
          if (item is Map<String, dynamic>) Announcement.fromJson(item),
    ];
    final rawPopup = json['popup'];
    return AnnouncementFeed(
      tickers: tickers.where((a) => a.plainText.isNotEmpty).toList(),
      popup: rawPopup is Map<String, dynamic>
          ? Announcement.fromJson(rawPopup)
          : null,
    );
  }
}

/// 站点公告服务
///
/// 滚动公告：首页顶部循环滚动展示。
/// 弹窗公告：进入首页时弹出，同一 id 默认只展示一次。
class AnnouncementService extends ChangeNotifier {
  AnnouncementService._();

  static final AnnouncementService instance = AnnouncementService._();

  /// 弹窗公告已读记录前缀（后接公告 id）
  static const String _seenPrefix = 'ann_popup_seen_';

  final Dio _dio = Dio();

  AnnouncementFeed? _feed;
  Future<AnnouncementFeed?>? _inflight;
  bool _loaded = false;

  AnnouncementFeed? get feed => _feed;

  List<Announcement> get tickers => _feed?.tickers ?? const [];

  Announcement? get popup => _feed?.popup;

  /// 拉取公告，默认整个进程只拉一次
  ///
  /// 请求进行中时复用同一个 Future，避免调用方拿到 null 以为没有公告。
  Future<AnnouncementFeed?> load({bool force = false}) {
    if (_loaded && !force) return Future.value(_feed);
    return _inflight ??= _fetchFeed().whenComplete(() => _inflight = null);
  }

  Future<AnnouncementFeed?> _fetchFeed() async {
    try {
      final response = await _dio.get(
        AppEndpoints.announcementsUrl,
        options: Options(
          headers: {
            'Accept': 'application/json',
            'Cache-Control': 'no-store',
          },
          receiveTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 8),
        ),
      );
      final data = response.data;
      if (data is Map<String, dynamic>) {
        _feed = AnnouncementFeed.fromJson(data);
        _loaded = true;
        debugPrint(
          '[Announcement] 公告加载完成: '
          '滚动 ${_feed!.tickers.length} 条, 弹窗 ${_feed!.popup?.id ?? "无"}',
        );
        notifyListeners();
      }
    } catch (e) {
      // 公告是附加信息，拉取失败不打扰用户
      debugPrint('[Announcement] 公告加载失败: $e');
    }
    return _feed;
  }

  /// 弹窗公告是否已经展示过
  Future<bool> hasSeenPopup(String id) async {
    if (id.isEmpty) return true;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_seenPrefix + id) ?? false;
  }

  /// 标记弹窗公告已展示，同一 id 不再弹出
  Future<void> markPopupSeen(String id) async {
    if (id.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_seenPrefix + id, true);
  }
}
