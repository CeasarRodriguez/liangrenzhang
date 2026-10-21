import 'dart:io';

import 'package:couple_ledger/ui/legal/legal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bundled legal documents match docs/', () {
    for (final name in ['privacy-policy.md', 'user-agreement.md']) {
      expect(
        File('assets/legal/$name').readAsStringSync(),
        File('../docs/$name').readAsStringSync(),
        reason: 'copy docs/$name to app/assets/legal/',
      );
    }
  });

  testWidgets('declining asks again before leaving', (tester) async {
    var accepted = false;
    await tester.pumpWidget(PrivacyConsentApp(onAccepted: () => accepted = true));
    expect(find.textContaining('《隐私政策》'), findsOneWidget);
    await tester.tap(find.text('不同意'));
    await tester.pumpAndSettle();
    expect(find.text('仍不同意并退出'), findsOneWidget);
    await tester.tap(find.text('再看看'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同意'));
    expect(accepted, isTrue);
  });

  for (final doc in LegalDoc.values) {
    testWidgets('renders the ${doc.title}', (tester) async {
      await tester.pumpWidget(MaterialApp(home: LegalPage(doc: doc)));
      await tester.pumpAndSettle();
      expect(find.text('两人账${doc.title}'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
