import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/budget.dart';
import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/capture.dart';
import '../../providers.dart';
import '../widgets.dart';
import 'entry_editor.dart';

class CaptureSettingsPage extends ConsumerStatefulWidget {
  const CaptureSettingsPage({super.key});
  @override
  ConsumerState<CaptureSettingsPage> createState() => _CaptureSettingsPageState();
}

class _CaptureSettingsPageState extends ConsumerState<CaptureSettingsPage> {
  late final AppLifecycleListener _lifecycle;
  Map<String, dynamic>? _status;
  bool _busy = false;
  bool _requested = false;
  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final s = ref.read(servicesProvider);
    final status = await s.native.captureStatus(s.captureScope);
    if (!mounted) return;
    setState(() => _status = status);
    if (_requested && !_busy) {
      _requested = false;
      if (status['granted'] == true) await _configure(_all);
    }
  }

  static const _all = ['wechat', 'alipay', 'sms'];
  Future<void> _configure(List<String> sources) async {
    final s = ref.read(servicesProvider);
    if (_busy || s.captureScope.isEmpty) return;
    setState(() => _busy = true);
    final ok = await s.native.configureCapture(s.captureScope, sources);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) showMessage(context, s.isAndroid ? '设置未生效，请检查通知使用权' : '未能开启闪控球，请检查截屏授权及设备支持情况');
    await _refresh();
  }

  Future<void> _toggle(bool yes) async {
    if (!yes) {
      _requested = false;
      return _configure([]);
    }
    final s = ref.read(servicesProvider);
    final accept = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.isAndroid ? '允许识别支付通知？' : '允许点击闪控球记账？'),
        content: Text(
          s.isAndroid
              ? '通知使用权允许访问其他应用的通知。开启后仅识别微信支付、支付宝和默认短信应用展示的银行消费通知，可分别关闭。不读取短信收件箱。原文不保存、不上传。'
              : '仅在你点击闪控球时截取当前屏幕，使用本机文字识别提取消费信息。截图会立即释放。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('继续')),
        ],
      ),
    );
    if (!mounted || accept != true) return;
    if (s.isAndroid && _status?['granted'] != true) {
      _requested = true;
      if (!await s.native.openCaptureSettings() && mounted) {
        _requested = false;
        showMessage(context, '请到系统设置中为两人账开启通知使用权');
      }
      return;
    }
    await _configure(s.isAndroid ? _all : ['ball']);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(servicesProvider);
    final android = s.isAndroid;
    final available = _status?['supported'] == true;
    final granted = _status?['granted'] == true;
    final sources = List<String>.from(_status?['sources'] as List? ?? []);
    final enabled = sources.isNotEmpty;
    final count = ref.watch(capturesProvider).value?.length ?? 0;
    final title = android ? '自动记账' : '闪控球记账';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_status == null)
            const LinearProgressIndicator()
          else if (!available)
            Text(android ? '此设备暂不支持通知监听' : '需要支持闪控球和截屏的鸿蒙 6.0.1 或更高版本手机')
          else ...[
            Card(
              child: Column(
                children: [
                  if (android)
                    ListTile(
                      title: const Text('通知使用权'),
                      subtitle: Text(granted ? '已授权' : '未授权，点击前往系统设置'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        if (!await s.native.openCaptureSettings() && context.mounted) {
                          showMessage(context, '请在系统设置中查找通知使用权');
                        }
                      },
                    ),
                  SwitchListTile(
                    title: Text(android ? '自动识别消费' : title),
                    value: enabled,
                    onChanged: _busy ? null : _toggle,
                  ),
                  if (android && enabled)
                    for (final key in _all)
                      SwitchListTile(
                        title: Text(sourceNames[key]!),
                        value: sources.contains(key),
                        onChanged: _busy
                            ? null
                            : (v) => _configure(v ? [...sources, key] : ([...sources]..remove(key))),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('待确认账目'),
                  subtitle: Text('$count 笔'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PendingPage())),
                ),
                ListTile(
                  title: const Text('清空待确认记录'),
                  enabled: count > 0,
                  onTap: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('清空全部待确认记录？'),
                        content: const Text('清空后无法恢复，已确认的账目不受影响。'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
                          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('清空')),
                        ],
                      ),
                    );
                    if (ok == true && context.mounted) await s.captures.clearPending(s.captureScope);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('使用说明与隐私保护', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  android
                      ? '请打开微信、支付宝或默认短信应用的通知和内容显示。通知被隐藏、合并、未发出或后台受限时可能漏记。可在系统设置中检查自启动和后台运行权限。关闭自动识别后可在系统中撤销通知使用权。'
                      : '在应用内开启后，停留在微信、支付宝付款成功页或账单详情页，点击闪控球识别。若闪控球被移除，请回到这里重新开启。',
                ),
                const SizedBox(height: 10),
                const Text(
                  '仅提取消费扣款，原文和截图不保存、不上传。待确认记录仅存本机，超过 30 天后在下次运行时清理。确认后按当前账本方式同步，商户名可作为私密备注。请核对金额、日期及分类，避免重复记账。',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PendingPage extends ConsumerStatefulWidget {
  const PendingPage({super.key});
  @override
  ConsumerState<PendingPage> createState() => _PendingPageState();
}

class _PendingPageState extends ConsumerState<PendingPage> {
  final _busy = <String>{};
  Future<void> _act(Capture c, Future<void> Function() action) async {
    if (_busy.contains(c.id)) return;
    setState(() => _busy.add(c.id));
    await runGuarded(context, action);
    if (mounted) setState(() => _busy.remove(c.id));
  }

  @override
  Widget build(BuildContext context) {
    final drafts = ref.watch(capturesProvider).value ?? const <Capture>[];
    final entries = ref.watch(entriesProvider).value;
    final goals = ref.watch(goalsProvider).value;
    final me = ref.watch(currentUserIdProvider);
    final reservations = ref.watch(reservationsProvider);
    final requests = ref.watch(pendingReimbursementsProvider);
    final repo = ref.watch(repositoryProvider);
    return Scaffold(
      appBar: AppBar(title: Text('待确认账目（${drafts.length}）')),
      body: drafts.isEmpty
          ? const EmptyHint(icon: Icons.done_all_rounded, text: '没有待确认的消费')
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: drafts.length,
              itemBuilder: (context, i) {
                final c = drafts[i];
                final warnings = <String>[
                  if (drafts.any((d) => d.id != c.id && c.closeTo(d))) '待确认中有相近的同金额消费',
                  for (final e in c.possibleEntries(entries ?? []))
                    '${e.owner == me ? "我" : "TA"}当天已记同金额的「${e.category}」',
                  if (reservations.any((e) => e.owner == me && e.amount == c.amount)) '可能是已预扣的大件',
                  if (requests.any((r) => r.owner == me && r.amount == c.amount && r.occurredOn == c.day))
                    '有同金额的报销申请待审批',
                  if (goalFor(
                        goals ?? [],
                        Month.of(c.time),
                      )?.fixedExpenses.any((f) => f.appliesTo(Month.of(c.time)) && f.amount == c.amount) ??
                      false)
                    '可能是已预留的固定支出',
                ];
                final check = warnings.isNotEmpty || c.category.isEmpty;
                final busy = _busy.contains(c.id);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text(c.label)),
                            Text(yuan(c.amount), style: Theme.of(context).textTheme.titleLarge),
                          ],
                        ),
                        if (c.merchant.isNotEmpty) Text(c.merchant, maxLines: 2, overflow: TextOverflow.ellipsis),
                        Text(
                          '${friendlyDate(c.day)} ${two(c.time.hour)}:${two(c.time.minute)} · ${c.category.isEmpty ? "请选择分类" : "建议分类  ${c.category}"}',
                        ),
                        for (final warning in warnings.toSet())
                          Text(warning, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: busy ? null : () => _act(c, () => repo.s.captures.ignore(c)),
                                child: const Text('忽略'),
                              ),
                              if (!check)
                                TextButton(
                                  onPressed: busy ? null : () => showEntryEditor(context, capture: c),
                                  child: const Text('编辑'),
                                ),
                              FilledButton(
                                onPressed: busy || entries == null || goals == null
                                    ? null
                                    : () => check
                                          ? showEntryEditor(context, capture: c)
                                          : _act(c, () async {
                                              await repo.saveEntry(
                                                type: typeExpense,
                                                amount: c.amount,
                                                category: c.category,
                                                occurredOn: c.day,
                                                note: c.merchant,
                                                capture: c,
                                              );
                                            }),
                                style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
                                child: Text(check ? '查看并确认' : '确认'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
