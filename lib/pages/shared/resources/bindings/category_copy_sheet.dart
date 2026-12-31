import 'dart:async';

import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../data/db.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../providers/database_providers.dart';
import '../../../../services/billing/post_processor.dart';
import '../../../../services/system/logger_service.dart';
import '../../../category/category_edit_page.dart';

const _tag = 'CategoryCopy';

/// 「把某个账本的分类整套复制过来」。
///
/// 空账本（v38 迁移后老分类全归了第一个账本）的唯一补救入口：选一个源账本，
/// 把它的一级 + 二级分类整棵树复制到 [targetLedgerId]，每个副本生成新 syncId
/// 并登记为 user-global change，随后交给同步引擎推到云端。
///
/// - 只复制分类，不动账目、不动预算；
/// - 目标账本已有同名同类型的分类会跳过，不产生重复项；
/// - 返回复制的条数；用户取消 / 没有可复制的源账本返回 null。
Future<int?> showCopyCategoriesSheet(
  BuildContext context,
  WidgetRef ref, {
  required int targetLedgerId,
}) async {
  final l = AppLocalizations.of(context);
  final repo = ref.read(repositoryProvider);
  final ledgers = await repo.getAllLedgers();
  final all = await repo.getAllCategories();

  final byLedger = <int, List<Category>>{};
  for (final category in all) {
    final id = category.ledgerId;
    if (id == null) continue;
    byLedger.putIfAbsent(id, () => []).add(category);
  }
  final sources = ledgers
      .where((ledger) =>
          ledger.id != targetLedgerId &&
          (byLedger[ledger.id]?.isNotEmpty ?? false))
      .toList();
  if (!context.mounted) return null;
  if (sources.isEmpty) {
    await showBeeDialog<void>(context,
        title: l.categoryCopyFromLedgerTitle,
        child: Text(l.categoryCopyFromLedgerNoSource),
        actions: [
          BeeButton(
              label: l.commonOk, onPressed: () => Navigator.pop(context))
        ]);
    return null;
  }

  final source = await showBeeSheet<Ledger>(context,
      title: l.categoryCopyFromLedgerTitle,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .55,
        child: ListView(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(l.categoryCopyFromLedgerNote,
                style: Theme.of(context).textTheme.bodySmall),
          ),
          for (final ledger in sources)
            BeeMenuRow(
              title: ledger.name,
              subtitle: l.categoryCopyFromLedgerCount(
                  byLedger[ledger.id]!.length),
              divider: true,
              onTap: () => Navigator.pop(context, ledger),
            ),
        ]),
      ));
  if (source == null || !context.mounted) return null;

  final targetKeys = {
    for (final category in byLedger[targetLedgerId] ?? const <Category>[])
      '${category.kind}|${category.name}',
  };
  final ids = <int>[
    for (final category in byLedger[source.id]!)
      if (!targetKeys.contains('${category.kind}|${category.name}'))
        category.id,
  ];
  if (ids.isEmpty) return 0;

  try {
    final db = ref.read(databaseProvider);
    await db.transaction(() => repo.inheritCategoriesForLedger(
          targetLedgerId,
          ids,
        ));
    ref.invalidate(categoriesProvider);
    unawaited(PostProcessor.sync(ref, ledgerId: targetLedgerId));
    logger.info(_tag,
        '从账本 ${source.id} 复制 ${ids.length} 个分类 → 账本 $targetLedgerId');
    return ids.length;
  } catch (error, stack) {
    logger.error(_tag, '复制分类失败', error, stack);
    if (context.mounted) {
      await showBeeDialog<void>(context,
          title: l.categoryCopyFromLedgerTitle,
          child: Text('$error'),
          actions: [
            BeeButton(
                label: l.commonOk, onPressed: () => Navigator.pop(context))
          ]);
    }
    return null;
  }
}

/// 空账本卡片上的一行入口：新建分类 + 从其他账本复制。
///
/// 记账页和周期账单分类选择器共用同一套样式，避免两处空态长得不一样。
class CategoryEmptyActions extends ConsumerWidget {
  const CategoryEmptyActions({
    super.key,
    required this.ledgerId,
    required this.kind,
    required this.onChanged,
  });

  final int ledgerId;
  final String kind;

  /// 复制 / 新建完成后通知调用方刷新自己的数据源。
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      children: [
        TextButton.icon(
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => CategoryEditPage(kind: kind, ledgerId: ledgerId)));
            onChanged();
          },
          icon: const Icon(Icons.add),
          label: Text(l.categoryNew),
        ),
        TextButton.icon(
          onPressed: () async {
            final copied =
                await showCopyCategoriesSheet(context, ref, targetLedgerId: ledgerId);
            if (copied != null && copied > 0 && context.mounted) {
              showBeeToast(context, l.categoryCopyFromLedgerDone(copied),
                  tone: BeeTone.success);
            }
            if (copied != null) onChanged();
          },
          icon: const BeeLineIcon('Copy', size: 18),
          label: Text(l.categoryCopyFromLedger),
        ),
      ],
    );
  }
}
