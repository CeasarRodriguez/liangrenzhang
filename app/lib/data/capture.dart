import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sembast/sembast.dart';

import '../core/dates.dart';
import '../core/ids.dart';
import 'models.dart';

const sourceNames = {'wechat': '微信支付', 'alipay': '支付宝', 'sms': '银行短信', 'ball': '闪控球'};
const captureLifetime = Duration(days: 30);

String captureHash(String value) => sha256.convert(utf8.encode(value)).toString();

String suggestCategory(String merchant) {
  const rules = {
    '餐饮': '餐厅|餐饮|咖啡|奶茶|饭店|外卖|火锅|面馆|肯德基|麦当劳|小吃|茶饮|快餐',
    '交通': '地铁|公交|打车|滴滴|停车|加油|高铁|铁路|出行|出租车',
    '医疗': '医院|药房|药店|诊所|门诊',
    '日用': '超市|便利店|生鲜|菜场|菜市场',
    '娱乐': '影城|电影|游戏|KTV|乐园',
    '购物': '淘宝|京东|天猫|拼多多|服饰|百货',
    '居住': '物业|水费|电费|燃气',
  };
  for (final rule in rules.entries) {
    if (RegExp(rule.value, caseSensitive: false).hasMatch(merchant)) return rule.key;
  }
  return '';
}

class Capture {
  const Capture(this.id, this.scope, this.amount, this.time, this.sources, this.merchant, this.category, this.channel);
  final String id, scope, merchant, category, channel;
  final int amount;
  final DateTime time;
  final List<String> sources;

  String get day => isoDate(time);
  String get label => sources.map((s) => sourceNames[s]).join(' · ');
  String get merchantKey => captureHash('$scope:$merchant');

  Future<void> consume(DatabaseClient txn, String chosenCategory) async {
    if (merchant.isNotEmpty) await CaptureStore.choices.record(merchantKey).put(txn, chosenCategory);
    await CaptureStore.drafts.record(id).delete(txn);
  }

  factory Capture.fromMap(String id, Map<String, Object?> v) => Capture(
    id,
    v['scope'] as String,
    v['amount'] as int,
    DateTime.fromMillisecondsSinceEpoch(v['time'] as int),
    (v['sources'] as List).cast<String>(),
    v['merchant'] as String,
    v['category'] as String,
    v['channel'] as String,
  );

  bool closeTo(Capture other) {
    final minutes = sources.contains('sms') || other.sources.contains('sms') ? 30 : 5;
    return amount == other.amount && time.difference(other.time).abs() <= Duration(minutes: minutes);
  }

  bool canMerge(Capture other) =>
      closeTo(other) &&
      channel.isNotEmpty &&
      channel == other.channel &&
      sources.every((s) => !other.sources.contains(s)) &&
      (merchant.isEmpty || other.merchant.isEmpty || merchant == other.merchant);

  List<Entry> possibleEntries(Iterable<Entry> entries) => entries
      .where((e) => !e.deleted && !e.reserved && e.isExpense && e.occurredOn == day && e.amount == amount)
      .toList();
}

/// Device-private stores. They must never appear in an entry or a relay snapshot.
class CaptureStore {
  CaptureStore(this.db);
  final Database db;
  static final drafts = stringMapStoreFactory.store('capture_drafts');
  static final seen = stringMapStoreFactory.store('capture_seen');
  static final choices = StoreRef<String, String>('merchant_choices');

  static Future<void> clear(DatabaseClient client) async {
    await drafts.delete(client);
    await seen.delete(client);
    await choices.delete(client);
  }

  Finder _byScope(String scope) =>
      Finder(filter: Filter.equals('scope', scope), sortOrders: [SortOrder('time', false)]);

  Stream<List<Capture>> watch(String scope) => drafts
      .query(finder: _byScope(scope))
      .onSnapshots(db)
      .map((list) => list.map((r) => Capture.fromMap(r.key, r.value)).toList());

  Future<void> ignore(Capture c) => drafts.record(c.id).delete(db);
  Future<void> clearPending(String scope) => drafts.delete(db, finder: _byScope(scope));

  /// The native queue is acknowledged only after this transaction commits.
  Future<Capture?> ingest(String scope, List<Map<String, dynamic>> batch, {DateTime? now}) async {
    final today = now ?? DateTime.now();
    final cutoff = today.subtract(captureLifetime).millisecondsSinceEpoch;
    return db.transaction((txn) async {
      final expired = Finder(filter: Filter.lessThan('time', cutoff));
      await drafts.delete(txn, finder: expired);
      await seen.delete(txn, finder: expired);
      Capture? open;
      for (final row in batch) {
        final token = row['token'], source = row['source'], amount = row['amount'], time = row['time'];
        if (row['scope'] != scope ||
            token is! String ||
            token.isEmpty ||
            source is! String ||
            !sourceNames.containsKey(source) ||
            amount is! int ||
            amount <= 0 ||
            amount > 99999999999 ||
            time is! int ||
            time < cutoff ||
            time > today.add(const Duration(minutes: 5)).millisecondsSinceEpoch) {
          continue;
        }
        final receipt = seen.record(captureHash('$scope:$token'));
        if (await receipt.exists(txn)) continue;
        final merchant = (row['merchant'] as String? ?? '').trim();
        if (merchant.runes.length > 60) continue;
        final channel = row['channel'] as String? ?? '';
        final candidate = Capture(
          newRecordId(),
          scope,
          amount,
          DateTime.fromMillisecondsSinceEpoch(time),
          [source],
          merchant,
          '',
          channel,
        );
        final current = (await drafts.find(txn, finder: _byScope(scope))).map((r) => Capture.fromMap(r.key, r.value));
        final nearby = current.where(candidate.closeTo).toList();
        // A second plausible payment of the same amount makes the match ambiguous.
        final match = nearby.length == 1 && candidate.canMerge(nearby.single) ? nearby.single : null;
        final id = match?.id ?? candidate.id;
        final name = merchant.isEmpty ? match?.merchant ?? '' : merchant;
        final category = await choices.record(captureHash('$scope:$name')).get(txn) ?? suggestCategory(name);
        final data = <String, Object?>{
          'scope': scope,
          'time': source == 'sms' && match != null ? match.time.millisecondsSinceEpoch : time,
          'amount': amount,
          'sources': [...?match?.sources, source],
          'channel': channel,
          'merchant': name,
          'category': category,
        };
        await drafts.record(id).put(txn, data);
        await receipt.put(txn, {'time': today.millisecondsSinceEpoch});
        if (source == 'ball') open = Capture.fromMap(id, data);
      }
      return open;
    });
  }
}
