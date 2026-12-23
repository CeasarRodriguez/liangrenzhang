import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/budget.dart';
import '../../core/categories.dart';
import '../../core/money.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../providers.dart';
import '../records/records_page.dart';
import '../../core/entry_filter.dart';
import '../widgets.dart';

class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key});

  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage> {
  OwnerFilter _who = OwnerFilter.all;
  int? _touched;

  @override
  Widget build(BuildContext context) {
    final month = ref.watch(selectedMonthProvider);
    final uid = ref.watch(currentUserIdProvider);
    final entries = ref.watch(entriesProvider).value ?? const <Entry>[];
    final theme = Theme.of(context);

    final sorted = expenseSections(filterEntries(entries, month, _who, uid, expensesOnly: true));
    final total = sorted.fold<int>(0, (n, c) => n + c.amount);
    final colors = <Color>[];
    for (final c in sorted) {
      var color = c.grouped ? const Color(0xff78909c) : categoryOf(typeExpense, c.categories.first).color;
      var hue = HSLColor.fromColor(color).hue;
      for (
        var attempt = 0;
        attempt < 20 &&
            colors.any((used) {
              final diff = (HSLColor.fromColor(used).hue - hue).abs();
              return diff < 21 || diff > 339;
            });
        attempt++
      ) {
        hue = (hue + 137.5) % 360;
        color = HSLColor.fromAHSL(1, hue, .56, .52).toColor();
      }
      colors.add(color);
    }
    void details(int i) {
      if (i < 0 || i >= sorted.length || ModalRoute.of(context)?.isCurrent != true) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CategoryDetailsPage(month: month, who: _who, section: sorted[i]),
        ),
      );
    }

    final goals = ref.watch(goalsProvider).value ?? const <GoalRecord>[];
    final fixed = _who == OwnerFilter.partner
        ? const <FixedExpense>[]
        : (goalFor(goals, month)?.fixedExpenses ?? const <FixedExpense>[]).where((f) => f.appliesTo(month)).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('统计')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          const MonthSwitcher(),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('支出分类', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                SegmentedButton<OwnerFilter>(
                  segments: const [
                    ButtonSegment(value: OwnerFilter.all, label: Text('全家')),
                    ButtonSegment(value: OwnerFilter.me, label: Text('我')),
                    ButtonSegment(value: OwnerFilter.partner, label: Text('TA')),
                  ],
                  selected: {_who},
                  onSelectionChanged: (v) => setState(() {
                    _who = v.first;
                    _touched = null;
                  }),
                ),
                const SizedBox(height: 16),
                if (total == 0)
                  const EmptyHint(icon: Icons.pie_chart_outline_rounded, text: '这个月还没有支出')
                else ...[
                  SizedBox(
                    height: 200,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        PieChart(
                          PieChartData(
                            sectionsSpace: 2,
                            centerSpaceRadius: 56,
                            pieTouchData: PieTouchData(
                              touchCallback: (event, response) {
                                final i = response?.touchedSection?.touchedSectionIndex;
                                setState(() => _touched = event.isInterestedForInteractions ? i : null);
                                if (event is FlTapUpEvent && i != null) details(i);
                              },
                            ),
                            sections: [
                              for (var i = 0; i < sorted.length; i++)
                                PieChartSectionData(
                                  value: sorted[i].amount.toDouble(),
                                  color: colors[i],
                                  radius: _touched == i ? 40 : 32,
                                  showTitle: false,
                                ),
                            ],
                          ),
                        ),
                        IgnorePointer(
                          child: SizedBox(
                            width: 100,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('总支出', style: TextStyle(fontSize: 12, color: theme.colorScheme.outline)),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(yuan(total), style: const TextStyle(fontWeight: FontWeight.w700)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (var i = 0; i < sorted.length; i++)
                    InkWell(
                      onTap: () => details(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Icon(
                              sorted[i].grouped
                                  ? Icons.more_horiz_rounded
                                  : categoryOf(typeExpense, sorted[i].categories.first).icon,
                              color: colors[i],
                              size: 24,
                            ),
                            const SizedBox(width: 10),
                            Expanded(child: Text(sorted[i].name, overflow: TextOverflow.ellipsis)),
                            Text(
                              '${(sorted[i].amount * 100 / total).toStringAsFixed(1)}%',
                              style: TextStyle(fontSize: 12, color: theme.colorScheme.outline),
                            ),
                            const SizedBox(width: 12),
                            Text(yuan(sorted[i].amount), style: const TextStyle(fontWeight: FontWeight.w600)),
                            const Icon(Icons.chevron_right_rounded, size: 18),
                          ],
                        ),
                      ),
                    ),
                ],
                if (fixed.isNotEmpty) ...[
                  const Divider(height: 28),
                  Text(
                    '另有固定支出 ${yuan(fixed.fold(0, (a, f) => a + f.amount))}（每月自动扣，不用记账，没算进上面）',
                    style: TextStyle(fontSize: 13, color: theme.colorScheme.outline),
                  ),
                  for (final f in fixed)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          CategoryAvatar(type: typeExpense, category: f.category.isEmpty ? '其他' : f.category, size: 28),
                          const SizedBox(width: 10),
                          Text(f.name),
                          const Spacer(),
                          Text(yuan(f.amount), style: const TextStyle(fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          _TrendCard(entries: entries, end: month),
        ],
      ),
    );
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.entries, required this.end});

  final List<Entry> entries;
  final Month end;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final months = [for (var i = 11; i >= 0; i--) end.add(-i)];
    final expense = {for (final m in months) m: 0};
    final income = {for (final m in months) m: 0};
    for (final e in entries) {
      final m = e.month;
      if (!expense.containsKey(m)) continue;
      if (e.isExpense) {
        expense[m] = expense[m]! + e.amount;
      } else {
        income[m] = income[m]! + e.amount;
      }
    }
    final maxCents = [...expense.values, ...income.values].fold(0, (a, b) => a > b ? a : b);
    final maxY = maxCents == 0 ? 100.0 : maxCents / 100 * 1.15;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('近 12 个月收支', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
              const Spacer(),
              _Legend(color: AppColors.coral, label: '支出'),
              const SizedBox(width: 12),
              _Legend(color: AppColors.income, label: '收入'),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 200,
            child: BarChart(
              BarChartData(
                maxY: maxY,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (group, groupIndex, rod, rodIndex) => BarTooltipItem(
                      '${months[group.x].month}月${rodIndex == 0 ? '支出' : '收入'}\n${yuan((rod.toY * 100).round())}',
                      const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ),
                titlesData: FlTitlesData(
                  leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      getTitlesWidget: (value, meta) => SideTitleWidget(
                        meta: meta,
                        child: Text(
                          '${months[value.toInt()].month}',
                          style: TextStyle(fontSize: 11, color: theme.colorScheme.outline),
                        ),
                      ),
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < months.length; i++)
                    BarChartGroupData(
                      x: i,
                      barsSpace: 2,
                      barRods: [
                        BarChartRodData(
                          toY: expense[months[i]]! / 100,
                          color: AppColors.coral,
                          width: 6,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        BarChartRodData(
                          toY: income[months[i]]! / 100,
                          color: AppColors.income,
                          width: 6,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
      ),
      const SizedBox(width: 4),
      Text(label, style: const TextStyle(fontSize: 12)),
    ],
  );
}
