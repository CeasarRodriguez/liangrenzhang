import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../providers.dart';
import '../widgets.dart';

class ReceiptField extends ConsumerStatefulWidget {
  const ReceiptField({super.key, required this.receipt, required this.onChanged});
  final String receipt;
  final ValueChanged<String> onChanged;

  @override
  ConsumerState<ReceiptField> createState() => _ReceiptFieldState();
}

class _ReceiptFieldState extends ConsumerState<ReceiptField> {
  bool _busy = false;

  Future<void> _pick() async {
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    await runGuarded(context, () async {
      final image = await ref.read(servicesProvider).native.pickReceipt();
      if (image == null || !mounted) return;
      if (!Reimbursement.validReceipt(image)) throw StateError('请裁剪截图后再试');
      widget.onChanged(image);
    }, inSheet: true);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final empty = widget.receipt.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!empty) ReceiptPreview(widget.receipt),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _pick,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(
                  _busy
                      ? '正在读取…'
                      : empty
                      ? '选择消费截图'
                      : '换一张截图',
                ),
              ),
            ),
            if (!empty)
              IconButton(
                tooltip: '移除截图',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: _busy ? null : () => widget.onChanged(''),
              ),
          ],
        ),
        Text('只选这一笔的截图，记得遮住账号、余额等隐私。', style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class ReceiptPreview extends StatefulWidget {
  const ReceiptPreview(this.receipt, {super.key});
  final String receipt;

  @override
  State<ReceiptPreview> createState() => _ReceiptPreviewState();
}

class _ReceiptPreviewState extends State<ReceiptPreview> {
  late MemoryImage _image = MemoryImage(base64Decode(widget.receipt));

  @override
  void didUpdateWidget(ReceiptPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.receipt != oldWidget.receipt) {
      _image.evict();
      _image = MemoryImage(base64Decode(widget.receipt));
    }
  }

  @override
  void dispose() {
    _image.evict();
    super.dispose();
  }

  void _zoom() {
    final image = _image;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, leading: const CloseButton()),
          body: SafeArea(
            child: InteractiveViewer(
              maxScale: 8,
              child: Center(
                child: Image(image: image, fit: BoxFit.contain, semanticLabel: '消费截图'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _zoom,
        child: Column(
          children: [
            Image(
              image: _image,
              height: 192,
              fit: BoxFit.contain,
              semanticLabel: '消费截图',
              errorBuilder: (_, _, _) => const Text('截图加载失败'),
            ),
            const Padding(
              padding: EdgeInsets.all(8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [Icon(Icons.zoom_in_rounded, size: 18), SizedBox(width: 4), Text('点开查看大图')],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
