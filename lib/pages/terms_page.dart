// 使用条款页面
//
// 两种用法：
//   1. 条款闸门（[reviewOnly] = false）：未同意时作为首屏，必须滑动到末尾、
//      勾选「我已阅读并同意」后才能进入应用；点「不同意」可退出应用。
//   2. 设置里查看（[reviewOnly] = true）：只读展示，带返回按钮。
//
// ⚠️ 条款文本改动时，务必同步把 TermsService.currentVersion +1，
//    否则老用户不会被要求重新同意。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/terms_service.dart';

/// 条款正文。轻量标记：`#` / `##` / `###` 标题、`-` 项目符号、`>` 提示、
/// `---` 分割线、`**粗体**`，其余按正文段落渲染。
const String _termsText = '''
# 「车迷驿」使用条款与隐私规则

**运营者**：京局京段SS9G-0047（个人开发者）
**联系方式**：rightsfeedback@163.com
**最后更新**：2026/12/13

> 请在使用前完整阅读本规则，特别是**加粗部分**。
> 本软件可**完全不注册**使用； 注册与否只决定一件事：**您的行程是否上云多端同步**。

---

## 一、这是什么

「车迷驿」是个人开发者京局京段SS9G-0047 自行制作并运营的铁路信息查询工具，**与中国国家铁路集团、中国国家铁路局、铁路12306 无任何关联，未获其任何授权、认可或合作**。

功能：车次与时刻表查询、铁路地图、行程轨迹记录（轨迹／平均速度／纪念海报）、12306 行程导入、**账号多端同步**、**行程共享**。

本软件**不售票、不出票、不办改签退票、不查余票、不做候补**，购票以铁路12306官方渠道为准。
展示的路徽、车组及主体标识仅用于指代对应主体，权利归原权利方；认为侵权的，通知我们即整改。

---

## 二、两种用法，先选一个

| | **游客模式（默认）** | **账号模式** |
| :--- | :--- | :--- |
| 要什么 | 什么都不用 | 手机号 + 验证码，并**签署《行程共享协议》** |
| 车次查询 / 地图 / 12306导入 | ✅ | ✅ |
| 行程记录 | ✅ **只存本机** | ✅ 本机 + **上传服务器多端同步** |
| 换设备看行程 | ❌ | ✅ |
| 发到社区 | ❌ | ✅（按共享协议选粒度） |
| 收手机号 | 否 | 是 |

**不注册、不签共享协议，不影响您使用上表左列的全部功能。我们不会以"必须同意"为由卡住基本功能。**

**签署《行程共享协议》是开通账号的前提**——因为账号的唯一用途就是把您的行程同步到云端并在您选择时对外展示，不上传就无从同步。该协议可随时撤回，撤回即降级回游客模式。

---

## 三、账号注册与登录

1. 本软件使用**手机号 + 短信验证码**注册，不设密码。手机号仅用于识别账号、同步行程与账号安全。
2. 您须使用**本人实际控制**的手机号。**不满 14 周岁不得注册账号**，只能用游客模式。
3. 验证码仅作当次核验，**校验通过即失效，不落库保存**。
4. 短信由我们接入的第三方消息服务 **Spug 推送助手（push.spug.cc）** 发送。为发出短信，您的手机号会经该服务传输；其使用平台官方固定模板（10 分钟有效、内容不可改），**我们不向其提供手机号以外的任何信息，该服务完全不接触您的行程数据**。
5. 同一手机号对应一个账号；可在「设置 — 账号」中换绑。
6. 不得冒用他人号码、批量注册、刷接口或扒数据。

---

## 四、位置信息怎么用（重点阅读）

位置属于**敏感个人信息**。本软件**启动时不索要任何位置权限**，均在您主动触发时单独弹窗征得**单独同意**。

| 功能 | 怎么采 | 后台 | 存在哪 |
| :--- | :--- | :--- | :--- |
| **铁路地图** | 打开地图页期间持续采，离开即停 | **否** | 仅本机内存画点，**不上传、不落盘** |
| **行程记录** | 开始行程本身**不采位置**；您开启定位后约每 **1 秒**一次，同时读取设备加速度 | **是**，锁屏/切后台不停 | **游客：仅本机**；**账号：本机 + 服务器（境内）** |
| **12306 导入** | 不采位置 | — | 游客仅本机；账号同步上云 |
| **线路矢量** | 详情页请求一次走向，**只发日期、车次、起讫站名，不发位置** | — | 折线随行程存（本机／云端同上） |

### 4.1 为什么行程定位必须连续、高频、后台
相邻停站间列车可能只跑几分钟，采稀了对不上站；乘车动辄数小时，您必然锁屏或切应用，只采前台轨迹全是洞；设备方向、基站等粗略数据还原不出运行路径。后台位置权限**只服务于行程轨迹这一项**。

### 4.2 限制措施
- 只在您开启行程定位后采，随时一键"停止定位"；没开定位时一点位置都不采。
- 连续定位超 **【72】小时**自动暂停并询问。
- 定位期间常驻通知提示"正在记录定位轨迹"。
- 上限每 1 秒一次，只取位置、时间与设备加速度，不碰通讯录、短信、应用列表。
- 加速度仅在本机用于校验速度、剔除定位漂移产生的异常轨迹点，原始加速度数据不保存、不上传。
- 不用于广告、画像、算法训练。

### 4.3 授权与拒绝权
首次开启行程定位时单独弹窗说明频率、前后台范围、时长、用途及"账号模式下会上传同步"，征得单独同意。可随时在系统设置关闭或降为"仅使用期间允许"。
**拒绝后**：地图蓝点与轨迹不可用，**行程照常能记（只是没轨迹）**，车次查询、12306 导入不受影响；不重复索要。选"模糊位置"则精度下降、功能仍可用。撤回不影响撤回前已基于同意进行的处理。

---

## 五、我们碰到您哪些数据

| 信息项 | 谁会采 | 目的 | 存哪 | 多久 |
| :--- | :--- | :--- | :--- | :--- |
| 手机号 | 仅账号模式 | 身份识别、同步、账号安全 | 服务器（中国境内） | 账号存续期，**注销后 15 日内删除或匿名化** |
| 短信验证码 | 仅账号模式 | 当次核验 | 不落库 | **校验即失效** |
| 昵称 | 仅账号模式，自愿填 | 多端与社区展示 | 服务器 | 注销即删 |
| 精确位置／轨迹 | 行程定位 | 画轨迹、算均速、同步 | **游客仅本机；账号本机+服务器** | 用户请求删除或注销后立即停止业务使用，15天内删除 |
| 12306 票面（车次、起讫站、时刻、席别、座位、票价、里程） | 您主动导入 | 生成本地行程 | 游客本机；账号上云 | 不含轨迹，**长期保留至您删除或注销** |
| 12306 Cookie／密码 | 您主动登录 | 维持导入会话 | **仅本机**（Cookie 进应用存储，密码进系统安全存储），**绝不上传** | 退出登录即清 |
| 设备标识、访问日志 | 运行时自动产生 | 防刷、排障、安全审计 | 服务器 | **不少于 6 个月**，届满即删 |

全部存于**中国境内**，不向境外传输。除短信通道 Spug、线路推演服务、网络代理 Cloudflare（仅转发、接口不缓存）外，不向任何第三方提供。

---

## 六、存多久、怎么删、怎么注销

1. **本机**：轨迹行程用户请求删除后立即删除；12306 导入行程长期保留至您删。删单条或一键清空**即时生效、不可恢复，不用找我们**。
2. **云端（账号模式）**：删一条行程 → 界面立即不显示，**72 小时内**从服务器彻底删除，备份副本 **30 日**内随轮转清除；期间不用于任何业务用途。
3. **注销账号**：「设置 — 账号 — 注销账号」，**自助即时办理，无需人工审核**。注销后手机号、昵称即删或匿名化，云端行程按第 2 项清除，本机数据同时清空。**注销不可撤销，请先导出。**
4. **撤回共享协议**：等于把账号降级回游客模式——停止一切上传，已上传的按第 2 项清除，本机行程继续保留。**撤回不影响您继续使用车次查询、地图与本机行程。**
5. **备份提示**：系统云备份可能留有副本，彻底清除请在系统备份里也删一次。
6. **纪念海报**本机生成，发不发您定。
7. **法定留存例外**：网络日志不少于六个月（《网络安全法》第二十一条），仅用于安全与排障，届满即删。
8. **停止服务**：提前 **【30】日**应用内弹窗告知，开放导出入口至停服之日；停服日起 **【15】日内**（最迟 17 日）删除或匿名化全部账号与云端行程，不可恢复。

---

## 七、12306 导入（可选）

1. 需您主动登录**本人** 12306 账号；本软件与 12306 无关联，登录是您与 12306 之间的独立行为，遵守其协议。
2. **Cookie 只进应用本地存储、密码只进系统安全存储，绝不上传、绝不给第三方**（账号模式也只同步票面行程，不同步凭证）。
3. 只读本人订单、车票、电子发票，**不做任何票务操作**，不代您操作账号。
4. 随时在「设置 — 12306 账号」退出，退出即清凭证。**建议用完即退，共享设备务必退出。**
5. 因 12306 接口调整、账号异常、核验失效致导入失败的，不担责。

---

## 八、未成年人

- **不满 14 周岁不得注册账号，不得使用行程共享**，仅可用游客模式的车次查询。
- 确需使用行程定位功能，须监护人陪同阅读本规则并**单独同意**；监护人可随时拒绝或撤回，不影响其余功能。

---

## 九、行程共享

**默认关闭，且只有在账号模式下才可能出现。** 想发到社区须另读并同意《行程共享协议》；没签之前行程不对外可见。签了之后也**只上传您亲手点"发布"的那一条**，粒度由您选（精确轨迹／仅站序／仅车次，默认仅站序），**手机号永不对外展示，不提供实时位置共享**。具体见该协议。

---

## 十、您的权利与反馈

查阅、更正、导出、删除行程，换绑手机号，注销账号，撤回同意——**全部在「设置」内自助完成**，不设人工审核门槛。
投诉、举报、侵权通知发至 **rightsfeedback@163.com**，**【15】个工作日**内答复。

---

## 十一、数据准确性

列车位置与速度由定位数据与公开信息推算，受遮挡、漂移、隧道、源延迟影响可能有误差。
**测速非计量器具，不作超速依据；位置不作误车、错乘、改退票依据；一切以12306及车站公告为准。**

---

## 十二、条款更新

提前 **【7】日**在应用内显著位置公示；涉及手机号、位置采集方式、范围、保存期限或同步方式变更的，**重新征得您同意**。不同意可停用、降级为游客或注销。

---

## 十三、其他

1. 遵守法律法规，不得刷接口、扒数据、发违法内容。
2. 本软件按"现状"提供；因自身技术故障造成的直接损失依法处理，本条免责不排除依法不能排除的责任。
3. 适用中华人民共和国法律，争议协商不成由北京人民法院管辖。
4. **"日"均指自然日**；**"删除"**指从界面及服务器/本机存储移除且不可恢复；**"注销"**指删除账号标识及其关联全部信息。

---

**运营者**：京局京段SS9G-0047（个人开发者）
**联系方式**：rightsfeedback@163.com
''';

class TermsPage extends StatefulWidget {
  /// true = 已同意后从设置里查看，只读展示、带返回；false = 首屏条款闸门
  final bool reviewOnly;

  const TermsPage({super.key, this.reviewOnly = false});

  @override
  State<TermsPage> createState() => _TermsPageState();
}

class _TermsPageState extends State<TermsPage> {
  final ScrollController _scroll = ScrollController();
  bool _atBottom = false;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // 内容不足一屏时无需滑动，直接视为已读完
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_scroll.position.maxScrollExtent <= 0) {
        setState(() => _atBottom = true);
      }
    });
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_atBottom || !_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.maxScrollExtent - p.pixels <= 32) {
      setState(() => _atBottom = true);
    }
  }

  Future<void> _agree() async {
    await TermsService.instance.accept();
    if (!mounted) return;
    if (widget.reviewOnly) Navigator.of(context).pop();
  }

  Future<void> _decline() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('不同意使用条款'),
        content: const Text('不同意将无法使用本应用。您可以退出应用，或继续阅读条款。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('我再看看'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('退出应用'),
          ),
        ],
      ),
    );
    if (leave == true) {
      await SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('使用条款'),
        automaticallyImplyLeading: widget.reviewOnly,
      ),
      body: Scrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _buildContent(context),
          ),
        ),
      ),
      bottomNavigationBar: widget.reviewOnly ? null : _buildAgreeBar(scheme),
    );
  }

  Widget _buildAgreeBar(ColorScheme scheme) {
    final canAgree = _atBottom && _checked;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!_atBottom)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  '请向下滑动阅读至条款末尾',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            Row(
              children: [
                Checkbox(
                  value: _checked,
                  onChanged: _atBottom
                      ? (v) => setState(() => _checked = v ?? false)
                      : null,
                ),
                Expanded(
                  child: GestureDetector(
                    onTap: _atBottom
                        ? () => setState(() => _checked = !_checked)
                        : null,
                    child: Text(
                      '我已完整阅读并同意《使用条款》',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _decline,
                    child: const Text('不同意'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: canAgree ? _agree : null,
                    child: const Text('同意并进入'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    final blocks = <Widget>[];

    for (final raw in _termsText.split('\n')) {
      final line = raw.trimRight();
      final text = line.trim();
      if (text.isEmpty) {
        blocks.add(const SizedBox(height: 6));
        continue;
      }
      if (text == '---') {
        blocks.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: scheme.outlineVariant),
          ),
        );
        continue;
      }
      if (text.startsWith('### ')) {
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Text(
              text.substring(4),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
          ),
        );
        continue;
      }
      if (text.startsWith('## ')) {
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 6),
            child: Text(
              text.substring(3),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
        continue;
      }
      if (text.startsWith('# ')) {
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              text.substring(2),
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
        continue;
      }
      if (text.startsWith('> ')) {
        blocks.add(
          Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text.rich(_richText(text.substring(2), body)),
          ),
        );
        continue;
      }
      if (text.startsWith('- ')) {
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('·  '),
                Expanded(child: Text.rich(_richText(text.substring(2), body))),
              ],
            ),
          ),
        );
        continue;
      }
      blocks.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text.rich(_richText(text, body.copyWith(height: 1.5))),
        ),
      );
    }
    return blocks;
  }

  /// 处理 `**粗体**`
  TextSpan _richText(String text, TextStyle base) {
    final spans = <TextSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*');
    var index = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > index) {
        spans.add(TextSpan(text: text.substring(index, m.start)));
      }
      spans.add(
        TextSpan(
          text: m.group(1),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      );
      index = m.end;
    }
    if (index < text.length) {
      spans.add(TextSpan(text: text.substring(index)));
    }
    return TextSpan(style: base, children: spans);
  }
}
