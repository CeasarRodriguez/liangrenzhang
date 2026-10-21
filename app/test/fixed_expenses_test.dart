import 'package:couple_ledger/core/budget.dart';
import 'package:couple_ledger/ui/goal/fixed_expenses.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const start = Month(2026, 10);
  const end = Month(2026, 12);

  Future<List<FixedExpense> Function()> pumpCard(
    WidgetTester tester,
    List<FixedExpense> items, {
    Month? cutover,
  }) async {
    var current = items;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: FixedExpensesCard(
                items: current,
                start: start,
                end: end,
                cutover: cutover,
                onChanged: (list) => setState(() => current = list),
              ),
            ),
          ),
        ),
      ),
    );
    return () => current;
  }

  testWidgets('adds a fixed expense from a suggestion', (tester) async {
    final items = await pumpCard(tester, const []);
    await tester.tap(find.text('添加固定支出'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, '房租'));
    await tester.enterText(find.widgetWithText(TextField, '每月金额'), '3000');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    final list = items();
    expect(list.single.toJson(), {'name': '房租', 'amount': 300000, 'category': '居住'});
    expect(find.text('¥3,000 · 每月'), findsOneWidget);
  });

  testWidgets('a new amount in an ongoing plan applies from this month', (tester) async {
    const rent = FixedExpense(name: '房租', amount: 300000, category: '居住');
    final items = await pumpCard(tester, const [rent], cutover: const Month(2026, 11));
    await tester.tap(find.text('房租'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '每月金额'), '3200');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从2026年11月开始'));
    await tester.pumpAndSettle();

    final list = items();
    expect(list.map((f) => f.toJson()), [
      {'name': '房租', 'amount': 300000, 'category': '居住', 'to': '2026-10'},
      {'name': '房租', 'amount': 320000, 'category': '居住', 'from': '2026-11'},
    ]);
    final goal = Goal(startMonth: start, endMonth: end, plannedIncome: 0, savingsTarget: 0, fixed: list);
    expect(goal.fixedTotal, 300000 + 320000 * 2);
  });

  testWidgets('removing an ongoing expense keeps the months already paid', (tester) async {
    const rent = FixedExpense(name: '房租', amount: 300000);
    final items = await pumpCard(tester, const [rent], cutover: const Month(2026, 12));
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从2026年12月起不再扣'));
    await tester.pumpAndSettle();

    expect(items().single.toJson(), {'name': '房租', 'amount': 300000, 'to': '2026-11'});
  });
}
