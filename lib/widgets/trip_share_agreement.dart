import 'package:flutter/material.dart';

import 'a11y.dart';

/// 《行程共享协议》版本号，取协议“最后更新”日期。
///
/// 协议内容变化时同步修改：本地记录的同意版本与它不一致时，
/// 会重新要求用户勾选同意。
const String kTripShareAgreementVersion = '2026-12-13';

const String kTripShareAgreementTitle = '车迷驿 行程共享协议（含账号同步）';

const String kTripShareAgreementBody = '''
最后更新：2026/12/13

本协议是《使用条款与隐私规则》的补充。签署本协议＝开通账号＝允许您的行程上传服务器做多端同步。不签署，您仍可以游客身份使用车次查询、地图与本机行程记录。

一、签了以后发生什么
1. 我们收集您的手机号（经 Spug 推送助手发验证码核验）创建账号，并给您一个可改的昵称。
2. 您的行程（含定位轨迹、12306 票面、线路折线）将上传至运营者自有服务器（中国境内），用于您在其他设备登录时取回。
3. 同步的只是您自己的行程。只有您亲手点“发布”的那一条才会进入社区，粒度三选一（精确轨迹／仅站序／仅车次，默认仅站序），手机号永不对外展示，不提供实时位置共享。
4. 12306 的 Cookie 与密码永远不上传，只在您当前这台设备上。

二、请知悉的风险
行程轨迹属敏感个人信息。上云是为了多端取回，但一旦发布到社区，他人可查看、截图、转发，我们无法控制二次传播。请勿发布涉及他人或暴露住所、单位的轨迹。

三、随时反悔
- 「设置 — 账号 — 撤回共享并注销」一键降级回游客：停止一切上传，云端行程 72 小时内删除、备份 30 日内清除，本机数据保留由您处置。
- 单条已发布行程可单独撤回，界面立即不可见。
- 撤回不影响您继续使用非同步功能。
- 不满 14 周岁不得签署本协议。

四、社区秩序
不得发违法内容、冒用他人行程、刷屏骚扰。违规可隐藏内容并限制共享；侵权通知发 rightsfeedback@163.com，15 个工作日内处理。

运营者：京局京段SS9G-0047
联系方式：rightsfeedback@163.com
''';

/// 展示协议全文；返回 true 表示用户点了“同意并返回”
Future<bool> showTripShareAgreement(BuildContext context) async {
  final agreed = await A11yModalDialog.show<bool>(
    context,
    title: kTripShareAgreementTitle,
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 420),
      child: const SingleChildScrollView(
        child: Text(kTripShareAgreementBody),
      ),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('不同意'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('同意并返回'),
      ),
    ],
  );
  return agreed == true;
}
