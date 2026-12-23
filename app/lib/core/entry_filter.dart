import '../data/models.dart';
import 'budget.dart';

enum OwnerFilter { all, me, partner }

typedef CategoryKey = (String, String);

List<Entry> filterEntries(
  Iterable<Entry> entries,
  Month month,
  OwnerFilter who,
  String uid, {
  Set<CategoryKey> categories = const {},
  bool expensesOnly = false,
}) => entries.where((e) {
  if (e.deleted || e.month != month || (expensesOnly && !e.isExpense)) return false;
  if (categories.isNotEmpty && !categories.contains((e.type, e.category))) return false;
  return switch (who) {
    OwnerFilter.all => true,
    OwnerFilter.me => e.owner == uid,
    OwnerFilter.partner => e.owner != uid,
  };
}).toList();

class ExpenseSection {
  const ExpenseSection(this.name, this.amount, this.categories, {this.grouped = false});
  final String name;
  final int amount;
  final List<String> categories;
  final bool grouped;
}

List<ExpenseSection> expenseSections(Iterable<Entry> entries) {
  final amounts = <String, int>{};
  for (final e in entries) {
    if (e.isExpense && !e.deleted) amounts[e.category] = (amounts[e.category] ?? 0) + e.amount;
  }
  final sorted = amounts.entries.toList()
    ..sort((a, b) {
      final order = b.value.compareTo(a.value);
      return order != 0 ? order : a.key.compareTo(b.key);
    });
  return [
    for (final c in sorted.take(6)) ExpenseSection(c.key == '其他' ? '其他（历史）' : c.key, c.value, [c.key]),
    if (sorted.length > 6)
      ExpenseSection(
        '其它',
        sorted.skip(6).fold<int>(0, (n, c) => n + c.value),
        sorted.skip(6).map((c) => c.key).toList(),
        grouped: true,
      ),
  ];
}
