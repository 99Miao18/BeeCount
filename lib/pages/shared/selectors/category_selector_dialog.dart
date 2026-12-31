import 'dart:math' as math;
import 'package:beecount_business_ui/beecount_business_ui.dart';
import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db.dart';
import '../../../data/repositories/local/local_repository.dart';
import '../../../l10n/app_localizations.dart';
import 'bindings/category_selector.dart';
import '../resources/bindings/category_icon_badge.dart';
import '../../../providers.dart';
import '../../../providers/shared_ledger_providers.dart';
import '../../../services/system/logger_service.dart';
import '../../../utils/category_utils.dart';
import '../../../utils/shared_ledger_picker_filter.dart';

/// 分类过滤器回调类型
/// 返回 true 表示该分类可选，返回 false 表示不可选（置灰）
typedef CategoryFilterCallback = Future<bool> Function(Category category);

/// 显示分类选择器
///
/// [type] 分类类型：'income'、'expense' 或 'all'
/// [currentCategoryId] 当前选中的分类ID（用于高亮显示）
/// [includeParentCategories] 是否包含有子分类的一级分类
/// [excludeNames] 排除的分类名称列表
/// [excludeIds] 排除的分类ID列表
/// [showTransactionCount] 是否显示交易笔数
/// [ledgerId] 如果要显示笔数，需要账本ID
/// [expandChildrenByDefault] 是否默认展开二级分类
/// [onlyTopLevel] 是否只显示一级分类（不显示二级分类）
/// [categoryFilter] 自定义过滤器，决定分类是否可选
/// [title] 自定义标题
/// [transactionCounts] 分类迁移传入的直属笔数，二级分类将笔数显示在名称后
Future<Category?> showCategorySelector(
  BuildContext context, {
  required String type,
  int? currentCategoryId,
  bool includeParentCategories = false,
  List<String>? excludeNames,
  List<int>? excludeIds,
  bool showTransactionCount = false,
  int? ledgerId,
  bool expandChildrenByDefault = false,
  bool onlyTopLevel = false,
  CategoryFilterCallback? categoryFilter,
  String? title,
  Map<int, int>? transactionCounts,
  String? defaultOptionLabel,
  Widget? defaultOptionIcon,
  bool isDefaultSelected = false,
  VoidCallback? onDefaultSelected,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showDialog<Category>(
    context: context,
    builder: (context) => CategorySelectorDialog(
      type: type,
      currentCategoryId: currentCategoryId,
      includeParentCategories: includeParentCategories,
      excludeNames: excludeNames,
      excludeIds: excludeIds,
      showTransactionCount: showTransactionCount,
      ledgerId: ledgerId,
      expandChildrenByDefault: expandChildrenByDefault,
      onlyTopLevel: onlyTopLevel,
      categoryFilter: categoryFilter,
      title: title,
      transactionCounts: transactionCounts,
      defaultOptionLabel: defaultOptionLabel,
      defaultOptionIcon: defaultOptionIcon,
      isDefaultSelected: isDefaultSelected,
      onDefaultSelected: onDefaultSelected,
    ),
  );
}

class CategorySelectorDialog extends ConsumerStatefulWidget {
  final String type;
  final int? currentCategoryId;
  final bool includeParentCategories;
  final List<String>? excludeNames;
  final List<int>? excludeIds;
  final bool showTransactionCount;
  final int? ledgerId;
  final bool expandChildrenByDefault;
  final bool onlyTopLevel;
  final CategoryFilterCallback? categoryFilter;
  final String? title;
  final Map<int, int>? transactionCounts;
  final String? defaultOptionLabel;
  final Widget? defaultOptionIcon;
  final bool isDefaultSelected;
  final VoidCallback? onDefaultSelected;

  const CategorySelectorDialog({
    super.key,
    required this.type,
    this.currentCategoryId,
    this.includeParentCategories = false,
    this.excludeNames,
    this.excludeIds,
    this.showTransactionCount = false,
    this.ledgerId,
    this.expandChildrenByDefault = false,
    this.onlyTopLevel = false,
    this.categoryFilter,
    this.title,
    this.transactionCounts,
    this.defaultOptionLabel,
    this.defaultOptionIcon,
    this.isDefaultSelected = false,
    this.onDefaultSelected,
  });

  @override
  ConsumerState<CategorySelectorDialog> createState() =>
      _CategorySelectorDialogState();
}

class _CategorySelectorDialogState
    extends ConsumerState<CategorySelectorDialog> {
  late Future<CategorySelectorData> _future;
  late Object _loadedSignature;

  /// 'all' 视图的搜索词（支出/收入分区网格）。
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Object _signature() => (
        ref.read(repositoryProvider),
        ref.read(sharedResourceRefreshProvider),
        ref.read(syncGenerationProvider),
        _effectiveLedgerId,
      );

  /// 实际用于过滤的账本 id。
  ///
  /// 现场（4.34）：明细筛选点「分类筛选」列出的是**所有账本**的分类
  /// （投资/旅游/家庭全铺在一起，家庭账本 9 条支出却显示 19 条）。上游传下来的
  /// `ledgerId` 很可能为空/0，`filterCategoriesForLedger` 拿到空上下文就直接
  /// 返回全量。这里自己兜底：传了就用，没传（或 0）就取当前账本。
  int? get _effectiveLedgerId {
    final passed = widget.ledgerId;
    if (passed != null && passed > 0) return passed;
    final current = ref.read(currentLedgerIdProvider);
    return current > 0 ? current : null;
  }

  Future<CategorySelectorData> _load() async {
    final ledgerId = _effectiveLedgerId;
    final repo = ref.read(repositoryProvider);
    var data = await loadCategorySelectorData(repo,
        ledgerId: ledgerId,
        onlyTopLevel: widget.onlyTopLevel,
        showTransactionCount: widget.showTransactionCount,
        categoryFilter: widget.categoryFilter);
    var narrowedNote = '';
    // Editor + 共享账本：与记账页同一个口径 —— 只保留「本账本用过的分类」。
    //
    // 为什么必须收敛：Editor 的分类镜像来自服务端 /shared-resources，是**按
    // owner 而非按账本**返回的全部账本并集，`filterCategoriesForLedger` 只能按
    // ledgerSyncId 过滤镜像行，挡不住「同一 owner 的其它账本分类」。现场：
    // YO 打开筛选看到投资/旅游/家庭的分类全混在一起。
    if (widget.type == 'all' && repo is LocalRepository && ledgerId != null) {
      final scope = await repo.db.loadLedgerPickerContext(ledgerId);
      if (scope != null && scope.isEditorInShared) {
        final used = await repo.db.usedCategorySyncIdsForLedger(ledgerId);
        if (used.isNotEmpty) {
          final byId = {for (final c in data.categories) c.id: c};
          final keep = <int>{};
          for (final category in data.categories) {
            final syncId = category.syncId;
            if (syncId == null || !used.contains(syncId)) continue;
            keep.add(category.id);
            // 二级要连带保留祖先链，否则父级被滤掉后没法展开。
            var parentId = category.parentId;
            var guard = 0;
            while (parentId != null &&
                byId.containsKey(parentId) &&
                guard++ < 8) {
              keep.add(parentId);
              parentId = byId[parentId]?.parentId;
            }
          }
          final narrowed =
              data.categories.where((c) => keep.contains(c.id)).toList();
          if (narrowed.isNotEmpty) {
            data = CategorySelectorData(narrowed, data.counts, data.eligible);
          }
          narrowedNote = ' 收敛后=${data.categories.length}';
        }
      }
    }
    // 诊断：再出现"分类乱"时先看这行是「没按账本过滤」还是「数据本身脏」。
    logger.info('CategoryFilter', '分类选择数据',
        '账本=${ledgerId ?? '全部'} 传入=${widget.ledgerId} 条数=${data.categories.length}$narrowedNote');
    return data;
  }

  @override
  void initState() {
    super.initState();
    _loadedSignature = _signature();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant CategorySelectorDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ledgerId != widget.ledgerId ||
        oldWidget.onlyTopLevel != widget.onlyTopLevel ||
        oldWidget.showTransactionCount != widget.showTransactionCount ||
        oldWidget.categoryFilter != widget.categoryFilter) {
      _future = _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(repositoryProvider);
    ref.watch(sharedResourceRefreshProvider);
    ref.watch(syncGenerationProvider);
    final signature = _signature();
    if (signature != _loadedSignature) {
      _loadedSignature = signature;
      _future = _load();
    }
    final l = AppLocalizations.of(context);
    final availableHeight = MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom -
        MediaQuery.viewPaddingOf(context).vertical;
    return BeeDialog(
      title: Text(widget.title ??
          (widget.type == 'all'
              ? l.searchCategoryFilter
              : widget.type == 'income'
                  ? l.categoryIncome
                  : l.categoryExpense)),
      content: SizedBox(
        width: double.maxFinite,
        height: math.min(440, availableHeight * .62),
        child: FutureBuilder<CategorySelectorData>(
          key: ValueKey((
            ref.read(repositoryProvider),
            widget.ledgerId,
            widget.onlyTopLevel,
            widget.showTransactionCount,
            widget.categoryFilter,
          )),
          future: _future,
          builder: (context, snapshot) {
            if (!snapshot.hasData &&
                snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                  child: BeeStatus(
                label: l.v4RecordingCategoriesFailed,
                tone: BeeTone.error,
                action: BeeButton(
                    label: l.v4RecordingRetry,
                    onPressed: () => setState(() {
                          _future = _load();
                        })),
              ));
            }
            final data = snapshot.requireData;
            final records = data.categories
                .where((c) =>
                    (widget.type == 'all' || c.kind == widget.type) &&
                    !(widget.excludeNames?.contains(c.name) ?? false) &&
                    !(widget.excludeIds?.contains(c.id) ?? false))
                .toList();
            // 「收支都要选」的场景（明细筛选）改用分区网格：支出在上、收入
            // 在下，一级分类四列平铺。原来的树形展开把收支混在一列里，二级
            // 分类和一级交错、还要逐层展开，用户反馈"比较混乱"。
            if (widget.type == 'all') {
              return _AllKindsCategoryBody(
                data: data,
                records: records,
                selectedId: widget.currentCategoryId,
                includeParentCategories: widget.includeParentCategories,
                searchController: _searchController,
                query: _query,
                onQueryChanged: (value) => setState(() => _query = value),
                onPicked: (category) => Navigator.pop(context, category),
              );
            }
            final parents = records.where((c) => c.parentId == null).toList();
            final counts = widget.transactionCounts ?? data.counts;
            BeeCategoryChoice choice(Category category, {bool parent = false}) {
              final children = parent
                  ? records.where((c) => c.parentId == category.id).toList()
                  : <Category>[];
              final count = counts[category.id] ?? 0;
              final details = [
                if (widget.type == 'all')
                  category.kind == 'income'
                      ? l.categoryIncome
                      : l.categoryExpense,
                if (count > 0) l.tagTransactionCount(count),
              ];
              final detail = details.isEmpty ? null : details.join(' · ');
              final inlineCount = !parent &&
                  widget.type != 'all' &&
                  widget.transactionCounts != null;
              return BeeCategoryChoice(
                id: '${category.id}',
                label: CategoryUtils.getDisplayName(category.name, context),
                icon: CategoryIconBadge(category: category, extent: 24),
                enabled: (data.eligible[category.id] ?? true) &&
                    (!parent ||
                        children.isEmpty ||
                        widget.includeParentCategories),
                detail: inlineCount ? null : detail,
                inlineDetail: inlineCount ? detail : null,
                children: children.map((c) => choice(c)).toList(),
              );
            }

            const defaultOptionId = '__default__';
            final items = <BeeCategoryChoice>[
              if (widget.defaultOptionLabel != null)
                BeeCategoryChoice(
                  id: defaultOptionId,
                  label: widget.defaultOptionLabel!,
                  icon: widget.defaultOptionIcon ??
                      const BeeLineIcon('Scale', size: 18),
                  enabled: true,
                ),
              ...parents.map((c) => choice(c, parent: true)),
            ];

            return BeeCategoryPicker(
              key: ValueKey((
                widget.type,
                widget.ledgerId,
                widget.onlyTopLevel,
                widget.includeParentCategories,
                widget.defaultOptionLabel,
                Object.hashAll(widget.excludeNames ?? []),
                Object.hashAll(widget.excludeIds ?? [])
              )),
              items: items,
              selected: widget.defaultOptionLabel != null &&
                      widget.isDefaultSelected
                  ? defaultOptionId
                  : widget.currentCategoryId?.toString(),
              immediate: true,
              expandAllChildren: widget.expandChildrenByDefault,
              searchLabel: l.searchCategoryHint,
              emptyLabel: l.categoryEmpty,
              confirmLabel: l.commonConfirm,
              cancelLabel: l.commonCancel,
              useParentLabelBuilder: l.categoryPickerUseParent,
              onCancel: () => Navigator.pop(context),
              onConfirm: (id) {
                if (id == defaultOptionId) {
                  widget.onDefaultSelected?.call();
                  Navigator.pop(context);
                  return;
                }
                Navigator.pop(
                    context, records.firstWhere((c) => '${c.id}' == id));
              },
            );
          },
        ),
      ),
    );
  }
}

/// 「支出 + 收入」两分区的分类网格（明细筛选等收支都要选的场景专用）。
///
/// 布局照搬记账页：一级分类四列平铺，带二级的分类点开弹二级网格（点即选中
/// 返回），不再用树形逐层展开 —— 原来是收支混在一列里、二级和一级交错缩进，
/// 用户反馈"比较混乱"。
class _AllKindsCategoryBody extends StatelessWidget {
  const _AllKindsCategoryBody({
    required this.data,
    required this.records,
    required this.selectedId,
    required this.includeParentCategories,
    required this.searchController,
    required this.query,
    required this.onQueryChanged,
    required this.onPicked,
  });

  final CategorySelectorData data;
  final List<Category> records;
  final int? selectedId;

  /// 一级分类本身是否可选（筛选场景为 true：可以按「餐饮」整块过滤）。
  final bool includeParentCategories;
  final TextEditingController searchController;
  final String query;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<Category> onPicked;

  List<Category> _childrenOf(Category parent) =>
      records.where((c) => c.parentId == parent.id).toList();

  bool _enabled(Category category) => data.eligible[category.id] ?? true;

  BeeCategoryChoice _choice(BuildContext context, Category category) =>
      BeeCategoryChoice(
        id: '${category.id}',
        label: CategoryUtils.getDisplayName(category.name, context),
        icon: CategoryIconBadge(category: category, extent: 20),
        enabled: _enabled(category),
      );

  /// 点一级分类：有二级就弹二级网格（第一个格子是一级本身，便于整块过滤），
  /// 没有二级直接选中返回。
  Future<void> _pick(BuildContext context, Category parent) async {
    final children = _childrenOf(parent);
    if (children.isEmpty) {
      onPicked(parent);
      return;
    }
    final picked = await showBeeSheet<Category>(
      context,
      title: CategoryUtils.getDisplayName(parent.name, context),
      child: Builder(
          builder: (sheetContext) => SizedBox(
                height: MediaQuery.sizeOf(sheetContext).height * .55,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: RecordingSubcategoryGrid(
                    items: [
                      if (includeParentCategories && _enabled(parent))
                        _choice(sheetContext, parent),
                      for (final child in children) _choice(sheetContext, child),
                    ],
                    selected: selectedId?.toString(),
                    onSelected: (id) {
                      final category = '${parent.id}' == id
                          ? parent
                          : children.firstWhere((c) => '${c.id}' == id);
                      Navigator.pop(sheetContext, category);
                    },
                  ),
                ),
              )),
    );
    if (picked != null) onPicked(picked);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final q = query.trim().toLowerCase();
    bool hit(Category category) =>
        q.isEmpty ||
        CategoryUtils.getDisplayName(category.name, context)
            .toLowerCase()
            .contains(q);

    // 一级判定用 level 而不是 parentId == null：共享账本镜像里 parent_sync_id
    // 可能缺失，那会让二级分类 parentId 为空、被当成一级铺进分区。
    final parents = records.where((c) => c.level == 1).toList();
    // 搜索时父分类自身命中，或有命中子分类，都保留（后者要能点进去选）。
    final visible = parents
        .where((p) => hit(p) || _childrenOf(p).any(hit))
        .toList();

    Widget section(String kind, String label) {
      final items = visible.where((p) => p.kind == kind).toList();
      if (items.isEmpty) return const SizedBox.shrink();
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 6, 2, 8),
          child: Text(label,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
        RecordingSubcategoryGrid(
          items: [for (final p in items) _choice(context, p)],
          selected: selectedId?.toString(),
          onSelected: (id) =>
              _pick(context, items.firstWhere((p) => '${p.id}' == id)),
        ),
        const SizedBox(height: 12),
      ]);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        BeeSearchField(
            hint: l.searchCategoryHint,
            controller: searchController,
            onChanged: onQueryChanged),
        const SizedBox(height: 8),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(l.categoryEmpty,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 13, color: Theme.of(context).hintColor)),
          )
        else ...[
          section('expense', l.categoryExpense),
          section('income', l.categoryIncome),
        ],
      ]),
    );
  }
}
