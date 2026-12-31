// 分类维护工具（定制）：
//   1. 清理无归属分类 —— 扫出 ledgerId 为空、或指向已不存在账本的分类，两段式删除。
//   2. 账本内分类归属修正 —— 扫出本账本里 category_id 指向别的账本分类的账目，
//      按同名同收支批量改回本账本分类。
//
// 两个工具都是「先预览、再确认」，都不碰任何正常挂在账本上的分类。
// 文案直接写中文，与同菜单里既有的「多选删除分类」「清空当前账本分类」保持一致
// （避免为几个字符串再跑一轮 l10n 生成，本机也没有 Flutter SDK）。
import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../data/db.dart' as db;
import '../../../../providers.dart';
import '../../../../services/billing/post_processor.dart';
import '../../../../services/system/logger_service.dart';

const _tag = 'CategoryMaintenance';

String _kindLabel(String kind) => kind == 'income' ? '收入' : '支出';

// ===========================================================================
// 工具一：清理无归属分类
// ===========================================================================

/// 一次清理计划：能删的、因仍被账目引用而要跳过的、按名字聚合的预览分组。
class _OrphanPlan {
  _OrphanPlan({
    required this.deletable,
    required this.keptInUse,
    required this.bucket,
  });

  final List<db.Category> deletable;
  final List<db.Category> keptInUse;

  /// 「支出 · 餐饮」→ 条数，只用于预览展示。
  final List<({String label, int count})> bucket;

  int get levelOne => deletable.where((c) => c.level <= 1).length;
  int get levelTwo => deletable.length - levelOne;
}

Future<_OrphanPlan> _buildOrphanPlan(WidgetRef ref) async {
  final repo = ref.read(repositoryProvider);
  final database = ref.read(databaseProvider);
  final all = await repo.getAllCategories();
  final ledgerRows = await database.select(database.ledgers).get();
  final ledgerIds = <int>{for (final row in ledgerRows) row.id};
  final counts = await repo.getAllCategoryTransactionCounts();
  final transfer = await repo.getTransferCategory();

  final deletable = <db.Category>[];
  final keptInUse = <db.Category>[];
  for (final category in all) {
    // 转账分类的 ledgerId 天生为 null，绝不能当垃圾清掉。
    if (category.id == transfer.id) continue;
    final ledgerId = category.ledgerId;
    final owned = ledgerId != null && ledgerIds.contains(ledgerId);
    if (owned) continue;
    // 被账目直接引用的留着：deleteCategoriesByIds 只删分类行，不会清交易的
    // category_id，删了会留悬空外键。
    if ((counts[category.id] ?? 0) > 0) {
      keptInUse.add(category);
    } else {
      deletable.add(category);
    }
  }

  // deleteCategoriesByIds 会把 parentId 命中的子分类一起删掉，所以只要某个
  // 待删分类还有「被账目引用的子分类」，父级也必须保留，否则会连带删掉它。
  deletable.removeWhere(
      (parent) => keptInUse.any((child) => child.parentId == parent.id));

  final counter = <String, int>{};
  for (final category in deletable) {
    final label = '${_kindLabel(category.kind)} · ${category.name}';
    counter[label] = (counter[label] ?? 0) + 1;
  }
  final bucket = counter.entries
      .map((entry) => (label: entry.key, count: entry.value))
      .toList()
    ..sort((a, b) => b.count.compareTo(a.count));

  return _OrphanPlan(
    deletable: deletable,
    keptInUse: keptInUse,
    bucket: bucket,
  );
}

/// 打开「清理无归属分类」。
Future<void> showOrphanCategoryCleanupSheet(
  BuildContext context,
  WidgetRef ref,
) async {
  final plan = await _buildOrphanPlan(ref);
  if (!context.mounted) return;
  if (plan.deletable.isEmpty) {
    showBeeToast(context, '没有可清理的无归属分类', tone: BeeTone.success);
    return;
  }
  final removed = await showBeeSheet<int>(
    context,
    title: '清理无归属分类',
    child: _OrphanCleanupSheet(plan: plan),
  );
  if (removed == null || removed == 0 || !context.mounted) return;
  showBeeToast(context, '已清理 $removed 条无归属分类', tone: BeeTone.success);
}

class _OrphanCleanupSheet extends ConsumerStatefulWidget {
  const _OrphanCleanupSheet({required this.plan});

  final _OrphanPlan plan;

  @override
  ConsumerState<_OrphanCleanupSheet> createState() =>
      _OrphanCleanupSheetState();
}

class _OrphanCleanupSheetState extends ConsumerState<_OrphanCleanupSheet> {
  bool _busy = false;

  Future<void> _apply() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ids = widget.plan.deletable.map((c) => c.id).toList();
      await ref.read(repositoryProvider).deleteCategoriesByIds(ids);
      final ledgerId = ref.read(currentLedgerIdProvider);
      if (ledgerId > 0) {
        // 分类是 user-scoped 变更，但仍要挂在当前账本的批次上推出去。
        await PostProcessor.sync(ref, ledgerId: ledgerId);
      }
      ref.invalidate(categoriesProvider);
      ref.invalidate(categoriesWithCountProvider);
      logger.info(_tag,
          '清理无归属分类 删除=${ids.length} 跳过被引用=${widget.plan.keptInUse.length}');
      if (mounted) Navigator.of(context).pop(ids.length);
    } catch (error, stack) {
      logger.error(_tag, '清理无归属分类失败', error, stack);
      if (!mounted) return;
      setState(() => _busy = false);
      showBeeToast(context, '$error', tone: BeeTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final hint = Theme.of(context).hintColor;
    final shown = plan.bucket.take(40).toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .66,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '将删除 ${plan.deletable.length} 条无归属分类'
                '（一级 ${plan.levelOne} 条 / 二级 ${plan.levelTwo} 条）。'
                '只删没有账目引用、也不属于任何现存账本的分类，'
                '当前账本的分类一条都不会动。',
                style: TextStyle(fontSize: 12, color: hint),
              ),
              if (plan.keptInUse.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '另有 ${plan.keptInUse.length} 条仍被账目引用，已跳过。',
                  style: TextStyle(fontSize: 12, color: hint),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: shown.length,
            itemBuilder: (context, index) {
              final item = shown[index];
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  Expanded(
                    child: Text(item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13)),
                  ),
                  Text('×${item.count}',
                      style: TextStyle(fontSize: 12, color: hint)),
                ]),
              );
            },
          ),
        ),
        if (plan.bucket.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('还有 ${plan.bucket.length - shown.length} 组未显示',
                style: TextStyle(fontSize: 12, color: hint)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: SizedBox(
            width: double.infinity,
            child: BeeButton(
              label: '确认清理 ${plan.deletable.length} 条',
              kind: BeeButtonKind.danger,
              loading: _busy,
              onPressed: _apply,
            ),
          ),
        ),
      ]),
    );
  }
}

// ===========================================================================
// 工具二：账本内分类归属修正
// ===========================================================================

/// 一组「错归属」：本账本里有 N 笔账的 category_id 指向 [wrong] 这个外来分类，
/// [target] 是本账本里同名同收支的分类（没有则为 null，只能手动处理）。
class _RebindGroup {
  const _RebindGroup({
    required this.wrong,
    required this.target,
    required this.txIds,
  });

  final db.Category wrong;
  final db.Category? target;
  final List<int> txIds;
}

class _RebindPlan {
  _RebindPlan({
    required this.groups,
    required this.danglingCount,
    required this.ledgerName,
  });

  final List<_RebindGroup> groups;

  /// 交易引用的分类 id 在分类表里根本不存在的笔数（无法自动判断名字）。
  final int danglingCount;
  final String ledgerName;

  int get fixableTxCount =>
      groups.where((g) => g.target != null).fold(0, (s, g) => s + g.txIds.length);

  int get unresolvedTxCount => groups
          .where((g) => g.target == null)
          .fold(0, (s, g) => s + g.txIds.length) +
      danglingCount;
}

Future<_RebindPlan> _buildRebindPlan(WidgetRef ref, int ledgerId) async {
  final repo = ref.read(repositoryProvider);
  final all = await repo.getAllCategories();
  final byId = <int, db.Category>{for (final c in all) c.id: c};

  // 本账本分类索引：kind + name → 分类。同名多个只取第一个（与图标对齐工具同口径）。
  final localIndex = <String, db.Category>{};
  for (final category in all) {
    if (category.ledgerId != ledgerId) continue;
    localIndex.putIfAbsent(
        '${category.kind}|${category.name}', () => category);
  }

  final transactions = await repo.getTransactionsByLedger(ledgerId);
  final grouped = <int, List<int>>{};
  var dangling = 0;
  for (final tx in transactions) {
    final categoryId = tx.categoryId;
    if (categoryId == null) continue;
    final category = byId[categoryId];
    if (category == null) {
      dangling++;
      continue;
    }
    if (category.ledgerId == ledgerId) continue; // 归属正确
    // ledgerId 为 null 的是内部虚拟分类（转账等），不属于「跨账本错归属」。
    if (category.ledgerId == null) continue;
    grouped.putIfAbsent(categoryId, () => <int>[]).add(tx.id);
  }

  final groups = <_RebindGroup>[];
  grouped.forEach((wrongId, txIds) {
    final wrong = byId[wrongId];
    if (wrong == null) return;
    groups.add(_RebindGroup(
      wrong: wrong,
      target: localIndex['${wrong.kind}|${wrong.name}'],
      txIds: txIds,
    ));
  });
  groups.sort((a, b) => b.txIds.length.compareTo(a.txIds.length));

  final ledger = await repo.getLedgerById(ledgerId);
  return _RebindPlan(
    groups: groups,
    danglingCount: dangling,
    ledgerName: ledger?.name ?? '当前账本',
  );
}

/// 打开「账本内分类归属修正」。
Future<void> showCategoryRebindSheet(
  BuildContext context,
  WidgetRef ref, {
  required int ledgerId,
}) async {
  final plan = await _buildRebindPlan(ref, ledgerId);
  if (!context.mounted) return;
  if (plan.groups.isEmpty && plan.danglingCount == 0) {
    showBeeToast(context, '当前账本没有归属错误的账目', tone: BeeTone.success);
    return;
  }
  final fixed = await showBeeSheet<int>(
    context,
    title: '账本内分类归属修正',
    child: _CategoryRebindSheet(plan: plan),
  );
  if (fixed == null || fixed == 0 || !context.mounted) return;
  showBeeToast(context, '已修正 $fixed 笔账目的分类归属', tone: BeeTone.success);
}

class _CategoryRebindSheet extends ConsumerStatefulWidget {
  const _CategoryRebindSheet({required this.plan});

  final _RebindPlan plan;

  @override
  ConsumerState<_CategoryRebindSheet> createState() =>
      _CategoryRebindSheetState();
}

class _CategoryRebindSheetState extends ConsumerState<_CategoryRebindSheet> {
  bool _busy = false;

  Future<void> _apply() async {
    if (_busy) return;
    setState(() => _busy = true);
    final repo = ref.read(repositoryProvider);
    var fixed = 0;
    try {
      for (final group in widget.plan.groups) {
        final target = group.target;
        if (target == null) continue;
        for (final txId in group.txIds) {
          // 只改本地 category_id：上传 payload 用的是分类 syncId，
          // 本地 int id 不进同步包，所以这一步不需要触发 sync。
          await repo.updateTransactionFields(
            id: txId,
            categoryId: target.id,
            writeCategory: true,
            categorySyncIdOverride: null,
          );
          fixed++;
        }
      }
      ref.invalidate(categoriesWithCountProvider);
      ref.read(statsRefreshProvider.notifier).state++;
      ref.read(syncGenerationProvider.notifier).state++;
      logger.info(_tag,
          '分类归属修正 账本=${widget.plan.ledgerName} 修正笔数=$fixed '
          '无法自动=${widget.plan.unresolvedTxCount}');
      if (mounted) Navigator.of(context).pop(fixed);
    } catch (error, stack) {
      logger.error(_tag, '分类归属修正失败', error, stack);
      if (!mounted) return;
      setState(() => _busy = false);
      showBeeToast(context, '$error', tone: BeeTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final hint = Theme.of(context).hintColor;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .66,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Text(
            '「${plan.ledgerName}」里有账目的分类指向了其他账本。'
            '按同名同收支批量改回本账本分类，金额、时间、账户、备注都不变。',
            style: TextStyle(fontSize: 12, color: hint),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: plan.groups.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final group = plan.groups[index];
              final target = group.target;
              return Row(children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_kindLabel(group.wrong.kind)} · ${group.wrong.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        target == null
                            ? '本账本没有同名分类，需手动处理'
                            : '→ ${target.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: target == null ? hint : null,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text('${group.txIds.length} 笔',
                    style: TextStyle(fontSize: 12, color: hint)),
              ]);
            },
          ),
        ),
        if (plan.unresolvedTxCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '其中 ${plan.unresolvedTxCount} 笔无法自动修正，会原样保留',
              style: TextStyle(fontSize: 12, color: hint),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: SizedBox(
            width: double.infinity,
            child: BeeButton(
              label: plan.fixableTxCount > 0
                  ? '修正 ${plan.fixableTxCount} 笔'
                  : '没有可自动修正的账目',
              loading: _busy,
              onPressed: plan.fixableTxCount > 0 ? _apply : null,
            ),
          ),
        ),
      ]),
    );
  }
}
