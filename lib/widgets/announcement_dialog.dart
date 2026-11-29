import 'package:flutter/material.dart';

import '../services/announcement_service.dart';
import 'a11y.dart';

/// 进入首页时弹出的公告弹窗
class AnnouncementDialog {
  AnnouncementDialog._();

  static Future<void> show(BuildContext context, Announcement announcement) {
    return A11yModalDialog.show(
      context,
      title: '公告',
      content: AnnouncementBody(markdown: announcement.markdown),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('我知道了'),
        ),
      ],
    );
  }
}

/// 轻量 Markdown 渲染：支持标题、列表、引用、加粗、行内代码
class AnnouncementBody extends StatelessWidget {
  final String markdown;

  const AnnouncementBody({super.key, required this.markdown});

  static final RegExp _headingRe = RegExp(r'^(#{1,6})\s+(.*)$');
  static final RegExp _bulletRe = RegExp(r'^[-+*]\s+(.*)$');
  static final RegExp _orderedRe = RegExp(r'^(\d+)\.\s+(.*)$');
  static final RegExp _inlineRe = RegExp(r'\*\*([^*]+)\*\*|`([^`]+)`|\*([^*]+)\*');
  static final RegExp _linkRe = RegExp(r'\[([^\]]+)\]\(([^)]*)\)');

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = TextStyle(fontSize: 14, height: 1.6, color: scheme.onSurface);
    final lines = markdown.replaceAll('\r\n', '\n').split('\n');
    final blocks = <Widget>[];
    final bullets = <String>[];

    void flushBullets() {
      if (bullets.isEmpty) return;
      blocks.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final text in bullets)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 7, right: 8),
                        child: Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(
                            color: scheme.onSurfaceVariant,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      Expanded(child: _richText(context, text, base)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
      bullets.clear();
    }

    for (final raw in lines) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        flushBullets();
        continue;
      }

      final heading = _headingRe.firstMatch(trimmed);
      if (heading != null) {
        flushBullets();
        final level = heading.group(1)!.length;
        blocks.add(
          Padding(
            padding: EdgeInsets.only(top: blocks.isEmpty ? 0 : 10, bottom: 6),
            child: _richText(
              context,
              heading.group(2)!,
              base.copyWith(
                fontSize: level <= 2 ? 17 : 15,
                height: 1.4,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
        continue;
      }

      final bullet = _bulletRe.firstMatch(trimmed);
      if (bullet != null) {
        bullets.add(bullet.group(1)!);
        continue;
      }

      final ordered = _orderedRe.firstMatch(trimmed);
      if (ordered != null) {
        bullets.add('${ordered.group(1)}. ${ordered.group(2)}');
        continue;
      }

      if (trimmed.startsWith('>')) {
        flushBullets();
        blocks.add(
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: scheme.primary, width: 3),
              ),
            ),
            child: _richText(
              context,
              trimmed.replaceFirst(RegExp(r'^>\s?'), ''),
              base.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        );
        continue;
      }

      flushBullets();
      blocks.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _richText(context, trimmed, base),
        ),
      );
    }
    flushBullets();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: blocks,
    );
  }

  Widget _richText(BuildContext context, String text, TextStyle base) {
    final scheme = Theme.of(context).colorScheme;
    final normalized = text.replaceAllMapped(_linkRe, (m) => m[1] ?? '');
    final spans = <InlineSpan>[];
    var index = 0;
    for (final match in _inlineRe.allMatches(normalized)) {
      if (match.start > index) {
        spans.add(TextSpan(text: normalized.substring(index, match.start)));
      }
      if (match.group(1) != null) {
        spans.add(
          TextSpan(
            text: match.group(1),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        );
      } else if (match.group(2) != null) {
        spans.add(
          TextSpan(
            text: match.group(2),
            style: TextStyle(
              fontFamily: 'monospace',
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: match.group(3),
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      }
      index = match.end;
    }
    if (index < normalized.length) {
      spans.add(TextSpan(text: normalized.substring(index)));
    }
    return Text.rich(TextSpan(style: base, children: spans));
  }
}
