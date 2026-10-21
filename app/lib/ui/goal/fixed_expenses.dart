import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/budget.dart';
import '../../core/categories.dart';
import '../../core/money.dart';
import '../../core/theme.dart';
import '../widgets.dart';

/// "From when / until when" of a fixed expense, for list subtitles.
String fixedRangeLabel(FixedExpense f) => switch ((f.from, f.to)) {
  (null, null) => '每月',
  (final from?, null) => '${from.label}起',
  (null, final to?) => '到${to.label}',
  (final from?, final to?) => from == to ? '仅${from.label}' : '${from.label}-${to.label}',
};

/// The fixed-expense list of the goal form.
class FixedExpensesCard extends StatelessWidget {
  const FixedExpensesCard({
    super.key,
    required this.items,
    required this.start,
    required this.end,
    required this.cutover,
    required this.onChanged,
  });

  final List<FixedExpense> items;
  final Month start;
  final Month end;

  /// The current month when editing a goal that started before it: changes
  /// can then apply from this month on and leave the past months alone.
  final Month? cutover;

  final ValueChanged<List<FixedExpense>> onChanged;

  /// [f] counted in some month before [cutover] and still counts from it.
  bool _spansCutover(FixedExpense f) {
    final c = cutover;
    if (c == null) return false;
    return (f.from ?? start).index < c.index && (f.to ?? end).index >= c.index;
  }

  FixedExpense _endBefore(FixedExpense f, Month m) =>
      FixedExpense(name: f.name, amount: f.amount, category: f.category, from: f.from, to: m.add(-1));

  Future<void> _edit(BuildContext context, int? index) async {
    final old = index == null ? null : items[index];
    final edited = await showDialog<FixedExpense>(
      context: context,
      builder: (_) => _FixedExpenseDialog(initial: old, start: start, end: end),
    );
    if (edited == null || !context.mounted) return;
    final list = [...items];
    if (old == null) {
      onChanged(list..add(edited));
      return;
    }
    if (edited.amount != old.amount && _spansCutover(old) && edited.from == old.from) {
      final c = cutover!;
      final fromNow = await _ask(
        context,
        title: '从哪个月开始按新金额算？',
        body: '「${old.name}」从 ${yuan(old.amount)} 改成 ${yuan(edited.amount)}。之前的月份已经按旧金额扣过了。',
        keep: '从${c.label}开始',
        all: '之前的月份也改',
      );
      if (fromNow == null || !context.mounted) return;
      if (fromNow) {
        list[index!] = _endBefore(old, c);
        list.insert(
          index + 1,
          FixedExpense(name: edited.name, amount: edited.amount, category: edited.category, from: c, to: edited.to),
        );
        onChanged(list);
        return;
      }
    }
    list[index!] = edited;
    onChanged(list);
  }

  Future<void> _delete(BuildContext context, int index) async {
    final f = items[index];
    final list = [...items];
    if (_spansCutover(f)) {
      final c = cutover!;
      final fromNow = await _ask(
        context,
        title: '「${f.name}」以后不用付了？',
        body: '之前的月份已经扣过了，一般选「从${c.label}起不再扣」。',
        keep: '从${c.label}起不再扣',
        all: '整个删掉（之前也不算）',
      );
      if (fromNow == null || !context.mounted) return;
      if (fromNow) {
        list[index] = _endBefore(f, c);
        onChanged(list);
        return;
      }
    }
    onChanged(list..removeAt(index));
  }

  /// true for [keep], false for [all], null when dismissed.
  Future<bool?> _ask(
    BuildContext context, {
    required String title,
    required String body,
    required String keep,
    required String all,
  }) => showDialog<bool>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(body, style: const TextStyle(height: 1.5)),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, true),
          child: Text(
            keep,
            style: const TextStyle(color: AppColors.coral, fontWeight: FontWeight.w600),
          ),
        ),
        SimpleDialogOption(onPressed: () => Navigator.pop(context, false), child: Text(all)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final outline = theme.colorScheme.outline;
    final current = cutover ?? start;
    final monthly = items.where((f) => f.appliesTo(current)).fold(0, (a, f) => a + f.amount);

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('每月固定支出', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
              const Spacer(),
              if (monthly > 0) Text('${current.month}月共 ${yuan(monthly)}', style: const TextStyle(fontSize: 13)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '房租、房贷、话费、会员这类每月固定要付的钱，填在这里就不用每月记账了。'
            '它们会先从计划收入里扣掉，不占每月限额，也不会触发超支提醒。两人都能看到。',
            style: TextStyle(fontSize: 12, color: outline, height: 1.5),
          ),
          if (items.isNotEmpty) const SizedBox(height: 4),
          for (var i = 0; i < items.length; i++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CategoryAvatar(
                type: typeExpense,
                category: items[i].category.isEmpty ? '其他' : items[i].category,
                size: 36,
              ),
              title: Text(items[i].name),
              subtitle: Text(
                '${yuan(items[i].amount)} · ${fixedRangeLabel(items[i])}',
                style: TextStyle(
                  fontSize: 13,
                  color: items[i].to != null && items[i].to!.index < current.index ? outline : null,
                ),
              ),
              trailing: IconButton(
                tooltip: '删除',
                icon: const Icon(Icons.remove_circle_outline_rounded),
                onPressed: () => _delete(context, i),
              ),
              onTap: () => _edit(context, i),
            ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _edit(context, null),
              icon: const Icon(Icons.add_rounded),
              label: const Text('添加固定支出'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Common fixed expenses and their category.
const _suggestions = {'房租': '居住', '房贷': '居住', '物业费': '居住', '车贷': '交通', '话费': '日用', '宽带': '日用', '会员': '娱乐'};

class _FixedExpenseDialog extends StatefulWidget {
  const _FixedExpenseDialog({required this.initial, required this.start, required this.end});

  final FixedExpense? initial;
  final Month start;
  final Month end;

  @override
  State<_FixedExpenseDialog> createState() => _FixedExpenseDialogState();
}

class _FixedExpenseDialogState extends State<_FixedExpenseDialog> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  late String _category;
  Month? _from;
  Month? _to;

  @override
  void initState() {
    super.initState();
    final f = widget.initial;
    _name.text = f?.name ?? '';
    _amount.text = f == null ? '' : centsToInput(f.amount);
    _category = f == null || f.category.isEmpty ? '其他' : f.category;
    _from = f?.from;
    _to = f?.to;
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final amount = parseYuan(_amount.text);
    if (name.isEmpty) return showMessage(context, '请填写名称');
    if (amount == null || amount <= 0) return showMessage(context, '请输入正确的金额（最多两位小数）');
    if (_from != null && _to != null && _to!.index < _from!.index) {
      return showMessage(context, '结束月份不能早于开始月份');
    }
    Navigator.pop(context, FixedExpense(name: name, amount: amount, category: _category, from: _from, to: _to));
  }

  Widget _monthField(String label, Month? value, Month fallback, String unset, ValueChanged<Month?> onChanged) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        final m = await showMonthPicker(context, value ?? fallback);
        if (m != null) onChanged(m);
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          suffixIcon: value == null
              ? null
              : IconButton(
                  tooltip: '恢复默认',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => onChanged(null),
                ),
        ),
        child: Text(value?.label ?? unset, style: TextStyle(color: value == null ? Theme.of(context).hintColor : null)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial == null ? '添加固定支出' : '修改固定支出'),
      scrollable: true,
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              maxLength: 20,
              decoration: const InputDecoration(labelText: '名称', hintText: '如：房租', counterText: ''),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in _suggestions.entries)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(s.key),
                    onPressed: () => setState(() {
                      _name.text = s.key;
                      _category = s.value;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: const InputDecoration(labelText: '每月金额', prefixText: '¥ '),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in expenseCategories)
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(c.name),
                    selected: _category == c.name,
                    onSelected: (_) => setState(() => _category = c.name),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: _monthField('从', _from, widget.start, '计划开始', (m) => setState(() => _from = m))),
                const SizedBox(width: 8),
                Expanded(child: _monthField('到', _to, widget.end, '计划结束', (m) => setState(() => _to = m))),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '只在计划期中的某几个月要付（比如房贷还剩几期）时才需要改',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: _submit, child: const Text('确定')),
      ],
    );
  }
}
