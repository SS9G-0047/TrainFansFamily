/// 车迷驿账号（手机号 + 短信验证码）的当前用户信息。
///
/// 字段与官网 `/api/account/me` 返回一致；手机号只属于本人，展示时
/// 设置页用 [maskedPhone] 脱敏，账号详情页才显示完整号码。
class AccountUser {
  const AccountUser({
    required this.id,
    required this.phone,
    required this.nickname,
    required this.status,
    required this.statusLabel,
    this.isDeveloper = false,
    required this.createdAt,
    required this.lastLoginAt,
    required this.loginCount,
  });

  final int id;
  final String phone;
  final String nickname;
  final String status;
  final String statusLabel;

  /// 官网后台授予的开发者权限（用于时间快进等调试能力）。
  final bool isDeveloper;

  final String createdAt;
  final String lastLoginAt;
  final int loginCount;

  bool get isActive => status == 'active';

  String get maskedPhone {
    if (phone.length != 11) return phone;
    return '${phone.substring(0, 3)}****${phone.substring(7)}';
  }

  String get displayName => nickname.trim().isNotEmpty ? nickname : maskedPhone;

  factory AccountUser.fromJson(Map<String, dynamic> json) {
    return AccountUser(
      id: (json['id'] as num?)?.toInt() ?? 0,
      phone: json['phone']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '',
      status: json['status']?.toString() ?? 'active',
      statusLabel: json['status_label']?.toString() ?? '正常',
      isDeveloper: json['is_developer'] == true,
      createdAt: json['created_at']?.toString() ?? '',
      lastLoginAt: json['last_login_at']?.toString() ?? '',
      loginCount: (json['login_count'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'phone': phone,
    'nickname': nickname,
    'status': status,
    'status_label': statusLabel,
    'is_developer': isDeveloper,
    'created_at': createdAt,
    'last_login_at': lastLoginAt,
    'login_count': loginCount,
  };
}
