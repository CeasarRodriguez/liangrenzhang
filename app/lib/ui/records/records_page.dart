import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/budget.dart';
import '../../core/dates.dart';
import '../../core/categories.dart';
import '../../core/entry_filter.dart';
import '../../core/money.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../providers.dart';
import '../entry/entry_editor.dart';
import '../widgets.dart';

class RecordsPage extends ConsumerStatefulWidget {
  const RecordsPage({super.key});

  @override
  ConsumerState<RecordsPage> createState() => _RecordsPageState();
}

class _RecordsPageState extends ConsumerState<RecordsPage> {
  OwnerFilter _filter = OwnerFilter.all;

  Set<CategoryKey> _categories = {};
  @override
  Widget build(BuildContext context) {
    final month = ref.watch(selectedMonthProvider);
    final uid = ref.watch(currentUserIdProvider);
    final all = ref.watch(entriesProvider).value ?? const <Entry>[];
    final entries = filterEntries(all, month, _filter, uid, categories: _categories);

    final expense = entries.where((e) => e.isExpense).fold(0, (a, e) => a + e.amount);
    final income = entries.where((e) => !e.isExpense).fold(0, (a, e) => a + e.amount);

    return Scaffold(
      appBar: AppBar(title: const Text('账目'), actions: const [SyncIndicator()]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
        children: [
          const MonthSwitcher(),
          SectionCard(
            child: Row(
              children: [
                _Total(label: '支出', value: expense),
                _Total(label: '收入', value: income, color: AppColors.income),
                _Total(label: '结余', value: income - expense),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SegmentedButton<OwnerFilter>(
            segments: const [
              ButtonSegment(value: OwnerFilter.all, label: Text('全部')),
              ButtonSegment(value: OwnerFilter.me, label: Text('我的')),
              ButtonSegment(value: OwnerFilter.partner, label: Text('TA 的')),
            ],
            selected: {_filter},
            onSelectionChanged: (v) => setState(() => _filter = v.first),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ActionChip(
                avatar: const Icon(Icons.filter_list_rounded, size: 18),
                label: const Text('分类筛选'),
                onPressed: () async {
                  final result = await showModalBottomSheet<Set<CategoryKey>>(
                    context: context,
                    showDragHandle: true,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => _FilterSheet(entries: all, initial: _categories),
                  );
                  if (mounted && result != null) setState(() => _categories = result);
                },
              ),
              for (final key in _categories)
                InputChip(
                  label: Text('${key.$1 == typeIncome ? "收入" : "支出"} · ${key.$2}'),
                  onDeleted: () => setState(() => _categories.remove(key)),
                ),
              if (_categories.isNotEmpty)
                TextButton(onPressed: () => setState(() => _categories.clear()), child: const Text('清空')),
            ],
          ),
          if (entries.isEmpty)
            EmptyHint(icon: Icons.receipt_long_outlined, text: _categories.isEmpty ? '这个月还没有账目' : '没有符合筛选条件的账目'),
          ..._dailyEntries(context, ref, entries),
        ],
      ),
    );
  }
}

List<Widget> _dailyEntries(BuildContext context, WidgetRef ref, List<Entry> entries) {
  final byDay = <String, List<Entry>>{};
  for (final e in entries) {
    byDay.putIfAbsent(e.occurredOn, () => []).add(e);
  }
  final theme = Theme.of(context);
  return [
    for (final day in byDay.entries) ...[
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
        child: Row(
          children: [
            Text(friendlyDate(day.key), style: const TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(_daySummary(day.value), style: TextStyle(fontSize: 12, color: theme.colorScheme.outline)),
          ],
        ),
      ),
      Card(
        child: Column(
          children: [for (final e in day.value) EntryTile(entry: e, onTap: () => openEntry(context, ref, e))],
        ),
      ),
    ],
  ];
}

String _daySummary(List<Entry> list) {
  final out = list.where((e) => e.type == typeExpense).fold(0, (a, e) => a + e.amount);
  final inc = list.where((e) => e.type == typeIncome).fold(0, (a, e) => a + e.amount);
  return [if (out > 0) '支出 ${formatYuan(out)}', if (inc > 0) '收入 ${formatYuan(inc)}'].join('  ');
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.entries, required this.initial});
  final List<Entry> entries;
  final Set<CategoryKey> initial;
  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late final selected = {...widget.initial};
  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .68,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          children: [
            Row(
              children: [
                Text('分类筛选', style: Theme.of(context).textTheme.titleLarge),
                const Spacer(),
                TextButton(onPressed: () => setState(selected.clear), child: const Text('重置')),
              ],
            ),
            Expanded(
              child: ListView(
                children: [
                  ChoiceChip(
                    label: const Text('全部分类'),
                    selected: selected.isEmpty,
                    onSelected: (_) => setState(selected.clear),
                  ),
                  for (final type in [typeExpense, typeIncome]) ...[
                    const SizedBox(height: 12),
                    Text(type == typeExpense ? '支出' : '收入', style: Theme.of(context).textTheme.titleSmall),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final name in {
                          for (final c in categoriesFor(type))
                            if (c.name != '其他') c.name,
                          for (final e in widget.entries)
                            if (e.type == type) e.category,
                          for (final key in widget.initial)
                            if (key.$1 == type) key.$2,
                        })
                          FilterChip(
                            label: Text(name),
                            selected: selected.contains((type, name)),
                            onSelected: (yes) => setState(() {
                              if (yes) {
                                selected.add((type, name));
                              } else {
                                selected.remove((type, name));
                              }
                            }),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, selected),
                child: Text(selected.isEmpty ? '查看全部' : '确定（${selected.length}）'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class CategoryDetailsPage extends ConsumerStatefulWidget {
  const CategoryDetailsPage({super.key, required this.month, required this.who, required this.section});
  final Month month;
  final OwnerFilter who;
  final ExpenseSection section;
  @override
  ConsumerState<CategoryDetailsPage> createState() => _CategoryDetailsPageState();
}

class _CategoryDetailsPageState extends ConsumerState<CategoryDetailsPage> {
  String? _selected;
  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final owner = switch (widget.who) {
      OwnerFilter.all => '全家',
      OwnerFilter.me => '我',
      OwnerFilter.partner => 'TA',
    };
    final all = ref.watch(entriesProvider).value ?? const <Entry>[];
    final monthExpenses = filterEntries(
      all,
      widget.month,
      widget.who,
      ref.watch(currentUserIdProvider),
      expensesOnly: true,
    );
    // Recompute the remainder when a local edit or a sync changes the top six.
    final categories = section.grouped
        ? expenseSections(monthExpenses).where((s) => s.grouped).firstOrNull?.categories ?? const <String>[]
        : section.categories;
    final selected = categories.contains(_selected) ? _selected : null;
    final entries = monthExpenses
        .where((e) => selected == null ? categories.contains(e.category) : e.category == selected)
        .toList();
    final total = entries.fold<int>(0, (s, e) => s + e.amount);
    return Scaffold(
      appBar: AppBar(title: Text('${section.name}明细')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${widget.month.label} · $owner · 共 ${entries.length} 笔'),
                Text(yuan(total), style: Theme.of(context).textTheme.headlineMedium),
                if (section.grouped && categories.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('全部'),
                        selected: selected == null,
                        onSelected: (_) => setState(() => _selected = null),
                      ),
                      for (final name in categories)
                        ChoiceChip(
                          label: Text(name),
                          selected: selected == name,
                          onSelected: (yes) => setState(() => _selected = yes ? name : null),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          if (entries.isEmpty) const EmptyHint(icon: Icons.receipt_long_outlined, text: '暂无明细'),
          ..._dailyEntries(context, ref, entries),
        ],
      ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total({required this.label, required this.value, this.color});

  final String label;
  final int value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: theme.colorScheme.outline)),
          const SizedBox(height: 4),
          FittedBox(
            child: Text(
              formatYuan(value),
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: color),
            ),
          ),
        ],
      ),
    );
  }
}
