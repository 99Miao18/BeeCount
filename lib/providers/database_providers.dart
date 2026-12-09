import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/db.dart';
import '../data/repositories/local/local_repository.dart';
import '../data/repositories/base_repository.dart';
import '../cloud/sync/change_tracker.dart';
import '../services/project/project_tags.dart';
import '../services/system/logger_service.dart';
import '../utils/shared_ledger_picker_filter.dart';
import 'shared_ledger_providers.dart';
import 'sync_providers.dart';

// 数据库Provider
final databaseProvider = Provider<BeeDatabase>((ref) {
  final db = BeeDatabase();
  ref.onDispose(() => db.close());
  return db;
});

// 仓储Provider — 一律 LocalRepository(本地优先 + ChangeTracker 推 BeeCount Cloud)。
// 历史上还有过 CloudRepository(数据全存 Supabase),但 BeeCount Cloud 上线后
// 整条范式从「云优先」迁到「本地优先 + 推送」,Cloud* 仓库整组随之删掉。
final repositoryProvider = Provider<BaseRepository>((ref) {
  final db = ref.watch(databaseProvider);

  // 从 BeeCount Cloud 切到本地时继续记待传操作，重新启用 Cloud 后再推送。
  final trackChanges = ref.watch(activeCloudConfigProvider.select(
    (value) => value.valueOrNull?.tracksBeeCountChanges ?? false,
  ));
  final tracker = trackChanges ? ChangeTracker(db) : null;
  logger.info('RepositoryProvider',
      '✅ LocalRepository (changeTracker=${tracker != null})');
  final cloudStore = ref.watch(cloudServiceStoreProvider);
  return LocalRepository(
    db,
    changeTracker: tracker,
    cloudExecutesRecurring: cloudStore.usesCloudRecurringRules,
    recheckCloudExecutesRecurring: () =>
        cloudStore.usesCloudRecurringRules(allowNetworkProbe: false),
  );
});

// 记住当前账本：启动时加载，切换时持久化
final currentLedgerIdProvider = StateProvider<int>((ref) => 1);

// 获取当前账本的详细信息。
// StreamProvider:sync pull / 本地编辑改了 ledger 行(如 monthStartDay)会自动
// 重建 watcher,B 端改设置 A 端自动刷新,无需手动 invalidate。
final currentLedgerProvider = StreamProvider<Ledger?>((ref) {
  final ledgerId = ref.watch(currentLedgerIdProvider);
  final repo = ref.watch(repositoryProvider);
  return repo.watchLedger(ledgerId);
});

/// 当前账本的每月起始日(1-28);未加载完成时按 1(自然月)兜底。
final currentMonthStartDayProvider = Provider<int>((ref) {
  final ledger = ref.watch(currentLedgerProvider).valueOrNull;
  return (ledger?.monthStartDay ?? 1).clamp(1, 28);
});

// 获取指定账本的详细信息
final ledgerByIdProvider =
    FutureProvider.family<Ledger?, int>((ref, ledgerId) async {
  final repo = ref.watch(repositoryProvider);

  return await repo.getLedgerById(ledgerId);
});

/// 当前账本的项目隔离钥匙（账本 syncId 派生，跨设备一致）。
///
/// 项目名在库里存成 `◆<钥匙>|<项目名>`，两个账本因此可以有同名但互相独立的
/// 项目。放在这里而不是 project_providers，是为了让 tag_providers 也能用，
/// 避免两个 provider 文件互相 import。详见 `services/project/project_tags.dart`。
final currentProjectScopeProvider = FutureProvider<String>((ref) async {
  final ledgerId = ref.watch(currentLedgerIdProvider);
  // 账本 syncId 可能在首次同步前是 null，同步回来后要重算钥匙，
  // 所以跟着共享资源刷新信号一起重建，而不是读 ledgerByIdProvider 的缓存。
  ref.watch(sharedResourceRefreshProvider);
  final repo = ref.watch(repositoryProvider);
  final ledger = await repo.getLedgerById(ledgerId);
  return ProjectTags.scopeKey(
      ledgerSyncId: ledger?.syncId, ledgerId: ledgerId);
});

// 获取所有账本列表（Stream版本）
final ledgersStreamProvider = StreamProvider<List<Ledger>>((ref) {
  final repo = ref.watch(repositoryProvider);
  return repo.watchLedgers();
});

final _currentLedgerPersist = Provider<Future<void>>((ref) {
  // load on first read
  final restored = () async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt('current_ledger_id');
      if (saved == null) return;
      final repo = ref.read(repositoryProvider);
      // 自愈：`current_ledger_id` 存的是**本地自增 id**，换手机 / 重建库 / 删过
      // 账本之后这个 id 可能已经不存在了（真实故障：YO 那台停在 id=2，本地只剩
      // 3/4/5，于是明细全空、云同步页报「本地找不到 ledger=2」）。所以恢复时
      // 必须先校验，失效就回落到第一个账本并写回。
      final exists = (await repo.getLedgerById(saved)) != null;
      if (exists) {
        final st = ref.read(currentLedgerIdProvider);
        if (st != saved) {
          ref.read(currentLedgerIdProvider.notifier).state = saved;
        }
        return;
      }
      final all = await repo.getAllLedgers();
      if (all.isEmpty) return;
      final fallback = all.first.id;
      ref.read(currentLedgerIdProvider.notifier).state = fallback;
      await prefs.setInt('current_ledger_id', fallback);
    } catch (_) {}
  }();
  // persist on change
  ref.listen<int>(currentLedgerIdProvider, (prev, next) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('current_ledger_id', next);
    } catch (_) {}
  });
  // 运行期守护：账本列表变化（被别人删掉 / 全量拉取重建了 id）时，如果当前
  // 选中的账本没了，立刻切到第一个。没有这段，删除账本后原地停留会一路空数据。
  ref.listen<AsyncValue<List<Ledger>>>(ledgersStreamProvider, (prev, next) {
    final list = next.valueOrNull;
    if (list == null || list.isEmpty) return;
    final cur = ref.read(currentLedgerIdProvider);
    if (list.any((l) => l.id == cur)) return;
    ref.read(currentLedgerIdProvider.notifier).state = list.first.id;
  });
  return restored;
});

// 当账本切换时，顺便触发一次设置页状态刷新（确保"我的"页及时反映）
final _ledgerChangeListener = Provider<void>((ref) {
  // 激活持久化监听
  ref.read(_currentLedgerPersist);
  ref.listen<int>(currentLedgerIdProvider, (prev, next) {
    ref.read(syncStatusRefreshProvider.notifier).state++;
  });
});

// 确保监听器被激活
final appInitProvider = FutureProvider<void>((ref) async {
  // 读取以激活监听
  ref.read(_ledgerChangeListener);
  // The startup snapshot must use the persisted ledger, not the temporary
  // StateProvider default while SharedPreferences is still being restored.
  await ref.read(_currentLedgerPersist);
});

/// 分类列表刷新触发器（增删改、排序、导入、生成默认分类及云端下载后递增）
final categoryListRefreshProvider = StateProvider<int>((ref) => 0);

// 分类Provider
final categoriesProvider = FutureProvider<List<Category>>((ref) async {
  ref.watch(categoryListRefreshProvider);
  // 同步代数 bump 后重算，让 web 改分类能立即反映到 mobile。
  ref.watch(syncGenerationProvider);
  final ledgerId = ref.watch(currentLedgerIdProvider);
  final repo = ref.watch(repositoryProvider);
  final all = await repo.getAllCategories();
  // 定制 v38：分类严格绑定账本，只显示当前账本的分类。
  return all.where((c) => c.ledgerId == ledgerId).toList();
});

// 分类与交易笔数组合Provider（响应式版本）
// 使用 autoDispose 在离开管理页时及时释放 SQLite 交易计数流订阅；
// 管理页自身通过按 repo 弱引用的快照缓存保证二次进入零转圈。
final categoriesWithCountProvider = StreamProvider.autoDispose<
    List<({Category category, int transactionCount})>>((ref) {
  final ledgerId = ref.watch(currentLedgerIdProvider);
  final repo = ref.watch(repositoryProvider);
  // §7 决策 v25:Owner 资源不再 mirror 主表,管理页直接读主 Categories。
  // 定制 v38：再按账本归属过滤，只有当前账本的分类会出现在管理页。
  return repo.watchCategoriesWithCount().map(
        (rows) => rows
            .where((r) => r.category.ledgerId == ledgerId)
            .toList(),
      );
});

// 虚拟转账分类Provider（全局缓存，用于获取转账图标）
final transferCategoryProvider = FutureProvider<Category>((ref) async {
  final repo = ref.watch(repositoryProvider);
  return await repo.getTransferCategory();
});

// 重复交易Provider（按账本过滤）
// 注意：此 provider 已废弃，请使用 allRecurringTransactionsProvider 并在业务层过滤
final recurringTransactionsProvider =
    FutureProvider.family<List<RecurringTransaction>, int>(
        (ref, ledgerId) async {
  final repo = ref.watch(repositoryProvider);
  final all = await repo.watchRecurringTransactionsByLedger(ledgerId).first;
  return all;
});

// 所有重复交易Provider（不限账本）
final allRecurringTransactionsProvider =
    StreamProvider<List<RecurringTransaction>>((ref) {
  final repo = ref.watch(repositoryProvider);
  return repo.watchAllRecurringTransactions();
});

// 账户Provider（按账本过滤）
final accountsStreamProvider =
    StreamProvider.family<List<Account>, int>((ref, ledgerId) {
  final repo = ref.watch(repositoryProvider);
  return repo.watchAccountsForLedger(ledgerId);
});

// v1.15.0: 所有账户Provider（不限账本）
final allAccountsStreamProvider = StreamProvider<List<Account>>((ref) {
  final repo = ref.watch(repositoryProvider);
  logger.info('AllAccountsStream', '使用的 Repository 类型: ${repo.runtimeType}');
  final stream = repo.watchAllAccounts();
  return stream;
});

// §7 v25:tx 反查账户 — 综合考虑 accountId int + accountSyncIdOverride。
// Editor 在共享账本下记的 tx,accountId 是 null,override 是 Owner's syncId,
// 走 SharedLedgerAccounts 表反查 → 转 synthetic Account 返回。
final accountForTxProvider =
    FutureProvider.family<Account?, ({int? accountId, String? syncIdOverride})>(
        (ref, key) async {
  ref.watch(syncGenerationProvider);
  // §7 共享账本:WS shared_resource_change 推送时也强制重算,跟 picker /
  // 洞察 等其它 widget 监听同一个 tick 一致;否则共享账户改名 tx 列表
  // 不刷新。
  ref.watch(sharedResourceRefreshProvider);
  final repo = ref.watch(repositoryProvider);
  if (key.accountId != null && key.accountId! >= 0) {
    return await repo.getAccount(key.accountId!);
  }
  final ov = key.syncIdOverride;
  if (ov == null || ov.isEmpty) return null;
  final shared = await repo.getSharedAccountBySyncId(ov);
  if (shared == null) return null;
  return Account(
    // 用 syntheticIdForSyncId 而不是 -1 — 跟 picker / 详情页路径统一,
    // 避免不同 syncId 全部撞到同一个 id。
    id: syntheticIdForSyncId(shared.syncId),
    ledgerId: 0,
    name: shared.name,
    type: shared.accountType,
    currency: shared.currency,
    initialBalance: shared.initialBalance ?? 0.0,
    createdAt: null,
    updatedAt: null,
    sortOrder: 0,
    creditLimit: shared.creditLimit,
    billingDay: shared.billingDay,
    paymentDueDay: shared.paymentDueDay,
    bankName: shared.bankName,
    cardLastFour: shared.cardLastFour,
    note: shared.note,
    syncId: shared.syncId,
    // SharedLedgerAccounts 镜像表没有 hidden 概念(隐藏是 Owner 侧个人状态,
    // 不随共享账本镜像同步),synthetic 账户固定按「未隐藏」处理。
    hidden: false,
  );
});

// 获取单个账户信息
final accountByIdProvider =
    FutureProvider.family<Account?, int>((ref, accountId) async {
  ref.watch(syncGenerationProvider);
  final repo = ref.watch(repositoryProvider);
  return await repo.getAccount(accountId);
});
