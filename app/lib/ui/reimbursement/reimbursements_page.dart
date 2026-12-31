import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/budget.dart';
import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../providers.dart';
import '../entry/entry_editor.dart';
import '../widgets.dart';
import 'receipt.dart';

class ReimbursementBanner extends ConsumerWidget {
  const ReimbursementBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(pendingReimbursementsProvider);
    final updates = ref.watch(reimbursementUpdatesProvider);
    if (pending.isEmpty && updates.isEmpty) return const SizedBox.shrink();
    final me = ref.watch(currentUserIdProvider);
    final incoming = pending.where((r) => r.reviewer == me).length;
    final trial = ref.watch(servicesProvider).offline != null;
    final title = incoming > 0
        ? '有 $incoming 笔报销等你盖章'
        : updates.isNotEmpty
        ? '你的 ${updates.length} 笔报销有新回复'
        : trial
        ? '模拟 TA 审批报销'
        : '有 ${pending.length} 笔报销等 TA 盖章';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        color: Theme.of(context).colorScheme.primaryContainer,
        child: ListTile(
          leading: const Icon(Icons.mark_email_unread_outlined),
          title: Text(title),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ReimbursementsPage())),
        ),
      ),
    );
  }
}

class ReimbursementsPage extends ConsumerWidget {
  const ReimbursementsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserIdProvider);
    final members = ref.watch(meAndPartnerProvider);
    final services = ref.watch(servicesProvider);
    final trial = services.offline != null;
    final all = ref.watch(reimbursementsProvider);
    final pending = ref.watch(pendingReimbursementsProvider);
    final updates = ref.watch(reimbursementUpdatesProvider);
    final requests = [
      ...pending.where((r) => r.reviewer == me),
      ...updates,
      ...pending.where((r) => r.owner == me),
      for (final r in all.value ?? const <Reimbursement>[])
        if (!r.pending && (r.owner != me || !r.hasNewReply)) r,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('两人报销'), actions: const [SyncIndicator()]),
      body: RefreshIndicator(
        onRefresh: () async => services.sync?.syncNow(),
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
          itemCount: 1 + requests.length,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('给今天的快乐盖个章', style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 8),
                        const Text('选一张消费截图，写句话给 TA。通过后记在申请人名下，退回不入账。只是两人的小互动，不会转账。'),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: members.partner == null
                              ? null
                              : () => showEntryEditor(context, reimbursement: true),
                          icon: const Icon(Icons.favorite_border_rounded),
                          label: Text(members.partner == null ? '等另一半加入家庭' : '发起报销'),
                        ),
                        if (trial)
                          const Padding(padding: EdgeInsets.only(top: 8), child: Text('单机体验中，点开自己的申请就能模拟 TA 盖章。')),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (all.hasError)
                    const Text('暂时无法读取报销记录，请下拉刷新')
                  else if (!all.hasValue)
                    const LinearProgressIndicator()
                  else if (requests.isEmpty)
                    const EmptyHint(icon: Icons.mail_outline_rounded, text: '还没有报销申请\n也可以在「记一笔」中选择「申请报销」'),
                ],
              );
            }
            final r = requests[i - 1];
            final mine = r.owner == me;
            final who = members.nameOf(r.owner);
            final action = switch (r.status) {
              ReviewStatus.pending =>
                trial
                    ? '模拟审批'
                    : mine
                    ? '等 TA 盖章'
                    : '等我盖章',
              ReviewStatus.approved => '已通过',
              ReviewStatus.declined => '已退回',
              ReviewStatus.withdrawn => '已撤回',
            };
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SectionCard(
                onTap: () {
                  if (mine && r.hasNewReply) {
                    ref.read(repositoryProvider).markReimbursementSeen(r.id);
                  }
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    showDragHandle: true,
                    builder: (_) => _ReviewSheet(id: r.id),
                  );
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        CategoryAvatar(type: typeExpense, category: r.category),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(yuan(r.amount), style: Theme.of(context).textTheme.titleLarge),
                              Text(
                                '${r.category} · ${friendlyDate(r.occurredOn)}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Badge(
                          isLabelVisible: mine && r.hasNewReply,
                          child: _Stamp(label: action, approved: r.status == ReviewStatus.approved),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      r.message.isEmpty ? '$who 的申请' : '$who 的申请 · ${r.message}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (r.reply.isNotEmpty)
                      Text(
                        '${members.nameOf(r.reviewer)} 的回复 · ${r.reply}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Stamp extends StatelessWidget {
  const _Stamp({required this.label, required this.approved});
  final String label;
  final bool approved;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = approved ? colors.primary : colors.onSurfaceVariant;
    return Transform.rotate(
      angle: approved ? -0.09 : 0,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 8),
        decoration: BoxDecoration(
          color: ink.withValues(alpha: 0.06),
          border: Border.all(color: ink.withValues(alpha: 0.6), width: 1.5),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (approved) ...[Icon(Icons.favorite_rounded, color: ink, size: 15), const SizedBox(width: 4)],
            Text(
              label,
              style: TextStyle(color: ink, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReviewSheet extends ConsumerStatefulWidget {
  const _ReviewSheet({required this.id});
  final String id;

  @override
  ConsumerState<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends ConsumerState<_ReviewSheet> {
  final _reply = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _withdraw() async {
    final relay = ref.read(servicesProvider).relay != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('撤回这笔报销？'),
        content: Text(relay ? '同步后将从申请中移除截图。如果 TA 已经离线审批，以审批结果为准。' : '撤回后将从申请中移除截图，不会记账。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('确认撤回')),
        ],
      ),
    );
    if (ok == true && mounted) await _act((repo) => repo.withdrawReimbursement(widget.id));
  }

  Future<void> _decide(bool approve) =>
      _act((repo) => repo.decideReimbursement(widget.id, approve: approve, reply: _reply.text));

  Future<void> _act(Future<void> Function(Repository) action) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    await runGuarded(context, () => action(ref.read(repositoryProvider)), inSheet: true);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final r = ref.watch(reimbursementsProvider).value?.where((r) => r.id == widget.id).firstOrNull;
    if (r == null) return const EmptyHint(icon: Icons.mail_outline_rounded, text: '找不到这笔申请');
    final trial = ref.watch(servicesProvider).offline != null;
    final members = ref.watch(meAndPartnerProvider);
    final me = ref.watch(currentUserIdProvider);
    final canReview = r.pending && (trial || r.reviewer == me);
    final approved = r.status == ReviewStatus.approved;
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(22, 0, 22, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${members.nameOf(r.owner)} 的报销申请', style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              yuan(r.amount),
              style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            Text('${r.category} · ${r.occurredOn}', textAlign: TextAlign.center),
            const SizedBox(height: 14),
            if (r.message.isNotEmpty) ...[
              Text('“${r.message}”', style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 12),
            ],
            if (r.pending) ...[ReceiptPreview(r.receipt), const SizedBox(height: 12)],
            if (canReview) ...[
              if (trial) const Text('正在模拟 TA 审批'),
              TextField(
                controller: _reply,
                maxLength: 100,
                enabled: !_saving,
                decoration: const InputDecoration(labelText: '给 TA 的回复（选填）'),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final phrase in const ['准啦，开心最重要', '下次带上我', '先欠我一个抱抱'])
                    ActionChip(label: Text(phrase), onPressed: _saving ? null : () => _reply.text = phrase),
                ],
              ),
              const SizedBox(height: 12),
              const Text('通过后自动记一笔支出，退回不入账。处理后将移除截图。'),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _saving ? null : () => _decide(true),
                icon: const Icon(Icons.favorite_rounded),
                label: const Text('盖章通过'),
              ),
              TextButton(onPressed: _saving ? null : () => _decide(false), child: const Text('退回给 TA')),
            ] else if (r.pending)
              Text('等${members.nameOf(r.reviewer)}盖章，通过后自动入账。', textAlign: TextAlign.center)
            else ...[
              Center(
                child: _Stamp(
                  label: approved
                      ? '已通过 · 已记账'
                      : r.status == ReviewStatus.withdrawn
                      ? '已撤回 · 未入账'
                      : '已退回 · 未入账',
                  approved: approved,
                ),
              ),
              const SizedBox(height: 16),
              if (r.reply.isNotEmpty) ...[
                Text('${members.nameOf(r.reviewer)} 的回复', style: theme.textTheme.labelMedium),
                const SizedBox(height: 4),
                Text(r.reply, style: theme.textTheme.titleMedium),
                const SizedBox(height: 16),
              ],
              Text('消费截图已从申请中移除', style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.tonal(onPressed: () => Navigator.pop(context), child: const Text('收好啦')),
            ],
            if (r.pending && r.owner == me)
              TextButton(onPressed: _saving ? null : _withdraw, child: const Text('撤回申请')),
          ],
        ),
      ),
    );
  }
}
