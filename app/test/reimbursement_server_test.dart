import 'dart:io';

import 'package:couple_ledger/data/local_db.dart';
import 'package:couple_ledger/data/models.dart';
import 'package:couple_ledger/data/native.dart';
import 'package:couple_ledger/data/repository.dart';
import 'package:couple_ledger/data/services.dart';
import 'package:couple_ledger/data/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:sembast/sembast_memory.dart';

import 'receipt_fixture.dart';

class _TestBridge extends NativeBridge {
  @override
  Future<void> stopCapture({bool clear = false}) async {}
}

void main() {
  test('old server keeps normal sync and leaves the unsubmitted payment draft intact', () async {
    final db = LocalDb(await newDatabaseFactoryMemory().openDatabase('legacy.db'));
    final s = AppServices(
      env: AppEnv(native: _TestBridge(), platform: 'test', dir: '.', caPem: null),
      mode: AppMode.online,
      db: db,
    );
    s.serverUrl = 'https://ledger.test';
    s.pb = PocketBase(
      s.serverUrl,
      httpClientFactory: () => MockClient((request) async {
        if (request.url.path.contains('/reimbursements')) return http.Response('{}', 404);
        return http.Response('{"page":1,"perPage":500,"totalItems":0,"totalPages":0,"items":[]}', 200);
      }),
    );
    s.pb.authStore.save('test', RecordModel.fromJson({'id': 'alice', 'household': 'home'}));
    s.session.value = const Session(SessionStage.ready, userId: 'alice', householdId: 'home');
    await db.putLocal('users', {'id': 'bob', 'household': 'home'});
    final sync = SyncService(pb: s.pb, db: db);
    addTearDown(s.close);
    addTearDown(sync.dispose);
    await sync.syncNow();
    expect(sync.status.value.lastError, isNull);
    expect(sync.status.value.online, isTrue);
    await s.captures.ingest(s.captureScope, [
      {
        'token': '1',
        'scope': s.captureScope,
        'time': DateTime.now().millisecondsSinceEpoch,
        'source': 'wechat',
        'amount': 1200,
      },
    ]);
    final draft = (await s.captures.watch(s.captureScope).first).single;
    await expectLater(
      Repository(s).submitReimbursement(
        id: draft.id,
        reviewer: 'bob',
        amount: 1200,
        category: '餐饮',
        occurredOn: draft.day,
        receipt: receiptFixture,
        capture: draft,
      ),
      throwsA(isA<StateError>().having((e) => e.message, 'upgrade', contains('升级服务端'))),
    );
    expect((await s.captures.watch(s.captureScope).first).single.id, draft.id);
    expect(await db.entries.count(db.db), 0);
    expect(await db.reimbursements.count(db.db), 0);
    expect(await db.pendingOps(), isEmpty);
    // If a later pull confirms a submission after a lost response, the
    // matching draft is consumed in the same transaction as the request.
    await db.upsertRemote('reimbursements', [
      {'id': draft.id, 'category': '餐饮', 'status': 'pending'},
    ]);
    expect(await s.captures.watch(s.captureScope).first, isEmpty);
  });

  test('a late response cannot reopen an approved request or restore its screenshot', () async {
    final db = LocalDb(await newDatabaseFactoryMemory().openDatabase('stale.db'));
    addTearDown(db.db.close);
    const pending = {'id': 'test', 'status': 'pending', 'receipt': receiptFixture};
    await db.upsertRemote('reimbursements', [pending]);
    await db.upsertRemote('reimbursements', [
      {...pending, 'status': 'approved', 'receipt': ''},
    ]);
    await db.upsertRemote('reimbursements', [pending]);
    final result = await db.reimbursements.record('test').get(db.db);
    expect(result?['status'], 'approved');
    expect(result?['receipt'], isEmpty);
  });

  // 可选的真实服务端联调。只在本机临时端口和独立目录运行，不读取任何部署配置。
  final binary = Platform.environment['LEDGER_TEST_BINARY'];
  if (binary == null) return;
  test('real PocketBase: partner approval survives server restart and fresh sign-in', () async {
    final directory = await Directory('../dist').createTemp('reimbursement-test-');
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final address = '127.0.0.1:${socket.port}';
    await socket.close();
    final url = 'http://$address';
    Process? process;
    final clients = <AppServices>[];

    Future<void> stop() async {
      for (final client in clients) {
        await client.close();
      }
      clients.clear();
      final server = process;
      if (server != null) {
        server.kill(ProcessSignal.sigterm);
        await server.exitCode;
        process = null;
      }
    }

    addTearDown(() async {
      await stop();
      await directory.delete(recursive: true);
    });

    Future<void> start() async {
      final server = await Process.start(binary, ['serve', '--http=$address', '--dir=${directory.absolute.path}']);
      process = server;
      server.stdout.drain<void>();
      server.stderr.drain<void>();
      final probe = PocketBase(url);
      for (var i = 0; i < 100; i++) {
        try {
          await probe.health.check();
          return;
        } on ClientException {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      fail('本地测试服务未就绪');
    }

    Future<AppServices> phone(String user, {bool register = true}) async {
      final db = LocalDb(await newDatabaseFactoryMemory().openDatabase('$user.db'));
      await db.setSetting('server_url', url);
      final s = AppServices(
        env: AppEnv(native: _TestBridge(), platform: 'test', dir: directory.path, caPem: null),
        mode: AppMode.online,
        db: db,
      );
      clients.add(s);
      await s.init();
      if (register) {
        await s.register(username: user, password: 'test-only-password', name: user);
      } else {
        await s.login(user, 'test-only-password');
      }
      return s;
    }

    Future<void> sync(AppServices s) async {
      for (var i = 0; i < 100; i++) {
        final engine = s.sync;
        if (engine != null && !engine.status.value.syncing) {
          await engine.syncNow();
          final status = engine.status.value;
          expect(status.lastError, isNull);
          expect(status.online, isTrue);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      fail('同步未完成');
    }

    await start();
    final a = await phone('alice');
    await a.createHousehold('测试账本');
    final code = (await a.pb.collection('households').getOne(a.householdId)).getStringValue('invite_code');
    final b = await phone('bob');
    await b.joinHousehold(code);
    await sync(a);
    await sync(b);
    final applicant = a.userId;
    const id = 'reimburse000001';
    await Repository(a).submitReimbursement(
      id: id,
      reviewer: b.userId,
      amount: 1850,
      category: '午饭',
      occurredOn: '2026-12-19',
      receipt: receiptFixture,
      note: '私密',
      message: '谢谢大厨',
    );
    final r =
        (await b.db
                .watchReimbursements(b.householdId, b.userId)
                .firstWhere((items) => items.isNotEmpty)
                .timeout(const Duration(seconds: 5)))
            .single;
    expect(r.receipt, receiptFixture);
    expect(r.pending, isTrue);
    expect(await b.db.watchEntries().first, isEmpty);
    expect(await b.db.watchNotes().first, isEmpty);
    await Repository(b).decideReimbursement(id, approve: true, reply: '准了');
    await sync(a);
    await sync(b);
    expect((await b.db.watchEntries().first).single.owner, applicant);
    expect(await b.db.watchNotes().first, isEmpty);
    expect((await a.db.watchNotes().first)[id], '私密');
    await stop();
    await start();
    final fresh = await phone('alice', register: false);
    await sync(fresh);
    final posted = (await fresh.db.watchEntries().first).single;
    expect(posted.id, id);
    expect(posted.owner, applicant);
    expect(posted.occurredOn, '2026-12-19');
    expect(posted.amount, 1850);
    expect(posted.category, '午饭');
    final done = (await fresh.db.watchReimbursements(fresh.householdId, fresh.userId).first).single;
    expect(done.status, ReviewStatus.approved);
    expect(done.receipt, isEmpty);
    expect(done.reply, '准了');
    expect((await fresh.db.watchNotes().first)[id], '私密');
    expect(fresh.sync, isA<SyncService>());
  });
}
