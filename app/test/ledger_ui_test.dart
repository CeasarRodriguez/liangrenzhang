import 'dart:io';

import 'package:couple_ledger/core/budget.dart';
import 'package:couple_ledger/core/dates.dart';
import 'package:couple_ledger/core/theme.dart';
import 'package:couple_ledger/data/local_db.dart';
import 'package:couple_ledger/data/capture.dart';
import 'package:couple_ledger/data/native.dart';
import 'package:couple_ledger/data/repository.dart';
import 'package:couple_ledger/data/services.dart';
import 'package:couple_ledger/providers.dart';
import 'package:couple_ledger/ui/entry/capture_pages.dart';
import 'package:couple_ledger/ui/entry/entry_editor.dart';
import 'package:couple_ledger/ui/records/records_page.dart';
import 'package:couple_ledger/ui/stats/stats_page.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  late AppServices services;
  setUp(() async {
    services = AppServices(
      env: AppEnv(native: NativeBridge(), platform: 'android', dir: Directory.systemTemp.path, caPem: null),
      mode: AppMode.offline,
      db: LocalDb(await newDatabaseFactoryMemory().openDatabase('ui.db')),
    );
    await services.init();
  });
  tearDown(() async => services.close());

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [servicesProvider.overrideWithValue(services)],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> spend(String name, int amount) async {
    await Repository(
      services,
    ).saveEntry(type: typeExpense, amount: amount, category: name, occurredOn: isoDate(DateTime.now()));
  }

  testWidgets('notification capture requires opt-in and respects each source switch', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('couple_ledger/native');
    List<String> sources = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'captureStatus') return {'supported': true, 'granted': true, 'sources': sources};
      if (call.method == 'configureCapture') {
        expect(call.arguments['scope'], services.captureScope);
        sources = List<String>.from(call.arguments['sources'] as List);
        return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await show(tester, const CaptureSettingsPage());
    await tap(tester, '自动识别消费');
    expect(sources, isEmpty);
    await tap(tester, '取消');
    expect(sources, isEmpty);
    await tap(tester, '自动识别消费');
    await tap(tester, '继续');
    expect(sources, ['wechat', 'alipay', 'sms']);
    await tap(tester, '银行短信');
    expect(sources, ['wechat', 'alipay']);
    await tap(tester, '自动识别消费');
    expect(sources, isEmpty);
  });

  testWidgets('custom category validates and saves the trimmed name', (tester) async {
    await show(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(onPressed: () => showEntryEditor(context), child: const Text('打开')),
        ),
      ),
    );
    await tap(tester, '打开');
    await tester.enterText(find.byType(TextField).first, '19.50');
    await tap(tester, '自定义');
    await tap(tester, '确定');
    expect(find.text('请输入分类名称'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), ' 宠物 ');
    await tap(tester, '确定');
    await tap(tester, '记下来');
    await tester.runAsync(() async {
      expect((await services.db.entries.find(services.db.db)).single.value['category'], '宠物');
    });
    await tap(tester, '打开');
    expect(find.text('宠物'), findsOneWidget);
  });

  testWidgets('tap a ring segment or grouped legend, drill down and return', (tester) async {
    for (var i = 1; i <= 8; i++) {
      await tester.runAsync(() => spend('自选$i', i * 100));
    }
    await show(tester, const StatsPage());
    final pie = find.byType(PieChart);
    expect(tester.widget<PieChart>(pie).data.sections.length, 7);
    await tester.tapAt(tester.getCenter(pie) + const Offset(60, 35));
    await tester.pumpAndSettle();
    expect(find.text('自选8明细'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, '其它');
    expect(find.text('其它明细'), findsOneWidget);
    expect(find.text('¥3'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '自选1'));
    await tester.pumpAndSettle();
    expect(find.text('¥1'), findsOneWidget);
    expect(find.text('-2'), findsNothing);
  });

  testWidgets('month summary and rows follow selected filters and reset', (tester) async {
    await tester.runAsync(() => spend('宠物', 2500));
    await tester.runAsync(() => spend('交通', 300));
    await show(tester, const RecordsPage());
    await tap(tester, '分类筛选');
    await tester.tap(find.widgetWithText(FilterChip, '宠物'));
    await tester.pumpAndSettle();
    await tap(tester, '确定（1）');
    expect(find.text('支出 · 宠物'), findsOneWidget);
    expect(find.text('25'), findsOneWidget);
    expect(find.text('交通'), findsNothing);
    await tap(tester, '清空');
    expect(find.text('交通'), findsOneWidget);
    expect(find.text('28'), findsOneWidget);
  });

  testWidgets('confirming a suggestion writes one entry and only a private note', (tester) async {
    await tester.runAsync(
      () => services.captures.ingest(services.captureScope, [
        {
          'source': 'alipay',
          'token': 'one',
          'amount': 1500,
          'time': DateTime.now().millisecondsSinceEpoch,
          'scope': services.captureScope,
          'merchant': '清晨咖啡',
        },
      ]),
    );
    await show(tester, const PendingPage());
    await tap(tester, '确认');
    expect(find.text('没有待确认的消费'), findsOneWidget);
    await tester.runAsync(() async {
      final record = (await services.db.entries.find(services.db.db)).single;
      expect(record.value['category'], '餐饮');
      expect(record.value.toString(), isNot(contains('清晨咖啡')));
      expect((await services.db.notes.record(record.key).get(services.db.db))?['note'], '清晨咖啡');
    });
  });

  testWidgets('review checks same-day manual entry and cancels without writing', (tester) async {
    await tester.runAsync(() async {
      await spend('餐饮', 2500);
      await services.captures.ingest(services.captureScope, [
        {
          'source': 'wechat',
          'token': 'abc',
          'amount': 2500,
          'time': DateTime.now().millisecondsSinceEpoch,
          'scope': services.captureScope,
          'merchant': '咖啡店',
        },
      ]);
    });
    await show(tester, const PendingPage());
    await tap(tester, '查看并确认');
    await tap(tester, '确认入账');
    expect(find.text('可能重复记账'), findsOneWidget);
    await tap(tester, '返回核对');
    await tester.runAsync(() async {
      expect(await services.db.entries.count(services.db.db), 1);
      expect(await CaptureStore.drafts.count(services.db.db), 1);
    });
  });
}
