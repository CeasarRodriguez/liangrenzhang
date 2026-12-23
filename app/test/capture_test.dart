import 'dart:io';

import 'package:couple_ledger/core/budget.dart';
import 'package:couple_ledger/core/categories.dart';
import 'package:couple_ledger/core/dates.dart';
import 'package:couple_ledger/core/entry_filter.dart';
import 'package:couple_ledger/data/capture.dart';
import 'package:couple_ledger/data/local_db.dart';
import 'package:couple_ledger/data/models.dart';
import 'package:couple_ledger/data/native.dart';
import 'package:couple_ledger/data/repository.dart';
import 'package:couple_ledger/data/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_io.dart';
import 'package:sembast/sembast_memory.dart';

class FakeNative extends NativeBridge {
  List<Json> rows = [];
  final ack = <String>[];
  @override
  Future<List<Json>> readCaptures(String scope) async => rows;
  @override
  Future<void> ackCaptures(String scope, List<String> tokens) async {
    ack.addAll(tokens);
  }

  @override
  Future<void> stopCapture({bool clear = false}) async {
    if (clear) rows.clear();
  }
}

class DisconnectedLedger extends AppServices {
  DisconnectedLedger(LocalDb database, NativeBridge native)
    : super(
        env: AppEnv(native: native, platform: 'android', dir: Directory.systemTemp.path, caPem: null),
        mode: AppMode.online,
        db: database,
      ) {
    serverUrl = 'https://ledger.test';
    session.value = Session(SessionStage.ready, userId: userId, householdId: householdId);
  }
  @override
  String get userId => 'alice';
  @override
  String get householdId => 'family';
}

void main() {
  final now = DateTime.now();
  final day = isoDate(now);
  final month = Month.of(now);
  Entry entry(String category, int amount, {String type = typeExpense, String owner = 'me', bool deleted = false}) =>
      Entry(
        id: category,
        household: 'h',
        owner: owner,
        type: type,
        amount: amount,
        category: category,
        occurredOn: day,
        deleted: deleted,
      );
  test('categories distinguish income, expense, owner, month and ignore deleted entries', () {
    final all = [
      entry('宠物', 500),
      entry('宠物', 1000, type: typeIncome),
      entry('购物', 500, owner: 'TA'),
      entry('旧', 200, deleted: true),
    ];
    expect(filterEntries(all, month, OwnerFilter.me, 'me', categories: {(typeExpense, '宠物')}).single.amount, 500);
    expect(
      filterEntries(all, month, OwnerFilter.all, 'me', categories: {(typeExpense, '购物'), (typeIncome, '宠物')}).length,
      2,
    );
    expect(filterEntries(all, month, OwnerFilter.partner, 'me').single.category, '购物');
    expect(filterEntries(all, month.add(-1), OwnerFilter.all, 'me'), isEmpty);
    expect(customHistory(all, typeExpense), ['宠物']);
    for (final name in ['  ', '其它', '其他', '自定义', '猫' * 21]) {
      expect(categoryError(name), isNotNull);
    }
    expect(categoryError('猫' * 20), isNull);
  });
  test('top six + remainder preserve cents, originals and stable order for ties', () {
    final list = [for (final key in 'hgfedcba'.split('')) entry(key, 10)];
    expect(expenseSections([]), isEmpty);
    expect(expenseSections(list.take(6)).last.grouped, isFalse);
    final sections = expenseSections([
      ...list,
      entry('其他', 20),
      entry('无效', 100, deleted: true),
      entry('工资', 500, type: typeIncome),
    ]);
    expect(sections.map((s) => s.name), ['其他（历史）', 'a', 'b', 'c', 'd', 'e', '其它']);
    expect(sections.last.categories, ['f', 'g', 'h']);
    expect(sections.last.amount, 30);
    expect(sections.fold<int>(0, (sum, e) => sum + e.amount), 100);
  });

  late AppServices services;
  late FakeNative native;
  late String scope;
  Json event(
    String token, {
    String source = 'wechat',
    int minutes = 0,
    String name = '清晨咖啡',
    String channel = 'wechat',
  }) => {
    'token': token,
    'source': source,
    'scope': scope,
    'time': now.subtract(Duration(minutes: minutes)).millisecondsSinceEpoch,
    'amount': 2500,
    'channel': channel,
    'merchant': name,
  };
  Future<List<Capture>> drafts() => services.captures.watch(scope).first;
  Future<AppServices> start(LocalDb db) async {
    native = FakeNative();
    final s = AppServices(
      env: AppEnv(native: native, platform: 'android', dir: Directory.systemTemp.path, caPem: null),
      mode: AppMode.offline,
      db: db,
    );
    await s.init();
    scope = s.captureScope;
    return s;
  }

  group('local confirmation', () {
    setUp(() async {
      services = await start(LocalDb(await newDatabaseFactoryMemory().openDatabase('draft.db')));
    });
    tearDown(() async => services.close());
    test('native retries are idempotent, matched sms enriches one draft, no ledger impact', () async {
      native.rows = [event('1'), event('2', source: 'sms', minutes: 29, name: '')];
      await Future.wait([services.drainCaptures(), services.drainCaptures()]);
      expect(native.ack, containsAll(['1', '2']));
      final draft = (await drafts()).single;
      expect(draft.merchant, '清晨咖啡');
      expect(draft.category, '餐饮');
      expect(draft.sources, ['wechat', 'sms']);
      expect(await services.db.watchEntries().first, isEmpty);
      expect(await services.db.pendingOps(), isEmpty);
      await services.captures.ignore(draft);
      await services.drainCaptures();
      expect(await drafts(), isEmpty);
    });
    test('same amount is not enough to auto merge', () async {
      native.rows = [
        event('1'),
        event('2'),
        event('3', source: 'sms', name: ''),
        event('4', source: 'sms', minutes: 31),
        event('5', source: 'sms', channel: ''),
        event('6', source: 'alipay', channel: 'alipay'),
      ];
      await services.drainCaptures();
      expect((await drafts()).length, 6);
    });
    test('reject stale or foreign rows and delete old drafts', () async {
      native.rows = [
        event('1'),
        event('2', minutes: 31 * 1440),
        event('3')..['scope'] = 'another',
        event('4')..['amount'] = 0,
      ];
      await services.drainCaptures();
      expect(await drafts(), hasLength(1));
      await services.captures.ingest(scope, [], now: now.add(const Duration(days: 32)));
      expect(await drafts(), isEmpty);
    });
    test('only one submission succeeds and category is remembered; clearing removes learning', () async {
      native.rows = [event('1')];
      await services.drainCaptures();
      final d = (await drafts()).single;
      Future<Entry> record() => Repository(
        services,
      ).saveEntry(type: typeExpense, amount: d.amount, category: '休闲', occurredOn: d.day, note: d.merchant, capture: d);
      await Future.wait([record(), expectLater(record(), throwsStateError)]);
      await services.drainCaptures();
      expect((await services.db.watchEntries().first).single.id, d.id);
      expect((await services.db.watchNotes().first)[d.id], d.merchant);
      expect(await drafts(), isEmpty);
      native.rows = [event('2')];
      await services.drainCaptures();
      expect((await drafts()).single.category, '休闲');
      await services.logout();
      expect(await drafts(), isEmpty);
      expect(await CaptureStore.choices.count(services.db.db), 0);
    });
    test('ball prefills and confirmation converts a reservation once', () async {
      final r = await Repository(services).reserve(amount: 2500, category: '购物', title: '咖啡杯');
      native.rows = [event('ball', source: 'ball')];
      final c = (await services.drainCaptures())!;
      expect(await services.drainCaptures(), isNull);
      await Repository(services).confirmReservation(r, occurredOn: c.day, amount: 2500, capture: c);
      final e = (await services.db.watchEntries().first).single;
      expect(e.id, r.id);
      expect(e.reserved, isFalse);
      expect(await drafts(), isEmpty);
    });
  });
  test('withdrawing privacy clears drafts in all modes without closing the active ledger', () async {
    final root = await Directory('build/capture-tests').create(recursive: true);
    final temp = await root.createTemp('privacy-');
    final env = AppEnv(native: FakeNative(), platform: 'android', dir: temp.absolute.path, caPem: null);
    await env.acceptPrivacy();
    await env.writeMode(AppMode.offline);
    final active = await AppServices.open(env);
    scope = active.captureScope;
    await Repository(active).saveEntry(type: typeExpense, amount: 1290, category: '宠物', occurredOn: day);
    await active.captures.ingest(scope, [event('t')]);
    final otherPath = '${env.dir}/ledger-relay.db';
    final other = await databaseFactoryIo.openDatabase(otherPath);
    await CaptureStore(other).ingest(scope, [event('r')]);
    await other.close();
    await env.withdrawPrivacy(active.db);
    expect(await env.privacyAccepted(), isFalse);
    expect(await CaptureStore.drafts.count(active.db.db), 0);
    expect((await active.db.watchEntries().first).single.category, '宠物');
    final restored = await databaseFactoryIo.openDatabase(otherPath);
    expect(await CaptureStore.drafts.count(restored), 0);
    await restored.close();
    await active.close();
    await temp.delete(recursive: true);
  });

  test('self-hosted confirmation queues only the public entry and the private note, even after a restart', () async {
    final root = await Directory('build/capture-tests').create(recursive: true);
    final temp = await root.createTemp('queue-');
    final path = '${temp.path}/ledger.db';
    native = FakeNative();
    services = DisconnectedLedger(LocalDb(await databaseFactoryIo.openDatabase(path)), native);
    scope = services.captureScope;
    native.rows = [event('payment')];
    await services.drainCaptures();
    expect(await services.db.pendingOps(), isEmpty);
    final c = (await drafts()).single;
    await Repository(
      services,
    ).saveEntry(type: typeExpense, category: '咖啡', amount: c.amount, occurredOn: c.day, note: c.merchant, capture: c);
    await services.close();
    services = DisconnectedLedger(LocalDb(await databaseFactoryIo.openDatabase(path)), native);
    await services.drainCaptures();
    final ops = await services.db.pendingOps();
    expect(ops.map((op) => op.value['collection']), ['entries', 'entry_details']);
    expect(ops.first.value['body'], (await services.db.getEntry(c.id))!.toApi());
    expect(ops.first.value.toString(), isNot(contains(c.merchant)));
    expect((ops.last.value['body'] as Map)['note'], c.merchant);
    expect(await drafts(), isEmpty);
    await services.close();
    await temp.delete(recursive: true);
  });

  test('disk restart retains candidate and does not reimport after confirmation', () async {
    final root = await Directory('build/capture-tests').create(recursive: true);
    final temp = await root.createTemp('draft-');
    final path = '${temp.path}/local.db';
    services = await start(LocalDb(await databaseFactoryIo.openDatabase(path)));
    native.rows = [event('p')];
    await services.drainCaptures();
    await services.close();
    services = await start(LocalDb(await databaseFactoryIo.openDatabase(path)));
    final c = (await drafts()).single;
    await Repository(
      services,
    ).saveEntry(type: typeExpense, category: '宠物', amount: c.amount, occurredOn: c.day, capture: c);
    await services.close();
    services = await start(LocalDb(await databaseFactoryIo.openDatabase(path)));
    native.rows = [event('p')];
    await services.drainCaptures();
    expect(await drafts(), isEmpty);
    expect((await services.db.watchEntries().first).single.category, '宠物');
    await services.close();
    await temp.delete(recursive: true);
  });
}
