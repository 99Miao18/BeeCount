import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../pages/ai/chat/widgets/bill_card_widget.dart';
import '../providers.dart';
import '../services/ai/bookkeeping_result.dart';
import '../services/billing/post_processor.dart';

/// 图片识别「一次记了多笔」的结果卡。
///
/// 以前只弹一个 toast（`已记账 支出 ¥X × N`），用户看不到具体记了哪几笔，
/// 想核对只能去明细里翻。这里把 `BookkeepingResult.savedBills`（备注/金额/
/// 分类/时间）逐条列出来，点任意一条进详情，底部还能一把撤销。
///
/// 只在 `savedCount >= 2` 时调用（单笔的 toast 已经够用，不该多一步操作）。
Future<void> showImageBillingResultSheet(
  BuildContext context,
  WidgetRef ref, {
  required BookkeepingResult result,
  required int ledgerId,
}) {
  final l = AppLocalizations.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: BeeCardTheme.of(context).overlay,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(25))),
    constraints:
        BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
    builder: (_) => _ImageBillingResultSheet(
        result: result, ledgerId: ledgerId, title: l.imageBillingResultTitle),
  );
}

class _ImageBillingResultSheet extends ConsumerStatefulWidget {
  const _ImageBillingResultSheet(
      {required this.result, required this.ledgerId, required this.title});

  final BookkeepingResult result;
  final int ledgerId;
  final String title;

  @override
  ConsumerState<_ImageBillingResultSheet> createState() =>
      _ImageBillingResultSheetState();
}

class _ImageBillingResultSheetState
    extends ConsumerState<_ImageBillingResultSheet> {
  late final Set<int> _undone = <int>{};
  bool _busy = false;

  List<int> get _alive => [
        for (final id in widget.result.transactionIds)
          if (!_undone.contains(id)) id
      ];

  Future<void> _undoIds(Iterable<int> ids) async {
    if (_busy || ids.isEmpty) return;
    setState(() => _busy = true);
    final repo = ref.read(repositoryProvider);
    final failed = <int>[];
    for (final id in ids) {
      try {
        await repo.deleteTransactionToTrash(id);
        _undone.add(id);
      } catch (_) {
        failed.add(id);
      }
    }
    await PostProcessor.run(ref,
        ledgerId: widget.ledgerId, tags: true, attachments: true);
    if (!mounted) return;
    setState(() => _busy = false);
    final l = AppLocalizations.of(context);
    if (failed.isEmpty) {
      showBeeToast(context, l.billCardUndone, tone: BeeTone.success);
    } else {
      showBeeToast(context, l.aiChatUndoFailed, tone: BeeTone.warning);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final bills = widget.result.savedBills;
    final ids = widget.result.transactionIds;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
                color: Theme.of(context).dividerColor,
                borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: Text(l.imageBillingResultTitle(bills.length),
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600))),
          if (widget.result.failedCount > 0)
            Text('${widget.result.failedCount} × ${l.commonError}',
                style: TextStyle(
                    fontSize: 12, color: Theme.of(context).colorScheme.error))
        ]),
        const SizedBox(height: 2),
        Align(
            alignment: Alignment.centerLeft,
            child: Text(l.imageBillingResultHint,
                style:
                    TextStyle(fontSize: 11, color: Theme.of(context).hintColor))),
        const SizedBox(height: 10),
        Flexible(
            child: ListView.separated(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: bills.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final txId = i < ids.length ? ids[i] : null;
                  final undone = txId != null && _undone.contains(txId);
                  return BillCardWidget(
                      compact: true,
                      billInfo: bills[i],
                      transactionId: txId,
                      expectedLedgerId: widget.ledgerId,
                      isUndone: undone,
                      onUndo: (txId == null || undone || _busy)
                          ? null
                          : () => _undoIds([txId]));
                })),
        const SizedBox(height: 12),
        Row(children: [
          if (_alive.isNotEmpty)
            Expanded(
                child: BeeButton(
                    label: l.imageBillingUndoAll,
                    kind: BeeButtonKind.secondary,
                    onPressed: _busy ? null : () => _undoIds(_alive))),
          if (_alive.isNotEmpty) const SizedBox(width: 10),
          Expanded(
              child: BeeButton(
                  label: l.imageBillingResultDone,
                  onPressed: () => Navigator.of(context).pop())),
        ])
      ]),
    );
  }
}
