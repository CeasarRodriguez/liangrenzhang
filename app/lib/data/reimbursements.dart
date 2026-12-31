part of 'repository.dart';

extension ReimbursementActions on Repository {
  Future<void> markReimbursementSeen(String id) async {
    final record = s.db.reimbursements.record(id);
    await s.db.db.transaction((txn) async {
      final raw = await record.get(txn);
      if (raw != null && raw['owner'] == s.userId && raw['status'] != 'pending') {
        await record.put(txn, {...raw, '_seen': true});
      }
    });
  }

  Future<void> submitReimbursement({
    required String id,
    required String reviewer,
    required int amount,
    required String category,
    required String occurredOn,
    required String receipt,
    String message = '',
    String note = '',
    Capture? capture,
  }) async {
    final request = Reimbursement(
      id: capture?.id ?? id,
      household: s.householdId,
      owner: s.userId,
      reviewer: reviewer,
      amount: amount,
      category: category.trim(),
      occurredOn: occurredOn,
      receipt: receipt,
      message: message.trim(),
    );
    if (!request.valid || note.runes.length > 200) throw StateError('请核对报销信息和消费截图');
    final partner = await s.db.members.record(reviewer).get(s.db.db);
    if (partner?['household'] != request.household) throw StateError('请先邀请另一半加入家庭');

    Future<void> checkDraft(DatabaseClient db) async {
      _checkAccount(request.household, request.owner);
      if (capture != null) {
        final draft = await CaptureStore.drafts.record(capture.id).get(db);
        if (capture.scope != s.captureScope || draft?['scope'] != capture.scope) {
          throw StateError('待确认记录已处理或账户已切换');
        }
      }
    }

    if (!_local) {
      await checkDraft(s.db.db);
      final result = await _postReimbursement('', {...request.toJson(), 'note': note.trim()});
      _checkAccount(request.household, request.owner);
      if (result.id != request.id || result.owner != request.owner || result.reviewer != reviewer) {
        throw StateError('报销申请未确认，请刷新记录');
      }
      await s.db.upsertRemote('reimbursements', [result.toJson()]);
    } else {
      await s.db.db.transaction((txn) async {
        await checkDraft(txn);
        if (await s.db.reimbursements.record(request.id).exists(txn) ||
            await s.db.entries.record(request.id).exists(txn)) {
          throw StateError('这笔消费已经处理过了');
        }
        await _putLocal('reimbursements', request.toJson(), client: txn);
        // The note never enters the relay record, its outbox or a snapshot.
        if (note.trim().isNotEmpty) {
          await s.db.putLocal('entry_details', {
            'id': request.id,
            'owner': request.owner,
            'entry': request.id,
            'note': note.trim(),
          }, client: txn);
        }
        await capture?.consume(txn, request.category);
      });
    }
    _kick();
  }

  Future<void> decideReimbursement(String id, {required bool approve, String reply = ''}) =>
      _finishReimbursement(id, approve ? ReviewStatus.approved : ReviewStatus.declined, reply);

  Future<void> withdrawReimbursement(String id) => _finishReimbursement(id, ReviewStatus.withdrawn, '');

  Future<void> _finishReimbursement(String id, ReviewStatus status, String reply) async {
    final withdraw = status == ReviewStatus.withdrawn;
    final actor = s.mode == AppMode.offline && !withdraw ? offlinePartnerId : s.userId;
    final home = s.householdId;
    final me = s.userId;
    final decision = {'status': status.name, 'reply': reply.trim()};
    if (reply.runes.length > 100) throw StateError('回复最多 100 个字');

    Future<Reimbursement> pending(DatabaseClient db) async {
      final raw = await s.db.reimbursements.record(id).get(db);
      _checkAccount(home, me);
      if (raw == null || raw['status'] != 'pending') throw StateError('这笔申请已处理');
      final request = Reimbursement.fromJson(Map.of(raw));
      if (!request.valid || request.household != home || (withdraw ? request.owner : request.reviewer) != actor) {
        throw StateError(withdraw ? '只能撤回自己的申请' : '只有另一半可以审批');
      }
      return request;
    }

    if (!_local) {
      await pending(s.db.db);
      final result = await _postReimbursement('/$id/decision', decision);
      _checkAccount(home, me);
      if (result.id != id || result.status != status || result.actor != me) {
        throw StateError('审批结果未确认，请刷新记录');
      }
      await s.db.upsertRemote('reimbursements', [result.toJson()]);
    } else {
      await s.db.db.transaction((txn) async {
        final request = await pending(txn);
        if (status == ReviewStatus.approved) {
          if (await s.db.entries.record(id).exists(txn)) throw StateError('这笔消费已入账');
          await _putLocal('entries', request.toExpense().toApi(), client: txn);
        } else {
          await s.db.notes.record(id).delete(txn);
        }
        await _putLocal('reimbursements', {
          'id': id,
          ...decision,
          'receipt': '',
          if (s.mode == AppMode.offline) '_seen': true,
        }, client: txn);
      });
    }
    _kick();
  }

  void _checkAccount(String home, String user) {
    if (home.isEmpty || user.isEmpty || home != s.householdId || user != s.userId) throw StateError('账户已切换');
  }

  Future<Reimbursement> _postReimbursement(String suffix, Json body) async {
    try {
      final raw = await s.pb
          .send<Json>('/api/ledger/reimbursements$suffix', method: 'POST', body: body)
          .timeout(const Duration(seconds: 30));
      final result = Reimbursement.fromJson(raw);
      if (!result.valid || result.household != s.householdId) throw StateError('请刷新报销记录');
      return result;
    } on ClientException catch (e) {
      if (e.statusCode == 404 && suffix.isEmpty) throw StateError('当前服务器还不支持报销，请先升级服务端');
      rethrow;
    }
  }
}
