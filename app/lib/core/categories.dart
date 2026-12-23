import 'package:flutter/material.dart';

import '../data/models.dart';
import 'budget.dart';

class Category {
  const Category(this.name, this.icon, this.color);

  final String name;
  final IconData icon;
  final Color color;
}

const expenseCategories = [
  Category('餐饮', Icons.restaurant_rounded, Color(0xFFFF8A65)),
  Category('交通', Icons.directions_bus_rounded, Color(0xFF4FC3F7)),
  Category('购物', Icons.shopping_bag_rounded, Color(0xFFF06292)),
  Category('日用', Icons.local_grocery_store_rounded, Color(0xFF81C784)),
  Category('娱乐', Icons.sports_esports_rounded, Color(0xFFBA68C8)),
  Category('医疗', Icons.local_hospital_rounded, Color(0xFFE57373)),
  Category('人情', Icons.card_giftcard_rounded, Color(0xFFFFB74D)),
  Category('居住', Icons.home_rounded, Color(0xFF7986CB)),
  Category('其他', Icons.more_horiz_rounded, Color(0xFF90A4AE)),
];

const incomeCategories = [
  Category('工资', Icons.work_rounded, Color(0xFF4DB6AC)),
  Category('奖金', Icons.emoji_events_rounded, Color(0xFFFFD54F)),
  Category('兼职', Icons.handyman_rounded, Color(0xFF64B5F6)),
  Category('理财', Icons.trending_up_rounded, Color(0xFFAED581)),
  Category('其他', Icons.more_horiz_rounded, Color(0xFF90A4AE)),
];

List<Category> categoriesFor(String type) => type == typeIncome ? incomeCategories : expenseCategories;

Category categoryOf(String type, String name) {
  final preset = categoriesFor(type).where((c) => c.name == name).firstOrNull;
  if (preset != null) return preset;
  final hue = name.runes.fold<int>(0, (h, r) => (h * 31 + r) % 360);
  return Category(name, Icons.label_rounded, HSLColor.fromAHSL(1, hue.toDouble(), .55, .48).toColor());
}

String? categoryError(String input) {
  final name = input.trim();
  if (name.isEmpty) return '请输入分类名称';
  if (name.runes.length > 20) return '分类名称最多 20 个字符';
  if (const {'其他', '其它', '自定义', '其他（历史）'}.contains(name)) return '这是保留名称，请换一个';
  if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) return '请使用单行文字';
  return null;
}

List<String> customHistory(Iterable<Entry> entries, String type) {
  final presets = categoriesFor(type).map((c) => c.name).toSet();
  // watchEntries already sorts by occurrence date and creation time.
  return {
    for (final e in entries)
      if (!e.deleted && e.type == type && !presets.contains(e.category) && e.category.isNotEmpty) e.category,
  }.toList();
}
