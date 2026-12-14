import 'package:flutter/material.dart';
import '../theme/a11y_color.dart';
import '../theme/responsive_text.dart';

Widget buildWarningText(String source, BuildContext context) {
  final bool isDark = Theme.of(context).brightness == Brightness.dark;
  final scheme = Theme.of(context).colorScheme;

  // 状态色：warning
  final labelBg = isDark
      ? const Color(0xFF992222)
      : const Color(0xFF48BB78);
  final labelColor = contrastOn(labelBg);

  // 正文颜色：必须按**实际背景**算对比度。
  // 不能拿 onPrimaryContainer 当背景去算——它在浅色主题里是深色，
  // contrastOn 会返回白色，结果白字压在浅灰卡片上根本看不清。
  final contentColor = contrastOn(scheme.surfaceContainerHigh);

  if (!source.contains("：")) {
    return ResponsiveText(
      source,
      style: TextStyle(
        color: contentColor,
        fontSize: 19.5,
        height: 1.5,
        fontWeight: FontWeight.bold,
      ),
    );
  }
  final arr = source.split("：");
  return ResponsiveRichText(
    textSpan: TextSpan(
      children: [
        TextSpan(
          text: "${arr[0]}：",
          style: TextStyle(
            color: labelColor,
            fontWeight: FontWeight.bold,
            fontSize: 13.5,
            height: 1.5,
          ),
        ),
        TextSpan(
          text: arr[1],
          style: TextStyle(
            color: contentColor,
            fontWeight: FontWeight.bold,
            fontSize: 13.5,
            height: 1.5,
          ),
        ),
      ],
    ),
  );
}

Widget buildWarningPanel(BuildContext context, List<String> warningList) {
  final scheme = Theme.of(context).colorScheme;
  final bool isDarkMode = Theme.of(context).brightness == Brightness.dark;

  final labelBg = isDarkMode ? const Color(0xFF992222) : const Color(0xFF48BB78);
  final headerIconColor = contrastOn(labelBg);
  final panelBg = scheme.surfaceContainerHigh;

  return Semantics(
    label: "好友互助信息",
    header: true,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: panelBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber, color: headerIconColor, size: 22),
              const SizedBox(width: 6),
              ResponsiveText(
                "好友互助信息",
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: contrastOn(panelBg),
                  height: 1.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (warningList.isEmpty)
            ResponsiveText(
              "暂无互助信息",
              style: TextStyle(
                fontSize: 14,
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            )
          else
            ...warningList.map(
              (msg) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: buildWarningText(msg, context),
              ),
            ),
        ],
      ),
    ),
  );
}
