import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:beecount_business_ui/beecount_business_ui.dart';
import 'package:beecount_ui/beecount_ui.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../data/db.dart';
import '../../../../data/repositories/local/local_repository.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../category/category_edit_page.dart';
import '../../../category/category_manage_page.dart';
import '../../../../providers.dart';
import '../../../../providers/shared_ledger_providers.dart';
import '../../../../utils/category_utils.dart';
import '../../../../utils/shared_ledger_picker_filter.dart';
import '../../../shared/resources/bindings/category_icon_badge.dart';
import '../../../shared/resources/bindings/category_copy_sheet.dart';

/// 定制：共享账本 Editor 记账时是否「显示全部分类」。
///
/// 默认 false —— 只列本账本用过的分类。原因是服务端 `/shared-resources` 按
/// owner 返回分类、并不按账本过滤，镜像拉下来是 owner 全部账本的并集，直接全量
/// 展开很容易在本账本里记进别的账本的分类。
final recordingShowAllEditorCategoriesProvider =
    StateProvider<bool>((ref) => false);

/// 定制：当前账本「能否收敛」——Editor + 共享账本 + 至少记过一笔。
/// 只用于决定记账页要不要给出「显示全部分类 / 只看本账本用过的」入口。
final recordingCategoryNarrowingAvailableProvider = FutureProvider.autoDispose
    .family<bool, ({int ledgerId, String kind})>((ref, query) async {
  final repo = ref.watch(repositoryProvider);
  if (repo is! LocalRepository) return false;
  final scope = await repo.db.loadLedgerPickerContext(query.ledgerId);
  if (scope == null || !scope.isEditorInShared) return false;
  final used = await repo.db
      .usedCategorySyncIdsForLedger(query.ledgerId, kind: query.kind);
  return used.isNotEmpty;
});

final recordingCategoriesProvider = FutureProvider.family<List<Category>,
    ({int ledgerId, String kind})>((ref, query) async {
  ref.watch(categoryListRefreshProvider);
  ref.watch(sharedResourceRefreshProvider);
  ref.watch(syncGenerationProvider);
  final showAll = ref.watch(recordingShowAllEditorCategoriesProvider);
  final repo = ref.watch(repositoryProvider);
  final all = (await repo.getAllCategories())
      .where((category) => category.kind == query.kind)
      .toList();
  if (repo is! LocalRepository) return all;
  final scope = await repo.db.loadLedgerPickerContext(query.ledgerId);
  final visible = await repo.db.filterCategoriesForLedger(all, scope,
      kind: query.kind, topLevelOnly: false);
  // 定制：Editor + 共享账本默认收敛到「本账本用过的分类」。
  if (scope == null || !scope.isEditorInShared || showAll) return visible;
  final used = await repo.db
      .usedCategorySyncIdsForLedger(query.ledgerId, kind: query.kind);
  if (used.isEmpty) return visible; // 还没记过账：退回全量，否则记不了第一笔
  final byId = {for (final category in visible) category.id: category};
  final keep = <int>{};
  for (final category in visible) {
    if (category.syncId == null || !used.contains(category.syncId)) continue;
    keep.add(category.id);
    // 二级分类要连带保留祖先链，否则父级被过滤掉后没法展开。
    var parentId = category.parentId;
    var guard = 0;
    while (parentId != null && byId.containsKey(parentId) && guard++ < 8) {
      keep.add(parentId);
      parentId = byId[parentId]?.parentId;
    }
  }
  final narrowed = visible.where((c) => keep.contains(c.id)).toList();
  return narrowed.isEmpty ? visible : narrowed;
});

/// 记账页分类区的「上次选择 + 常用」统计（定制）。
///
/// 直接聚合 [Transactions]：不改表结构、不需要迁移，历史账目自动生效。
/// 共享账本 Editor 记的账 `category_id` 为 null（走 syncId override），
/// 所以同时按 `category_sync_id_override` 归组；UI 侧再用 syncId 映射回
/// synthetic 分类。
class RecordingCategoryUsageRow {
  const RecordingCategoryUsageRow({
    this.categoryId,
    this.categorySyncId,
    required this.total,
    required this.recent,
    required this.lastTxId,
  });

  /// 本地分类 id（单人账本 / Owner）。
  final int? categoryId;

  /// 共享账本 Editor 记账时用的分类 syncId。
  final String? categorySyncId;

  /// 累计使用次数。
  final int total;

  /// 近期（[recentWindow] 内）使用次数，用于让新习惯慢慢盖过老账。
  final int recent;

  /// 最近一次使用的交易 id：用它而不是 `happened_at` 判断「上次」，
  /// 因为补记往日账单时 `happened_at` 会早于实际记录顺序。
  final int lastTxId;

  static const recentWindow = Duration(days: 180);
}

final recordingCategoryUsageProvider = FutureProvider.autoDispose
    .family<List<RecordingCategoryUsageRow>, ({int ledgerId, String kind})>(
        (ref, query) async {
  ref.watch(syncGenerationProvider);
  ref.watch(sharedResourceRefreshProvider);
  final repo = ref.watch(repositoryProvider);
  if (repo is! LocalRepository) return const [];
  final since = DateTime.now().subtract(RecordingCategoryUsageRow.recentWindow);
  final rows = await repo.db.customSelect(
    '''
    SELECT
      t.category_id AS category_id,
      t.category_sync_id_override AS category_sync_id,
      COUNT(*) AS total_uses,
      SUM(CASE WHEN t.happened_at >= ? THEN 1 ELSE 0 END) AS recent_uses,
      MAX(t.id) AS last_tx_id
    FROM transactions t
    WHERE t.ledger_id = ? AND t.type = ?
      AND (
        t.category_id IS NOT NULL
        OR (t.category_sync_id_override IS NOT NULL
            AND t.category_sync_id_override <> '')
      )
    GROUP BY t.category_id, t.category_sync_id_override
    ''',
    variables: [
      Variable.withDateTime(since),
      Variable.withInt(query.ledgerId),
      Variable.withString(query.kind),
    ],
    readsFrom: {repo.db.transactions},
  ).get();
  return [
    for (final row in rows)
      RecordingCategoryUsageRow(
        categoryId: (row.data['category_id'] as num?)?.toInt(),
        categorySyncId: row.data['category_sync_id'] as String?,
        total: (row.data['total_uses'] as num?)?.toInt() ?? 0,
        recent: (row.data['recent_uses'] as num?)?.toInt() ?? 0,
        lastTxId: (row.data['last_tx_id'] as num?)?.toInt() ?? 0,
      ),
  ];
});

/// 记账页「最近用过的分类」的存储键。按「账本 + 收/支」分开，
/// 与账户记忆（recordingAccountMemoryKey）同一套命名。
String recordingCategoryRecentKey(int ledgerId, String kind) =>
    'recording_category_recent.$ledgerId.$kind';

/// 解码上次写入的最近分类列表。坏数据一律当空，不让首屏崩。
List<Map<String, dynamic>> decodeRecentCategories(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return [
      for (final entry in list)
        if (entry is Map) entry.cast<String, dynamic>()
    ];
  } catch (_) {
    return const [];
  }
}

/// 保存时把这次用的分类提到记忆列表最前（去重，最多 8 个）。
///
/// 共享账本的分类是临时 id（<0），跨会话不可靠，所以同时记下 syncId，
/// 读回来时先用 id、再按 syncId 映射。
Future<void> rememberRecentCategory(
    int ledgerId, String kind, Category category) async {
  final prefs = await SharedPreferences.getInstance();
  final key = recordingCategoryRecentKey(ledgerId, kind);
  final existing = decodeRecentCategories(prefs.getString(key));
  final syncId = category.syncId;
  final entry = <String, dynamic>{
    'id': category.id,
    if (syncId != null && syncId.isNotEmpty) 'sync': syncId,
  };
  bool same(Map<String, dynamic> other) {
    final otherSync = other['sync'];
    if (syncId != null &&
        syncId.isNotEmpty &&
        otherSync is String &&
        otherSync == syncId) {
      return true;
    }
    return other['id'] == category.id;
  }

  final next = <Map<String, dynamic>>[
    entry,
    for (final other in existing)
      if (!same(other)) other,
  ];
  await prefs.setString(
      key, jsonEncode(next.take(8).toList(growable: false)));
}

/// 最近用过的分类（prefs 顺序 = 最近一次在最前）。空列表表示还没记过账。
final recordingRecentCategoriesProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, ({int ledgerId, String kind})>(
        (ref, query) async {
  final prefs = await SharedPreferences.getInstance();
  return decodeRecentCategories(
      prefs.getString(recordingCategoryRecentKey(query.ledgerId, query.kind)));
});

/// Compact presentation when the viewport cannot accommodate a full grid tile.
class RecordingMoreCategoriesButton extends StatelessWidget {
  const RecordingMoreCategoriesButton({super.key, required this.onPressed});

  final VoidCallback onPressed;
  static const height = 44.0;

  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context).v4RecordingMoreCategories;
    return SizedBox(
      width: 80,
      height: height,
      child: Tooltip(
        message: label,
        child: InkWell(
          key: const ValueKey('recording-more-categories'),
          onTap: onPressed,
          borderRadius: BorderRadius.circular(12),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: BeeCardTheme.of(context).soft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Center(child: BeeLineIcon('Grid2x2', size: 16)),
              ),
              const SizedBox(width: 4),
              Text(label, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ),
      ),
    );
  }
}

/// App binding: shared-ledger filtering and image resolution stay outside the UI package.
class RecordingCategorySection extends ConsumerStatefulWidget {
  const RecordingCategorySection(
      {super.key,
      required this.ledgerId,
      required this.kind,
      required this.selectedId,
      required this.onSelected,
      this.preferredColumns = 4,
      this.moreInDetails,
      this.showAll = false});
  final int ledgerId;
  final String kind;
  final int? selectedId;
  final ValueChanged<Category> onSelected;
  final int preferredColumns;
  final ValueNotifier<VoidCallback?>? moreInDetails;
  final bool showAll;

  @override
  ConsumerState<RecordingCategorySection> createState() =>
      _RecordingCategorySectionState();
}

class _RecordingCategorySectionState
    extends ConsumerState<RecordingCategorySection> {
  bool _fallbackPending = false;
  VoidCallback? _detailsAction;

  /// 刚点中、还没保存的分类。
  ///
  /// 需求：选了新分类要**立刻**排到第一格，不能等保存后 prefs 落盘。这里只
  /// 影响排序，不写 prefs——点了但最后没保存，不该算「用过」。
  Category? _pendingCategory;

  @override
  void didUpdateWidget(covariant RecordingCategorySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ledgerId != widget.ledgerId ||
        oldWidget.kind != widget.kind) {
      _pendingCategory = null;
    }
  }

  void _placeMoreInDetails(bool show) {
    final target = widget.moreInDetails;
    if (target == null) return;
    _detailsAction = show ? _more : null;
    if (_fallbackPending || target.value == _detailsAction) return;
    // LayoutBuilder runs during layout. Update the sibling after this frame.
    _fallbackPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fallbackPending = false;
      if (mounted && widget.moreInDetails == target) {
        target.value = _detailsAction;
      }
    });
  }

  Future<void> _manage({bool create = false}) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => create
            ? CategoryEditPage(kind: widget.kind, ledgerId: widget.ledgerId)
            : CategoryManagePage(
                initialTabIndex: widget.kind == 'expense' ? 0 : 1)));
    if (mounted) {
      ref.invalidate(recordingCategoriesProvider(
          (ledgerId: widget.ledgerId, kind: widget.kind)));
    }
  }

  Future<void> _more() async {
    final l10n = AppLocalizations.of(context);
    final query = (ledgerId: widget.ledgerId, kind: widget.kind);
    final result = await showBeeSheet<Category>(
      context,
      title: l10n.v4RecordingMoreCategories,
      child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .65,
          child: Consumer(
              builder: (sheetContext, ref, _) => ref
                  .watch(recordingCategoriesProvider(query))
                  .when(
                      skipLoadingOnReload: true,
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (_, __) => BeeStatus(
                          label: l10n.v4RecordingCategoriesFailed,
                          tone: BeeTone.error,
                          action: BeeButton(
                              label: l10n.v4RecordingRetry,
                              onPressed: () => ref.invalidate(
                                  recordingCategoriesProvider(query)))),
                      data: (all) {
                        // 定制：Editor 在共享账本下有历史记录时，给出
                        // 「显示全部分类 / 只看本账本用过的」切换。
                        final narrowAvailable = ref
                                .watch(recordingCategoryNarrowingAvailableProvider(
                                    query))
                                .valueOrNull ??
                            false;
                        final showAllNow =
                            ref.watch(recordingShowAllEditorCategoriesProvider);
                        BeeCategoryChoice choice(Category category,
                                {bool withChildren = false}) =>
                            BeeCategoryChoice(
                                id: '${category.id}',
                                label: CategoryUtils.getDisplayName(
                                    category.name, context),
                                icon: CategoryIconBadge(
                                    category: category, extent: 24),
                                enabled: true,
                                children: withChildren
                                    ? all
                                        .where((c) => c.parentId == category.id)
                                        .map((c) => choice(c))
                                        .toList()
                                    : const []);
                        return Column(children: [
                          Expanded(
                              child: BeeCategoryPicker(
                                  items: all
                                      .where((c) => c.level == 1)
                                      .map((c) => choice(c, withChildren: true))
                                      .toList(),
                                  selected: widget.selectedId?.toString(),
                                  immediate: true,
                                  textScale: 1.25,
                                  useParentLabelBuilder:
                                      l10n.categoryPickerUseParent,
                                  searchLabel: l10n.searchCategoryHint,
                                  emptyLabel: l10n.categoryEmpty,
                                  confirmLabel: l10n.commonConfirm,
                                  cancelLabel: l10n.commonCancel,
                                  onConfirm: (id) => Navigator.pop(sheetContext,
                                      all.firstWhere((c) => '${c.id}' == id)),
                                  onCancel: () => Navigator.pop(sheetContext))),
                          if (narrowAvailable)
                            TextButton.icon(
                                onPressed: () {
                                  ref
                                      .read(
                                          recordingShowAllEditorCategoriesProvider
                                              .notifier)
                                      .state = !showAllNow;
                                },
                                icon: const BeeLineIcon('ListFilter', size: 18),
                                label: Text(showAllNow
                                    ? '只看本账本用过的分类'
                                    : '显示全部分类')),
                          TextButton.icon(
                              onPressed: _manage,
                              icon: const BeeLineIcon('SlidersHorizontal',
                                  size: 18),
                              label: Text(l10n.mineCategoryManagement)),
                        ]);
                      }))),
    );
    if (result != null && mounted) {
      setState(() => _pendingCategory = result);
      widget.onSelected(result);
    }
  }

  /// 点有二级的父分类 → 弹出该父分类下的二级列表（含「父分类本身」）；
  /// 点中任一项立即回传并关闭，不需要再点「确认」。
  ///
  /// 上游 #716 起一级分类可直接记账：弹层第一格就是父分类本身（标「未细分」），
  /// 下面才是二级；不再强制必须落到二级。选父分类时写真实父 id，统计仍按
  /// 一级汇总并在分类详情里可单独看「仅一级直属」。
  Future<void> _openChildren(Category parent, List<Category> children) async {
    final l10n = AppLocalizations.of(context);
    // 与「更多分类」弹层保持同一高度：二级只有两三项时不再缩成一条矮抽屉。
    final height = MediaQuery.sizeOf(context).height * .65;
    final picked = await showBeeSheet<Category>(
      context,
      title: CategoryUtils.getDisplayName(parent.name, context),
      child: Builder(builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        final parentSelected = widget.selectedId == parent.id;
        final parentName = CategoryUtils.getDisplayName(parent.name, context);
        return SizedBox(
          height: height,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 一级分类单独占一整行（直接记到一级）。
                  Material(
                    color: parentSelected
                        ? BeeCardTheme.of(sheetContext).surface
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => Navigator.of(sheetContext).pop(parent),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 11),
                        child: Row(children: [
                          CategoryIconBadge(
                            category: parent,
                            extent: 32,
                            color: scheme.onSurface,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(parentName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 15,
                                          fontWeight:
                                              parentSelected
                                                  ? FontWeight.w600
                                                  : FontWeight.w500,
                                          color: scheme.onSurface)),
                                  const SizedBox(height: 2),
                                  Text(l10n.analyticsCategoryUnspecified,
                                      style: TextStyle(
                                          fontSize: 12,
                                          color: Theme.of(sheetContext).hintColor)),
                                ]),
                          ),
                          if (parentSelected)
                            Icon(Icons.check_circle,
                                size: 20, color: scheme.primary),
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // 二级分类另起一行，两列排列。
                  RecordingSubcategoryGrid(
                    columns: 2,
                    textScale: 1.35,
                    items: children
                        .map((category) => BeeCategoryChoice(
                              id: category.id.toString(),
                              label: CategoryUtils.getDisplayName(
                                  category.name, context),
                              enabled: true,
                              icon: CategoryIconBadge(
                                category: category,
                                extent: 20,
                                color: scheme.onSurface,
                              ),
                            ))
                        .toList(),
                    selected: widget.selectedId?.toString(),
                    onSelected: (id) {
                      Navigator.of(sheetContext).pop(children
                          .firstWhere((c) => c.id.toString() == id));
                    },
                  ),
                ]),
          ),
        );
      }),
    );
    if (picked != null && mounted) {
      setState(() => _pendingCategory = picked);
      widget.onSelected(picked);
    }
  }

  /// 第一格（上次用过的分类）的小圆点：让「这一格不是普通一级分类」看得出来。
  Widget _lastUsedMarker(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: scheme.primary,
        shape: BoxShape.circle,
        border: Border.all(color: scheme.surface, width: 1.5),
      ),
    );
  }

  /// 定制：前 3 格放「最近用过的分类」，其余按使用频次排序。
  ///
  /// 返回 `(last: 最近一次用的, recent: 前 3 格, ranked: 排好序的全部)`。
  /// - [recentRefs] 是 `rememberRecentCategory` 写下的列表（最近一次在最前），
  ///   它随保存立刻更新，所以「刚记的这笔」不用等 SQL 聚合就能排到第一格；
  /// - 老用户 / prefs 为空时，用历史账目的 `MAX(t.id)` 补齐到 3 个，升级后
  ///   首屏仍是他们熟悉的顺序，不会突然掉回默认分类；
  /// - 频次取「近 [RecordingCategoryUsageRow.recentWindow] 次数 → 累计次数」，
  ///   父分类按自身 + 子分类合计，这样常记「餐饮/午餐」也会把「餐饮」顶上来。
  ({Category? last, List<Category> recent, List<Category> ranked}) _rankCategories(
    List<Category> parents,
    List<Category> all,
    List<RecordingCategoryUsageRow> usage,
    List<Map<String, dynamic>> recentRefs, {
    Category? pinned,
  }) {
    const recentSlots = 3;
    final byId = {for (final c in all) c.id: c};
    final bySyncId = <String, Category>{};
    for (final category in all) {
      final syncId = category.syncId;
      if (syncId != null && syncId.isNotEmpty) bySyncId[syncId] = category;
    }
    final parentIds = {for (final p in parents) p.id};

    // 二级分类的父级已不存在时不进候选：点开也回不到它。
    bool usable(Category category) =>
        category.level == 1 || parentIds.contains(category.parentId);

    final stats = <int, _CategoryUsage>{};
    for (final row in usage) {
      final id = row.categoryId;
      final syncId = row.categorySyncId;
      final category = id != null
          ? byId[id]
          : (syncId == null || syncId.isEmpty ? null : bySyncId[syncId]);
      if (category == null) continue; // 分类已被删除，忽略这条历史
      final stat = stats.putIfAbsent(category.id, () => _CategoryUsage());
      stat.total += row.total;
      stat.recent += row.recent;
      if (row.lastTxId > stat.lastTxId) stat.lastTxId = row.lastTxId;
    }

    // 1. prefs 里的最近使用顺序（保存即写，实时性最好）
    final recent = <Category>[];
    void addRecent(Category? category) {
      if (category == null || !usable(category)) return;
      if (recent.length >= recentSlots) return;
      if (recent.any((c) => c.id == category.id)) return;
      recent.add(category);
    }

    for (final ref in recentRefs) {
      final id = ref['id'];
      final sync = ref['sync'];
      addRecent((id is int ? byId[id] : null) ??
          (sync is String && sync.isNotEmpty ? bySyncId[sync] : null));
      if (recent.length >= recentSlots) break;
    }

    // 2. 不足 3 个：用历史账目里「最近写入」的几个补齐
    if (recent.length < recentSlots) {
      final byRecency = stats.entries
          .map((entry) => (byId[entry.key], entry.value.lastTxId))
          .where((pair) => pair.$1 != null)
          .toList()
        ..sort((a, b) => b.$2.compareTo(a.$2));
      for (final pair in byRecency) {
        if (recent.length >= recentSlots) break;
        addRecent(pair.$1);
      }
    }

    // 3. 其余父分类按频次排序（已在最近列表里的不重复）
    final recentIds = {for (final c in recent) c.id};
    final rest = parents.where((p) => !recentIds.contains(p.id)).toList();
    final childrenOf = <int, List<Category>>{};
    for (final category in all) {
      final parentId = category.parentId;
      if (parentId != null) {
        childrenOf.putIfAbsent(parentId, () => []).add(category);
      }
    }
    int aggregate(Category parent, int Function(_CategoryUsage) pick) {
      var value = pick(stats[parent.id] ?? _emptyUsage);
      for (final child in childrenOf[parent.id] ?? const <Category>[]) {
        value += pick(stats[child.id] ?? _emptyUsage);
      }
      return value;
    }

    final baseIndex = <int, int>{
      for (var i = 0; i < parents.length; i++) parents[i].id: i,
    };
    rest.sort((a, b) {
      final recentDelta =
          aggregate(b, (s) => s.recent) - aggregate(a, (s) => s.recent);
      if (recentDelta != 0) return recentDelta;
      final totalDelta =
          aggregate(b, (s) => s.total) - aggregate(a, (s) => s.total);
      if (totalDelta != 0) return totalDelta;
      return (baseIndex[a.id] ?? 0) - (baseIndex[b.id] ?? 0);
    });

    // 4. 刚点中但还没保存的分类：占第一格，其余顺延（第 3 个被挤出）。
    //    小圆点仍标在「真正上次用过」的那一格，避免让人误以为已经存过。
    final lastUsed = recent.firstOrNull;
    final pin = pinned != null && usable(pinned) ? pinned : null;
    if (pin != null) {
      recent.removeWhere((c) => c.id == pin.id);
      recent.insert(0, pin);
      if (recent.length > recentSlots) {
        recent.removeRange(recentSlots, recent.length);
      }
      // 已在「其余」里出现过的，去掉避免重复渲染同一格。
      rest.removeWhere((c) => c.id == pin.id);
    }

    return (
      last: lastUsed,
      recent: recent,
      ranked: <Category>[...recent, ...rest],
    );
  }

  /// 记账页分类区：固定「4 列 × 2 排」，第 8 格恒为「更多」。
  ///
  /// 定制（需求 1 + 2）：
  /// - 目标两排，方块尺寸沿用 [RecordingCategoryTile] 的原有高度，不缩放；
  /// - 高度连一排都放不下时（小屏 / 超大系统字号）退化成「一排 + 更多」；
  /// - 上游把二级分类内嵌成可滚动面板，展开时会把第二排挤掉，本定制改为
  ///   点父分类弹出二级弹层（[_openChildren]），分类区高度因此只归父分类用。
  Widget _categoryGrid(
    BuildContext context,
    BoxConstraints box,
    List<Category> all,
    List<Category> parents,
    bool narrow,
    List<RecordingCategoryUsageRow> usage,
    List<Map<String, dynamic>> recentRefs,
  ) {
    const denseColumns = 5;
    const horizontalPadding = 13.0;
    final l10n = AppLocalizations.of(context);
    final selected = all.where((c) => c.id == widget.selectedId).firstOrNull;
    final activeParent = selected?.parentId ?? selected?.id;
    final childrenByParent = <int, List<Category>>{};
    for (final category in all) {
      final parentId = category.parentId;
      if (parentId != null) {
        childrenByParent.putIfAbsent(parentId, () => []).add(category);
      }
    }
    // 一级格子代表整族（有子类被选中时高亮）；二级格子只认自己。
    bool tileSelected(Category category) => category.level == 1
        ? activeParent == category.id
        : widget.selectedId == category.id;
    // 定制：前 3 格 = 最近用过的分类，其余按使用频次排序（无历史即默认顺序）。
    final ranking = _rankCategories(parents, all, usage, recentRefs,
        pinned: _pendingCategory);
    final lastCategory = ranking.last;
    final rankSource = widget.showAll ? parents : ranking.ranked;
    String label(Category category) =>
        CategoryUtils.getDisplayName(category.name, context);
    final verticalPadding = narrow ? 2.0 : 6.0;
    final width = math.max(0.0, box.maxWidth - 2 * horizontalPadding);
    final useFiveColumns = widget.preferredColumns == denseColumns &&
        width >= denseColumns * kMinInteractiveDimension;
    final columns = useFiveColumns ? denseColumns : 4;
    final cellWidth = width / columns;
    final moreLabel =
        useFiveColumns ? l10n.commonMore : l10n.v4RecordingMoreCategories;
    final bound = !widget.showAll && box.hasBoundedHeight;
    final height = box.maxHeight - 2 * verticalPadding;
    var rowHeight = RecordingCategoryTile.heightFor(context, moreLabel,
        width: cellWidth, compact: narrow);
    for (final category in rankSource) {
      rowHeight = math.max(
        rowHeight,
        RecordingCategoryTile.heightFor(context, label(category),
            width: cellWidth,
            compact: narrow,
            selected: tileSelected(category)),
      );
    }
    rowHeight = rowHeight.ceilToDouble();

    // 连一排都放不下：把入口缩到明细行右侧。
    if (bound && height < rowHeight) {
      final inDetails = box.maxHeight < RecordingMoreCategoriesButton.height;
      _placeMoreInDetails(inDetails);
      return inDetails
          ? const SizedBox.shrink()
          : Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: Align(
                alignment: Alignment.bottomRight,
                child: RecordingMoreCategoriesButton(onPressed: _more),
              ),
            );
    }
    _placeMoreInDetails(false);

    // 目标两排；只够一排时退一排（不压缩键盘行高，避免影响点按）。
    const targetRows = 2;
    final rows = bound && height < rowHeight * targetRows ? 1 : targetRows;
    final slots = columns * rows;
    final capacity = widget.showAll ? parents.length : math.max(1, slots - 1);

    final visible = rankSource.take(capacity).toList();
    if (activeParent != null && !visible.any((c) => c.id == activeParent)) {
      final target =
          rankSource.where((c) => c.id == activeParent).firstOrNull;
      final index = visible.lastIndexWhere((c) => c.id != activeParent);
      if (target != null && index >= 0) visible[index] = target;
    }

    Widget tile(Category category) {
      final isSelected = tileSelected(category);
      final isLastUsed = lastCategory?.id == category.id;
      final children = childrenByParent[category.id] ?? const <Category>[];
      return RecordingCategoryTile(
        compact: narrow,
        key: ValueKey('recording-category-${category.id}'),
        label: label(category),
        selected: isSelected,
        hasChildren: children.isNotEmpty,
        marker: isLastUsed ? _lastUsedMarker(context) : null,
        icon: CategoryIconBadge(
          category: category,
          extent: 34,
          color: isSelected
              ? Theme.of(context).colorScheme.onPrimary
              : Theme.of(context).colorScheme.onSurface,
        ),
        onTap: () {
          if (children.isEmpty) {
            setState(() => _pendingCategory = category);
            widget.onSelected(category);
          } else {
            unawaited(_openChildren(category, children));
          }
        },
      );
    }

    final entries = <Widget>[...visible.map(tile)];
    if (!widget.showAll) {
      final moreTile = RecordingCategoryTile(
        compact: narrow,
        key: const ValueKey('recording-more-categories'),
        label: moreLabel,
        icon: const BeeLineIcon('Grid2x2', size: 24),
        onTap: _more,
      );
      entries.add(useFiveColumns
          ? Semantics(
              excludeSemantics: true,
              button: true,
              enabled: true,
              label: l10n.v4RecordingMoreCategories,
              onTap: _more,
              child: moreTile)
          : moreTile);
    }

    final gridRows = <Widget>[];
    for (var i = 0; i < entries.length; i += columns) {
      final row = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: List.generate(
          columns,
          (offset) => Expanded(
              child: i + offset < entries.length
                  ? entries[i + offset]
                  : const SizedBox.shrink()),
        ),
      );
      gridRows.add(SizedBox(height: rowHeight, child: row));
    }

    return BeeSurface(
      padding: EdgeInsets.symmetric(
          horizontal: horizontalPadding, vertical: verticalPadding),
      child: Column(
        // 定制：卡片按两排格子收口，由外层决定留白，避免整段大白块。
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...gridRows,
          if (widget.showAll)
            TextButton.icon(
              onPressed: _manage,
              icon: const Icon(Icons.tune, size: 18),
              label: Text(l10n.mineCategoryManagement),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final narrow = MediaQuery.sizeOf(context).width <= 340 &&
        MediaQuery.sizeOf(context).height -
                MediaQuery.viewPaddingOf(context).vertical <
            720;
    final query = (ledgerId: widget.ledgerId, kind: widget.kind);
    return ref.watch(recordingCategoriesProvider(query)).when(
      skipLoadingOnReload: true,
      loading: () {
        _placeMoreInDetails(false);
        return const BeeSurface(
            child: Center(child: CircularProgressIndicator()));
      },
      error: (_, __) {
        _placeMoreInDetails(false);
        return BeeSurface(
          child: SingleChildScrollView(
            child: Column(children: [
              Text(l10n.v4RecordingCategoriesFailed),
              TextButton(
                onPressed: () =>
                    ref.invalidate(recordingCategoriesProvider(query)),
                child: Text(l10n.v4RecordingRetry),
              ),
            ]),
          ),
        );
      },
      data: (all) {
        final parents = all.where((category) => category.level == 1).toList();
        if (parents.isEmpty) {
          _placeMoreInDetails(false);
          return BeeSurface(
            child: SingleChildScrollView(
              child: Column(children: [
                Text(l10n.categoryEmpty),
                // 空账本：新建分类 or 从别的账本整套复制（v38 迁移把老分类
                // 全归了第一个账本，其余账本需要一键补回来）。
                CategoryEmptyActions(
                  ledgerId: widget.ledgerId,
                  kind: widget.kind,
                  onChanged: () =>
                      ref.invalidate(recordingCategoriesProvider(query)),
                ),
              ]),
            ),
          );
        }
        // 用量统计只影响排序，取不到（首帧 / 云端仓库）就按默认顺序渲染，
        // 不阻塞分类区显示。
        final usage = widget.showAll
            ? const <RecordingCategoryUsageRow>[]
            : ref.watch(recordingCategoryUsageProvider(query)).valueOrNull ??
                const <RecordingCategoryUsageRow>[];
        // 最近用过的分类：prefs 读不到就退回 SQL 聚合，首屏不空。
        final recentRefs = widget.showAll
            ? const <Map<String, dynamic>>[]
            : ref.watch(recordingRecentCategoriesProvider(query)).valueOrNull ??
                const <Map<String, dynamic>>[];
        return LayoutBuilder(
          builder: (context, box) => _categoryGrid(
              context, box, all, parents, narrow, usage, recentRefs),
        );
      },
    );
  }
}

// 单个分类的累计用量（_rankCategories 内部用）。
class _CategoryUsage {
  int total = 0;
  int recent = 0;
  int lastTxId = -1;
}

/// 只读占位，避免在排序时往 map 里写空记录。
final _emptyUsage = _CategoryUsage();
