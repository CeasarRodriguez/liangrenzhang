// Savings-goal math. Mirrors server/internal/budget (Go); both are tested
// against shared/budget_cases.json, so keep them in sync.

const typeIncome = 'income';
const typeExpense = 'expense';

const levelMonth80 = 'month_80';
const levelMonth100 = 'month_100';
const levelMonth120 = 'month_120';
const levelPeriodOver = 'period_over';
const allLevels = [levelMonth80, levelMonth100, levelMonth120, levelPeriodOver];

const usedPercentOverflow = 999;

/// How long into the next month a month's income can still be recorded
/// before the month is settled.
const incomeGraceDays = 7;

/// The income-plan bucket for members not listed by user id (e.g. a partner
/// who has not joined yet).
const othersKey = '*';

class Month implements Comparable<Month> {
  const Month(this.year, this.month);

  final int year;
  final int month; // 1..12

  static Month parse(String s) {
    final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(s);
    if (m == null) throw FormatException('invalid month', s);
    final month = int.parse(m.group(2)!);
    if (month < 1 || month > 12) throw FormatException('invalid month', s);
    return Month(int.parse(m.group(1)!), month);
  }

  static Month? tryParse(String s) {
    try {
      return parse(s);
    } on FormatException {
      return null;
    }
  }

  static Month ofDate(String date) => parse(date.substring(0, 7));

  factory Month.of(DateTime t) => Month(t.year, t.month);

  int get index => year * 12 + month - 1;

  int get daysIn => DateTime.utc(year, month + 1, 0).day;

  Month add(int months) {
    final i = index + months;
    return Month(i ~/ 12, i % 12 + 1);
  }

  /// Inclusive count of months from this to [other].
  int monthsUntil(Month other) => other.index - index + 1;

  @override
  String toString() => '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}';

  String get label => '$year年$month月';

  @override
  int compareTo(Month other) => index.compareTo(other.index);

  @override
  bool operator ==(Object other) => other is Month && other.year == year && other.month == month;

  @override
  int get hashCode => index;
}

class Goal {
  const Goal({
    required this.startMonth,
    required this.endMonth,
    required this.plannedIncome,
    required this.savingsTarget,
    this.incomePlan = const {},
    this.fixed = const [],
  });

  final Month startMonth;
  final Month endMonth;
  final int plannedIncome;
  final int savingsTarget;

  /// Each member's expected monthly income by user id, with [othersKey]
  /// covering everyone not listed. Goals created before per-member planning
  /// leave it empty: [plannedIncome] is then spread evenly over the period
  /// as a single household bucket.
  final Map<String, int> incomePlan;

  /// The monthly expenses nobody records (rent, loans, subscriptions): the
  /// budget sets them aside before the monthly limit.
  final List<FixedExpense> fixed;

  int get totalMonths => startMonth.monthsUntil(endMonth);

  bool contains(Month m) => m.index >= startMonth.index && m.index <= endMonth.index;

  /// The fixed expense total due in [m], 0 outside the period.
  int fixedIn(Month m) {
    if (!contains(m)) return 0;
    return fixed.where((f) => f.appliesTo(m)).fold(0, (a, f) => a + f.amount);
  }

  /// The fixed expenses of the whole period.
  int get fixedTotal {
    var total = 0;
    for (var m = startMonth; m.index <= endMonth.index; m = m.add(1)) {
      total += fixedIn(m);
    }
    return total;
  }
}

/// An expense paid every month without being recorded.
class FixedExpense {
  const FixedExpense({required this.name, required this.amount, this.category = '', this.from, this.to});

  final String name;
  final int amount;
  final String category;

  /// Limits it to part of the period (inclusive); null means from the start
  /// / until the end.
  final Month? from;
  final Month? to;

  bool appliesTo(Month m) => (from == null || m.index >= from!.index) && (to == null || m.index <= to!.index);

  static FixedExpense? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name'], amount = j['amount'];
    if (name is! String || amount is! num) return null;
    final category = j['category'];
    return FixedExpense(
      name: name,
      amount: amount.toInt(),
      category: category is String ? category : '',
      from: Month.tryParse(j['from'] as String? ?? ''),
      to: Month.tryParse(j['to'] as String? ?? ''),
    );
  }

  static List<FixedExpense> listFromJson(Object? j) =>
      j is List ? j.map(fromJson).whereType<FixedExpense>().toList() : const [];

  Map<String, Object> toJson() => {
    'name': name,
    'amount': amount,
    if (category.isNotEmpty) 'category': category,
    if (from != null) 'from': from.toString(),
    if (to != null) 'to': to.toString(),
  };
}

class BudgetEntry {
  const BudgetEntry({required this.type, required this.amount, required this.date, this.owner = ''});

  final String owner;
  final String type;
  final int amount;
  final String date; // YYYY-MM-DD
}

class Snapshot {
  const Snapshot({
    required this.month,
    required this.inPeriod,
    required this.expectedIncome,
    required this.budget,
    required this.spentBefore,
    required this.monthsLeft,
    required this.monthLimit,
    required this.monthSpent,
    required this.monthIncome,
    required this.monthRemaining,
    required this.usedPercent,
    required this.periodSpent,
    required this.periodIncome,
    required this.saved,
    required this.toTarget,
    required this.expectedSaved,
    required this.periodOver,
    required this.daysLeft,
    required this.dailyAllowance,
    this.monthFixed = 0,
    this.periodFixed = 0,
  });

  final String month;
  final bool inPeriod;
  final int expectedIncome;
  final int budget;
  final int spentBefore;
  final int monthsLeft;
  final int monthLimit;
  final int monthSpent;
  final int monthIncome;
  final int monthRemaining;
  final int usedPercent;
  final int periodSpent;
  final int periodIncome;
  final int saved;
  final int toTarget;
  final int expectedSaved;
  final bool periodOver;
  final int daysLeft;
  final int dailyAllowance;

  /// [month]'s fixed expenses, and their sum over every period month up to
  /// and including it. Neither counts toward the monthly limit, but both
  /// are taken out of the savings.
  final int monthFixed;
  final int periodFixed;

  Map<String, Object> toJson() => {
    'month': month,
    'in_period': inPeriod,
    'expected_income': expectedIncome,
    'budget': budget,
    'spent_before': spentBefore,
    'months_left': monthsLeft,
    'month_limit': monthLimit,
    'month_spent': monthSpent,
    'month_income': monthIncome,
    'month_remaining': monthRemaining,
    'used_percent': usedPercent,
    'period_spent': periodSpent,
    'period_income': periodIncome,
    'saved': saved,
    'to_target': toTarget,
    'expected_saved': expectedSaved,
    'period_over': periodOver,
    'days_left': daysLeft,
    'daily_allowance': dailyAllowance,
    'month_fixed': monthFixed,
    'period_fixed': periodFixed,
  };
}

/// Computes the budget snapshot of [month] from all (non-deleted) household
/// entries. [today] is the local calendar date.
Snapshot computeSnapshot(Goal g, Iterable<BudgetEntry> entries, Month month, DateTime today) {
  final inPeriod = g.contains(month);
  final income = expectedIncome(g, entries, today);
  var periodFixed = 0;
  for (var m = g.startMonth; m.index <= g.endMonth.index && m.index <= month.index; m = m.add(1)) {
    periodFixed += g.fixedIn(m);
  }
  final budget = income - g.savingsTarget - g.fixedTotal;

  var monthSpent = 0, monthIncome = 0, periodSpent = 0, periodIncome = 0, spentBefore = 0;

  for (final e in entries) {
    final Month em;
    try {
      em = Month.ofDate(e.date);
    } on Object {
      continue;
    }
    if (em == month) {
      if (e.type == typeExpense) {
        monthSpent += e.amount;
      } else if (e.type == typeIncome) {
        monthIncome += e.amount;
      }
    }
    if (!g.contains(em) || em.index > month.index) continue;
    if (e.type == typeExpense) {
      periodSpent += e.amount;
      if (em.index < month.index) spentBefore += e.amount;
    } else if (e.type == typeIncome) {
      periodIncome += e.amount;
    }
  }

  var monthsLeft = 0, monthLimit = 0, expectedSaved = 0;
  if (inPeriod) {
    monthsLeft = g.endMonth.index - month.index + 1;
    final left = budget - spentBefore;
    if (left > 0) monthLimit = left ~/ monthsLeft;
    final elapsed = month.index - g.startMonth.index + 1;
    expectedSaved = g.savingsTarget * elapsed ~/ g.totalMonths;
  }

  final monthRemaining = monthLimit - monthSpent;
  var usedPercent = 0;
  if (monthLimit > 0) {
    usedPercent = monthSpent * 100 ~/ monthLimit;
  } else if (monthSpent > 0) {
    usedPercent = usedPercentOverflow;
  }

  final saved = periodIncome - periodSpent - periodFixed;
  final toTarget = g.savingsTarget - saved < 0 ? 0 : g.savingsTarget - saved;
  final periodOver = inPeriod && periodSpent > (budget > 0 ? budget : 0);

  final todayMonth = Month.of(today);
  var daysLeft = 0;
  if (month == todayMonth) {
    daysLeft = month.daysIn - today.day + 1;
  } else if (month.index > todayMonth.index) {
    daysLeft = month.daysIn;
  }
  final dailyAllowance = monthRemaining > 0 && daysLeft > 0 ? monthRemaining ~/ daysLeft : 0;

  return Snapshot(
    month: month.toString(),
    inPeriod: inPeriod,
    expectedIncome: income,
    budget: budget,
    spentBefore: spentBefore,
    monthsLeft: monthsLeft,
    monthLimit: monthLimit,
    monthSpent: monthSpent,
    monthIncome: monthIncome,
    monthRemaining: monthRemaining,
    usedPercent: usedPercent,
    periodSpent: periodSpent,
    periodIncome: periodIncome,
    saved: saved,
    toTarget: toTarget,
    expectedSaved: expectedSaved,
    periodOver: periodOver,
    daysLeft: daysLeft,
    dailyAllowance: dailyAllowance,
    monthFixed: g.fixedIn(month),
    periodFixed: periodFixed,
  );
}

/// [bucket]'s expected income in the [k]-th period month.
int plannedIncomeOf(Goal g, String bucket, int k) {
  if (g.incomePlan.isEmpty) {
    final n = g.totalMonths;
    return g.plannedIncome * (k + 1) ~/ n - g.plannedIncome * k ~/ n;
  }
  return g.incomePlan[bucket] ?? 0;
}

/// The income-plan bucket an entry [owner] belongs to.
String incomeBucket(Goal g, String owner) => g.incomePlan.containsKey(owner) ? owner : othersKey;

/// Every income-plan bucket of [g], [othersKey] first.
List<String> incomeBuckets(Goal g) => [othersKey, ...g.incomePlan.keys.where((b) => b != othersKey)];

/// Income recorded per bucket in each period month (index 0 = start month).
Map<String, List<int>> actualIncome(Goal g, Iterable<BudgetEntry> entries) {
  final n = g.totalMonths;
  final actual = {for (final b in incomeBuckets(g)) b: List.filled(n, 0)};
  for (final e in entries) {
    if (e.type != typeIncome) continue;
    final Month em;
    try {
      em = Month.ofDate(e.date);
    } on Object {
      continue;
    }
    if (!g.contains(em)) continue;
    actual[incomeBucket(g, e.owner)]![em.index - g.startMonth.index] += e.amount;
  }
  return actual;
}

/// Estimates the period's total income, member by member and month by month:
/// - later months count the plan;
/// - the current month, and the previous one during its grace period, count
///   what arrived but at least the plan, so income that is merely not
///   recorded yet never tightens the limit;
/// - settled months count what arrived, or the plan for a member who
///   recorded nothing at all that month (most likely forgot).
int expectedIncome(Goal g, Iterable<BudgetEntry> entries, DateTime today) {
  final actual = actualIncome(g, entries);
  final todayIdx = Month.of(today).index;
  var total = 0;
  for (var k = 0; k < g.totalMonths; k++) {
    final idx = g.startMonth.index + k;
    final open = idx >= todayIdx || (idx == todayIdx - 1 && today.day <= incomeGraceDays);
    for (final b in actual.keys) {
      final planned = plannedIncomeOf(g, b, k);
      final got = actual[b]![k];
      if (idx > todayIdx) {
        total += planned;
      } else if (open) {
        total += got > planned ? got : planned;
      } else {
        total += got > 0 ? got : planned;
      }
    }
  }
  return total;
}

/// Buckets that expected income in [month] but recorded none (app only:
/// drives the "record last month's income" reminder).
List<String> missingIncome(Goal g, Iterable<BudgetEntry> entries, Month month) {
  if (!g.contains(month)) return const [];
  final k = month.index - g.startMonth.index;
  final actual = actualIncome(g, entries);
  return [
    for (final b in actual.keys)
      if (plannedIncomeOf(g, b, k) > 0 && actual[b]![k] == 0) b,
  ];
}

/// Alert levels reached by [s], in ascending severity.
List<String> crossedLevels(Snapshot s) {
  if (!s.inPeriod) return const [];
  final levels = <String>[];
  for (final (level, percent) in const [(levelMonth80, 80), (levelMonth100, 100), (levelMonth120, 120)]) {
    if (s.monthSpent > 0 && s.monthSpent * 100 >= percent * s.monthLimit) {
      levels.add(level);
    }
  }
  if (s.periodOver) levels.add(levelPeriodOver);
  return levels;
}
