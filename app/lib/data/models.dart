import 'dart:convert';

import '../core/budget.dart';
import '../core/dates.dart';

/// Local records keep the server JSON shape plus a few `_`-prefixed flags.
typedef Json = Map<String, dynamic>;

/// 两台手机离线操作冲突时，已产生的账目优先，其次保留对方已做出的回复。
enum ReviewStatus { pending, withdrawn, declined, approved }

/// 报销单独立于账目。通过后才会有一笔同 ID 的支出。
class Reimbursement {
  const Reimbursement({
    required this.id,
    required this.household,
    required this.owner,
    required this.reviewer,
    required this.amount,
    required this.category,
    required this.occurredOn,
    required this.receipt,
    this.message = '',
    this.status = ReviewStatus.pending,
    this.reply = '',
    this.seen = false,
    this.created = '',
  });

  final String id, household, owner, reviewer, category, occurredOn, receipt, message, reply, created;
  final int amount;
  final ReviewStatus status;
  final bool seen;
  bool get pending => status == ReviewStatus.pending;
  bool get hasNewReply => !seen && (status == ReviewStatus.approved || status == ReviewStatus.declined);
  String get actor => pending || status == ReviewStatus.withdrawn ? owner : reviewer;

  static const maxReceiptBytes = 240 * 1024;

  static bool validReceipt(String encoded) {
    if (encoded.isEmpty || encoded.length > maxReceiptBytes * 4 ~/ 3) return false;
    try {
      final bytes = base64Decode(encoded);
      return bytes.length >= 4 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes[bytes.length - 2] == 0xff &&
          bytes.last == 0xd9;
    } on FormatException {
      return false;
    }
  }

  bool get valid {
    final date = DateTime.tryParse(occurredOn);
    return RegExp(r'^[a-z0-9]{15}$').hasMatch(id) &&
        household.isNotEmpty &&
        owner.isNotEmpty &&
        reviewer.isNotEmpty &&
        reviewer != owner &&
        amount > 0 &&
        amount <= 100000000000 &&
        category.trim().isNotEmpty &&
        category.runes.length <= 20 &&
        date != null &&
        isoDate(date) == occurredOn &&
        message.runes.length <= 100 &&
        reply.runes.length <= 100 &&
        (pending ? validReceipt(receipt) && reply.isEmpty : receipt.isEmpty);
  }

  factory Reimbursement.fromJson(Json j) => Reimbursement(
    id: j['id'] as String,
    household: j['household'] as String,
    owner: j['owner'] as String,
    reviewer: j['reviewer'] as String,
    amount: (j['amount'] as num).toInt(),
    category: j['category'] as String,
    occurredOn: j['occurred_on'] as String,
    receipt: j['receipt'] as String,
    message: j['message'] as String? ?? '',
    status: ReviewStatus.values.byName(j['status'] as String),
    reply: j['reply'] as String? ?? '',
    seen: j['_seen'] == true,
    created: j['created'] as String? ?? '',
  );

  Json toJson() => {
    'id': id,
    'household': household,
    'owner': owner,
    'reviewer': reviewer,
    'amount': amount,
    'category': category,
    'occurred_on': occurredOn,
    'receipt': receipt,
    'message': message,
    'status': status.name,
    'reply': reply,
    if (created.isNotEmpty) 'created': created,
  };

  Entry toExpense() => Entry(
    id: id,
    household: household,
    owner: owner,
    type: typeExpense,
    amount: amount,
    category: category,
    occurredOn: occurredOn,
  );
}

class Entry {
  const Entry({
    required this.id,
    required this.household,
    required this.owner,
    required this.type,
    required this.amount,
    required this.category,
    required this.occurredOn,
    this.reserved = false,
    this.title = '',
    this.deleted = false,
    this.updated = '',
    this.created = '',
    this.pending = false,
  });

  final String id;
  final String household;
  final String owner;
  final String type;
  final int amount;
  final String category;
  final String occurredOn; // YYYY-MM-DD

  /// Pre-deducted for a planned purchase: counted as spent, not bought yet.
  final bool reserved;

  /// Item name of a reservation, visible to both partners.
  final String title;
  final bool deleted;
  final String updated;
  final String created;

  /// Not yet confirmed by the server.
  final bool pending;

  bool get isExpense => type == typeExpense;
  Month get month => Month.ofDate(occurredOn);

  BudgetEntry toBudget() => BudgetEntry(owner: owner, type: type, amount: amount, date: occurredOn);

  factory Entry.fromJson(Json j) => Entry(
    id: j['id'] as String,
    household: j['household'] as String? ?? '',
    owner: j['owner'] as String? ?? '',
    type: j['type'] as String? ?? typeExpense,
    amount: (j['amount'] as num?)?.toInt() ?? 0,
    category: j['category'] as String? ?? '其他',
    occurredOn: j['occurred_on'] as String? ?? '',
    reserved: j['reserved'] as bool? ?? false,
    title: j['title'] as String? ?? '',
    deleted: j['deleted'] as bool? ?? false,
    updated: j['updated'] as String? ?? '',
    created: j['created'] as String? ?? '',
    pending: j['_pending'] as bool? ?? false,
  );

  /// Body sent to the server.
  Json toApi() => {
    'id': id,
    'household': household,
    'owner': owner,
    'type': type,
    'amount': amount,
    'category': category,
    'occurred_on': occurredOn,
    'reserved': reserved,
    'title': title,
    'deleted': deleted,
  };

  Json toLocal() => {...toApi(), 'updated': updated, 'created': created, '_pending': pending};

  Entry copyWith({
    String? type,
    int? amount,
    String? category,
    String? occurredOn,
    bool? reserved,
    String? title,
    bool? deleted,
    bool? pending,
  }) => Entry(
    id: id,
    household: household,
    owner: owner,
    type: type ?? this.type,
    amount: amount ?? this.amount,
    category: category ?? this.category,
    occurredOn: occurredOn ?? this.occurredOn,
    reserved: reserved ?? this.reserved,
    title: title ?? this.title,
    deleted: deleted ?? this.deleted,
    updated: updated,
    created: created,
    pending: pending ?? this.pending,
  );
}

class GoalRecord {
  const GoalRecord({
    required this.id,
    required this.household,
    required this.startMonth,
    required this.endMonth,
    required this.plannedIncome,
    required this.savingsTarget,
    this.incomePlan = const {},
    this.fixedExpenses = const [],
  });

  final String id;
  final String household;
  final Month startMonth;
  final Month endMonth;
  final int plannedIncome;
  final int savingsTarget;

  /// Expected monthly income per member (see [Goal.incomePlan]); empty for
  /// goals saved before v1.2, which only have the combined [plannedIncome].
  final Map<String, int> incomePlan;

  final List<FixedExpense> fixedExpenses;

  Goal get goal => Goal(
    startMonth: startMonth,
    endMonth: endMonth,
    plannedIncome: plannedIncome,
    savingsTarget: savingsTarget,
    incomePlan: incomePlan,
    fixed: fixedExpenses,
  );

  static GoalRecord? fromJson(Json j) {
    final start = Month.tryParse(j['start_month'] as String? ?? '');
    final end = Month.tryParse(j['end_month'] as String? ?? '');
    if (start == null || end == null) return null;
    return GoalRecord(
      id: j['id'] as String,
      household: j['household'] as String? ?? '',
      startMonth: start,
      endMonth: end,
      plannedIncome: (j['planned_income'] as num?)?.toInt() ?? 0,
      savingsTarget: (j['savings_target'] as num?)?.toInt() ?? 0,
      incomePlan: switch (j['income_plan']) {
        final Map<String, dynamic> plan => {
          for (final e in plan.entries)
            if (e.value is num) e.key: (e.value as num).toInt(),
        },
        _ => const {},
      },
      fixedExpenses: FixedExpense.listFromJson(j['fixed_expenses']),
    );
  }
}

class Member {
  const Member({required this.id, required this.username, required this.name, this.color = ''});

  final String id;
  final String username;
  final String name;
  final String color;

  String get displayName => name.isNotEmpty ? name : username;

  factory Member.fromJson(Json j) => Member(
    id: j['id'] as String,
    username: j['username'] as String? ?? '',
    name: j['name'] as String? ?? '',
    color: j['color'] as String? ?? '',
  );
}

class Household {
  const Household({required this.id, required this.name, required this.inviteCode});

  final String id;
  final String name;
  final String inviteCode;

  factory Household.fromJson(Json j) =>
      Household(id: j['id'] as String, name: j['name'] as String? ?? '', inviteCode: j['invite_code'] as String? ?? '');
}

class AlertItem {
  const AlertItem({
    required this.id,
    required this.kind,
    required this.periodKey,
    required this.title,
    required this.body,
    required this.read,
    required this.created,
  });

  final String id;
  final String kind;
  final String periodKey;
  final String title;
  final String body;
  final bool read;
  final String created;

  factory AlertItem.fromJson(Json j) => AlertItem(
    id: j['id'] as String,
    kind: j['kind'] as String? ?? '',
    periodKey: j['period_key'] as String? ?? '',
    title: j['title'] as String? ?? '',
    body: j['body'] as String? ?? '',
    read: j['read'] as bool? ?? false,
    created: j['created'] as String? ?? '',
  );
}

class AlertMessage {
  const AlertMessage({
    required this.id,
    required this.level,
    required this.text,
    required this.isDefault,
    required this.enabled,
    required this.created,
  });

  final String id;
  final String level;
  final String text;
  final bool isDefault;
  final bool enabled;
  final String created;

  factory AlertMessage.fromJson(Json j) => AlertMessage(
    id: j['id'] as String,
    level: j['level'] as String? ?? '',
    text: j['text'] as String? ?? '',
    isDefault: j['is_default'] as bool? ?? false,
    enabled: j['enabled'] as bool? ?? false,
    created: j['created'] as String? ?? '',
  );
}
