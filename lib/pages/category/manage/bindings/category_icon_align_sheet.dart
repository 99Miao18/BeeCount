import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../data/db.dart' as db;
import '../../../../l10n/app_localizations.dart';
import '../../../../providers.dart';
import '../../../../services/billing/post_processor.dart';
import '../../../../services/system/logger_service.dart';
import '../../../shared/resources/bindings/category_icon_badge.dart';

const _tag = 'CategoryIconAlign';

/// 一对「同名、同父级、不同收支」的分类。
///
/// 分类模型是「按 kind 分开存」的：支出里一个「微信基金」、收入里一个「微信基金」，
/// 是两条独立记录（连父分类也是两条），图标各存各的。所以改图标只改当前 tab 那一条，
/// 另一侧会一直停在旧图标上——这个工具就是把两侧对齐。
class _IconPair {
  const _IconPair({
    required this.label,
    required this.expense,
    required this.income,
  });

  /// 展示用标题：二级分类写成「微信 / 微信基金」。
  final String label;
  final db.Category expense;
  final db.Category income;
}

/// 图标的完整身份：只看 name 不够，自定义图标/社区图标也要比较。
String _iconSignature(db.Category category) => [
      category.iconType,
      category.icon ?? '',
      category.customIconPath ?? '',
      category.communityIconId ?? '',
    ].join('|');

/// 归类键：一级按名字，二级按「父名 + 名字」。
///
/// 不能按 parentId 归组——支出和收入两侧的父分类是两条不同记录，id 永远不相等。
String _pairKey(db.Category category, Map<int, db.Category> byId) {
  if (category.level <= 1) return '1|${category.name}';
  final parent = category.parentId == null ? null : byId[category.parentId];
  return '2|${parent?.name ?? ''}|${category.name}';
}

Future<List<_IconPair>> _loadMismatchedPairs(
    WidgetRef ref, int ledgerId) async {
  final all = await ref.read(repositoryProvider).getAllCategories();
  final owned = all.where((c) => c.ledgerId == ledgerId).toList();
  final byId = {for (final c in owned) c.id: c};
  final expense = <String, db.Category>{};
  final income = <String, db.Category>{};
  for (final category in owned) {
    final key = _pairKey(category, byId);
    (category.kind == 'expense' ? expense : income)
        .putIfAbsent(key, () => category);
  }
  final pairs = <_IconPair>[];
  for (final entry in expense.entries) {
    final other = income[entry.key];
    if (other == null) continue;
    if (_iconSignature(entry.value) == _iconSignature(other)) continue;
    final parent = entry.value.parentId == null
        ? null
        : byId[entry.value.parentId!];
    pairs.add(_IconPair(
      label: parent == null
          ? entry.value.name
          : '${parent.name} / ${entry.value.name}',
      expense: entry.value,
      income: other,
    ));
  }
  pairs.sort((a, b) => a.label.compareTo(b.label));
  return pairs;
}

/// 打开「收支图标对齐」。
///
/// [ledgerId] 必须是当前账本：分类严格归属账本，跨账本的同名分类不算「同一类」。
Future<void> showCategoryIconAlignSheet(
  BuildContext context,
  WidgetRef ref, {
  required int ledgerId,
}) async {
  final l = AppLocalizations.of(context);
  final pairs = await _loadMismatchedPairs(ref, ledgerId);
  if (!context.mounted) return;
  if (pairs.isEmpty) {
    showBeeToast(context, l.categoryIconAlignEmpty, tone: BeeTone.success);
    return;
  }
  final applied = await showBeeSheet<int>(
    context,
    title: l.categoryIconAlignAction,
    child: _CategoryIconAlignSheet(pairs: pairs, ledgerId: ledgerId),
  );
  if (applied == null || applied == 0 || !context.mounted) return;
  showBeeToast(context, l.categoryIconAlignDone(applied),
      tone: BeeTone.success);
}

class _CategoryIconAlignSheet extends ConsumerStatefulWidget {
  const _CategoryIconAlignSheet({required this.pairs, required this.ledgerId});

  final List<_IconPair> pairs;
  final int ledgerId;

  @override
  ConsumerState<_CategoryIconAlignSheet> createState() =>
      _CategoryIconAlignSheetState();
}

class _CategoryIconAlignSheetState
    extends ConsumerState<_CategoryIconAlignSheet> {
  /// 0 = 以支出为准（覆盖收入），1 = 以收入为准（覆盖支出）。
  int _source = 0;
  bool _busy = false;

  Future<void> _apply() async {
    if (_busy) return;
    setState(() => _busy = true);
    final repo = ref.read(repositoryProvider);
    var done = 0;
    try {
      for (final pair in widget.pairs) {
        final src = _source == 0 ? pair.expense : pair.income;
        final dst = _source == 0 ? pair.income : pair.expense;
        await repo.updateCategoryIcon(
          dst.id,
          iconType: src.iconType,
          icon: src.icon,
          customIconPath: src.customIconPath,
          communityIconId: src.communityIconId,
        );
        done++;
      }
      ref.invalidate(categoriesProvider);
      ref.invalidate(categoriesWithCountProvider);
      logger.info(_tag,
          '收支图标对齐完成 账本=${widget.ledgerId} 基准=${_source == 0 ? '支出' : '收入'} 组数=$done');
      // 分类是 user-scoped，但改动仍要挂在当前账本的同步批次上推出去。
      await PostProcessor.sync(ref, ledgerId: widget.ledgerId);
      if (mounted) Navigator.of(context).pop(done);
    } catch (error, stack) {
      logger.error(_tag, '收支图标对齐失败', error, stack);
      if (!mounted) return;
      setState(() => _busy = false);
      showBeeToast(context, '$error', tone: BeeTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .62,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
            l.categoryIconAlignHint,
            style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: BeeSegmented<int>(
            items: [
              BeeSegment(0, l.categoryIconAlignUseExpense),
              BeeSegment(1, l.categoryIconAlignUseIncome),
            ],
            value: _source,
            onChanged: (v) {
              if (_busy) return;
              setState(() => _source = v);
            },
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            itemCount: widget.pairs.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final pair = widget.pairs[index];
              return Row(children: [
                _Badge(
                  category: pair.expense,
                  label: l.categoryExpense,
                  dim: _source == 1,
                  onSurface: onSurface,
                ),
                Expanded(
                  child: Text(pair.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13)),
                ),
                _Badge(
                  category: pair.income,
                  label: l.categoryIncome,
                  dim: _source == 0,
                  onSurface: onSurface,
                ),
              ]);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: SizedBox(
            width: double.infinity,
            child: BeeButton(
              label: l.categoryIconAlignApply,
              loading: _busy,
              onPressed: _apply,
            ),
          ),
        ),
      ]),
    );
  }
}

/// 一格「图标 + 收支标签」，要被覆盖的一侧压暗，省得用户猜哪边会变。
class _Badge extends StatelessWidget {
  const _Badge({
    required this.category,
    required this.label,
    required this.dim,
    required this.onSurface,
  });

  final db.Category category;
  final String label;
  final bool dim;
  final Color onSurface;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: dim ? .35 : 1,
      child: SizedBox(
        width: 64,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CategoryIconBadge(category: category, extent: 28, color: onSurface),
          const SizedBox(height: 2),
          Text(label,
              style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
        ]),
      ),
    );
  }
}
