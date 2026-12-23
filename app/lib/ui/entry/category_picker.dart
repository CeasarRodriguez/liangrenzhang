import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/categories.dart';
import '../../providers.dart';

class CategoryPicker extends ConsumerWidget {
  const CategoryPicker({super.key, required this.type, required this.value, required this.onChanged});
  final String type;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = customHistory(ref.watch(entriesProvider).value ?? const [], type);
    final presets = categoriesFor(type).where((c) => c.name != '其他').toList();
    if (value.isNotEmpty && !presets.any((c) => c.name == value)) {
      history.remove(value);
      history.insert(0, value);
    }
    Widget choice(Category c) => ChoiceChip(
      avatar: Icon(c.icon, size: 18, color: c.name == value ? null : c.color),
      label: Text(c.name, overflow: TextOverflow.ellipsis),
      selected: c.name == value,
      onSelected: (_) => onChanged(c.name),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ...presets.map(choice),
            ActionChip(
              avatar: const Icon(Icons.add_rounded, size: 18),
              label: const Text('自定义'),
              onPressed: () async {
                final result = await showDialog<String>(context: context, builder: (_) => const _NewCategory());
                if (context.mounted && result != null) onChanged(result);
              },
            ),
          ],
        ),
        if (history.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('最近使用', style: Theme.of(context).textTheme.labelMedium),
          Wrap(
            spacing: 8,
            children: [
              for (final name in history.take(4)) choice(categoryOf(type, name)),
              if (history.length > 4)
                ActionChip(
                  label: const Text('全部分类'),
                  onPressed: () async {
                    final picked = await showModalBottomSheet<String>(
                      context: context,
                      showDragHandle: true,
                      builder: (context) => ListView(
                        shrinkWrap: true,
                        children: [
                          for (final name in history)
                            ListTile(
                              title: Text(name),
                              selected: name == value,
                              onTap: () => Navigator.pop(context, name),
                            ),
                        ],
                      ),
                    );
                    if (context.mounted && picked != null) onChanged(picked);
                  },
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _NewCategory extends StatefulWidget {
  const _NewCategory();
  @override
  State<_NewCategory> createState() => _NewCategoryState();
}

class _NewCategoryState extends State<_NewCategory> {
  final _form = GlobalKey<FormState>();
  String _name = '';
  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, _name.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('添加自定义分类'),
    content: Form(
      key: _form,
      child: TextFormField(
        autofocus: true,
        decoration: const InputDecoration(labelText: '分类名称', helperText: '最多 20 个字符，家庭成员可见'),
        onChanged: (s) => _name = s,
        validator: (s) => categoryError(s ?? ''),
        onFieldSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      FilledButton(onPressed: _submit, child: const Text('确定')),
    ],
  );
}
