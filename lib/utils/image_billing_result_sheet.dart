import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../pages/ai/chat/widgets/bill_card_widget.dart';
import '../providers.dart';
import '../services/ai/bookkeeping_result.dart';
import '../services/billing/post_processor.dart';
import '../services/system/logger_service.dart';
import 'transaction_edit_utils.dart';

/// 图片识别「一次记了多笔」的结果卡。
///
/// 以前只弹一个 toast（`已记账 支出 ¥X × N`），用户看不到具体记了哪几笔，
/// 想核对只能去明细里翻。这里把 `BookkeepingResult.savedBills`（备注/金额/
/// 分类/时间）逐条列出来，点任意一条进详情，底部还能一把撤销。
///
/// 只在 `savedCount >= 2` 时调用（单笔的 toast 已经够用，不该多一步操作）。
Future<void> showImageBillingResultSheet(
  BuildContext context, {
  required BookkeepingResult result,
  required int ledgerId,
  VoidCallback? onViewAll,
}) {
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
        result: result, ledgerId: ledgerId, onViewAll: onViewAll),
  );
}

class _ImageBillingResultSheet extends ConsumerStatefulWidget {
  const _ImageBillingResultSheet(
      {required this.result, required this.ledgerId, this.onViewAll});

  final BookkeepingResult result;
  final int ledgerId;

  /// 「在明细里查看」：由调用方负责跳搜索页（它才知道怎么取「图片记账」标签 id）。
  final VoidCallback? onViewAll;

  @override
  ConsumerState<_ImageBillingResultSheet> createState() =>
      _ImageBillingResultSheetState();
}

class _ImageBillingResultSheetState
    extends ConsumerState<_ImageBillingResultSheet> {
  late final Set<int> _undone = <int>{};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // 诊断用：以后用户说"没看到结果卡"，先看这行有没有打出来，能区分
    // 「没走到」和「弹了但被划掉」。
    logger.info('ImageBilling',
        '结果卡弹出: 成功=${widget.result.savedCount} 失败=${widget.result.failedCount}');
  }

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

  /// 就地编辑某一笔。
  ///
  /// 不能只传 `editingTransactionId`：编辑器拿不到金额/备注/分类/账户，会按
  /// 「新建」渲染成空白页（4.32 的线上表现）。这里走标准入口
  /// [TransactionEditUtils.editTransaction]，它会把交易的完整字段带过去。
  Future<void> _edit(int txId) async {
    final repo = ref.read(repositoryProvider);
    final tx = await repo.getTransactionById(txId);
    if (!mounted) return;
    if (tx == null) {
      showBeeToast(context, AppLocalizations.of(context).commonError,
          tone: BeeTone.warning);
      return;
    }
    await TransactionEditUtils.editTransaction(context, ref, tx, null);
    // 编辑可能改了金额/分类，卡上的快照已过期 —— 返回后直接关掉卡片。
    if (mounted) Navigator.of(context).pop();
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
                          : () => _undoIds([txId]),
                      // 就在这里改分类/金额：卡片上「编辑」直接进交易编辑页，
                      // 省得再去明细里翻（用户记忆里的"在结果卡里确认分类"就是
                      // 这个动作）。
                      onEdit: (txId == null || undone)
                          ? null
                          : () => _edit(txId));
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
        ]),
        if (widget.onViewAll != null)
          Padding(
              padding: const EdgeInsets.only(top: 4),
              child: TextButton(
                  onPressed: () {
                    final go = widget.onViewAll!;
                    Navigator.of(context).pop();
                    go();
                  },
                  child: Text(l.imageBillingViewAll,
                      style: const TextStyle(fontSize: 13))))
      ]),
    );
  }
}
