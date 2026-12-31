import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';

enum LegalDoc {
  agreement('用户协议', 'assets/legal/user-agreement.md'),
  privacy('隐私政策', 'assets/legal/privacy-policy.md');

  const LegalDoc(this.title, this.asset);

  final String title;
  final String asset;
}

void openLegal(BuildContext context, LegalDoc doc) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => LegalPage(doc: doc)));

/// "《用户协议》和《隐私政策》" with both titles tappable.
List<InlineSpan> legalLinks(BuildContext context) {
  TextSpan link(LegalDoc doc) => TextSpan(
    text: '《${doc.title}》',
    style: const TextStyle(color: AppColors.coral, fontWeight: FontWeight.w600),
    recognizer: TapGestureRecognizer()..onTap = () => openLegal(context, doc),
  );
  return [link(LegalDoc.agreement), const TextSpan(text: '和'), link(LegalDoc.privacy)];
}

/// Footer of the first screens: using the app means agreeing to both.
class LegalFooter extends StatelessWidget {
  const LegalFooter({super.key});

  @override
  Widget build(BuildContext context) {
    final outline = Theme.of(context).colorScheme.outline;
    return Text.rich(
      TextSpan(
        style: TextStyle(fontSize: 12, color: outline, height: 1.6),
        children: [
          const TextSpan(text: '继续使用即表示你已阅读并同意'),
          ...legalLinks(context),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}

/// Shown on first launch, before anything else runs: the app may only be
/// used after agreeing.
class PrivacyConsentApp extends StatelessWidget {
  const PrivacyConsentApp({super.key, required this.onAccepted});

  final VoidCallback onAccepted;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: PrivacyConsentPage(onAccepted: onAccepted),
    );
  }
}

class PrivacyConsentPage extends StatelessWidget {
  const PrivacyConsentPage({super.key, required this.onAccepted});

  final VoidCallback onAccepted;

  Future<void> _decline(BuildContext context) async {
    final exit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('温馨提示'),
        content: const Text('需要同意《用户协议》和《隐私政策》才能使用两人账。不同意将退出应用。', style: TextStyle(height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('仍不同意并退出')),
          FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('再看看')),
        ],
      ),
    );
    if (exit == true) await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AlertDialog(
                insetPadding: EdgeInsets.zero,
                title: const Text('欢迎使用两人账', textAlign: TextAlign.center),
                scrollable: true,
                content: Text.rich(
                  TextSpan(
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
                    children: [
                      const TextSpan(text: '在使用前，请仔细阅读'),
                      ...legalLinks(context),
                      const TextSpan(
                        text:
                            '，了解我们如何处理你的信息：\n'
                            '• 不需要注册我们的账号，没有广告和第三方统计 SDK；\n'
                            '• 你的账目我们看不到：只保存在你们的手机上，或你们自己部署的服务器上；\n'
                            '• 「两人同步」时，数据在手机上加密后经我们的服务器转交，服务器只能看到密文，送达即删除。\n'
                            '• 消费识别默认关闭，需单独授权。识别用的通知和截屏只在本机处理。\n'
                            '• 报销可选。提交后，另一半能看到你手动选择的截图和留言，私密备注仍只有你能看到。\n'
                            '点击「同意」即表示你已阅读并同意上述协议和政策。',
                      ),
                    ],
                  ),
                ),
                actionsAlignment: MainAxisAlignment.spaceBetween,
                actions: [
                  TextButton(onPressed: () => _decline(context), child: const Text('不同意')),
                  FilledButton(onPressed: onAccepted, child: const Text('同意')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Renders one of the bundled markdown documents.
class LegalPage extends StatelessWidget {
  const LegalPage({super.key, required this.doc});

  final LegalDoc doc;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(doc.title)),
      body: FutureBuilder<String>(
        future: rootBundle.loadString(doc.asset),
        builder: (context, snap) {
          final text = snap.data;
          if (text == null) return const Center(child: CircularProgressIndicator());
          return SelectionArea(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 40), children: markdownBlocks(context, text)),
          );
        },
      ),
    );
  }
}

/// A small markdown renderer for the legal documents: headings, (nested)
/// lists, tables, paragraphs, **bold** and links to the other document.
List<Widget> markdownBlocks(BuildContext context, String source) {
  final theme = Theme.of(context);
  final base = theme.textTheme.bodyMedium!.copyWith(height: 1.7);
  final out = <Widget>[];
  final lines = source.split('\n');

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;

    if (trimmed.startsWith('|')) {
      final rows = <List<String>>[];
      for (; i < lines.length && lines[i].trim().startsWith('|'); i++) {
        final cells = lines[i].trim().replaceAll(RegExp(r'^\||\|$'), '').split('|').map((c) => c.trim()).toList();
        if (cells.every((c) => RegExp(r'^:?-+:?$').hasMatch(c))) continue;
        rows.add(cells);
      }
      i--;
      out.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Table(
            border: TableBorder.all(color: theme.dividerColor),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              for (var r = 0; r < rows.length; r++)
                TableRow(
                  decoration: r == 0 ? BoxDecoration(color: theme.colorScheme.surfaceContainerHighest) : null,
                  children: [
                    for (final c in rows[r])
                      Padding(
                        padding: const EdgeInsets.all(6),
                        child: Text.rich(
                          _inline(context, c, base.copyWith(fontSize: 13, fontWeight: r == 0 ? FontWeight.w600 : null)),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      );
      continue;
    }

    final heading = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(trimmed);
    if (heading != null) {
      final level = heading.group(1)!.length;
      final style = switch (level) {
        1 => theme.textTheme.titleLarge,
        2 => theme.textTheme.titleMedium,
        _ => theme.textTheme.titleSmall,
      };
      out.add(
        Padding(
          padding: EdgeInsets.only(top: level == 1 ? 8 : 16, bottom: 6),
          child: Text(heading.group(2)!, style: style?.copyWith(fontWeight: FontWeight.w700)),
        ),
      );
      continue;
    }

    final indent = (line.length - line.trimLeft().length) ~/ 2;
    final bullet = RegExp(r'^[-*]\s+(.*)$').firstMatch(trimmed);
    final numbered = RegExp(r'^(\d+)\.\s+(.*)$').firstMatch(trimmed);
    if (bullet != null || numbered != null) {
      out.add(
        Padding(
          padding: EdgeInsets.only(left: 4.0 + indent * 18, top: 2, bottom: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: numbered != null ? 22 : 14,
                child: Text(numbered != null ? '${numbered.group(1)}.' : '•', style: base),
              ),
              Expanded(child: Text.rich(_inline(context, (bullet?.group(1) ?? numbered!.group(2))!, base))),
            ],
          ),
        ),
      );
      continue;
    }

    out.add(
      Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text.rich(_inline(context, trimmed, base))),
    );
  }
  return out;
}

/// **bold** and [text](link); links to the other legal document open it.
TextSpan _inline(BuildContext context, String text, TextStyle style) {
  final spans = <InlineSpan>[];
  final pattern = RegExp(r'\*\*(.+?)\*\*|\[([^\]]+)\]\(([^)]+)\)');
  var last = 0;
  for (final m in pattern.allMatches(text)) {
    if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start)));
    if (m.group(1) != null) {
      spans.add(
        TextSpan(
          text: m.group(1),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      );
    } else {
      final target = LegalDoc.values.where((d) => d.asset.endsWith('/${m.group(3)}')).firstOrNull;
      spans.add(
        TextSpan(
          text: m.group(2),
          style: target == null ? null : const TextStyle(color: AppColors.coral),
          recognizer: target == null ? null : (TapGestureRecognizer()..onTap = () => openLegal(context, target)),
        ),
      );
    }
    last = m.end;
  }
  if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
  return TextSpan(style: style, children: spans);
}
