import 'dart:async';

import 'package:drift/drift.dart' as d;
import 'package:flutter/foundation.dart' show ValueChanged;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../data/db.dart';
import '../../../../data/repositories/local/local_repository.dart';
import '../../../../providers.dart';
import '../../../../providers/budget_providers.dart';
import '../../../../services/attachment_service.dart';
import '../../../../services/billing/post_processor.dart';
import '../../../../services/data/tx_author_service.dart';
import '../../../../utils/shared_ledger_picker_filter.dart';
import 'amount_editor_sheet.dart';
import 'recording_category_section.dart';
import 'transfer_inline_accounts.dart';

/// Persist an editor draft through the original repository and sync services.
/// The page retains the created identity so a later metadata failure can retry
/// without creating a second transaction.
Future<void> persistRecordingDraft(
  WidgetRef ref, {
  required int ledgerId,
  required Category category,
  required String kind,
  required AmountEditorResult result,
  required int? editingId,
  required ValueChanged<int> onCreated,
}) async {
  final c = category;
  final res = result;
  if (ledgerId != ref.read(currentLedgerIdProvider)) {
    throw StateError('Ledger context changed during recording');
  }
  // 定制：Editor 在共享账本下的分类列表已收敛为「本账本用过的」，用户可能刚
  // 从「显示全部分类」里挑了某个还没用过的分类。synthetic 分类（id < 0）本身
  // 就是合法的 SharedLedger 分类，不能因为展示层收敛就拦住保存。
  final isSyntheticCategory = c.id < 0;
  final available = await ref.read(
      recordingCategoriesProvider((ledgerId: ledgerId, kind: kind)).future);
  if (!available.any((entry) => entry.id == c.id) && !isSyntheticCategory) {
    throw StateError('Selected category is no longer available');
  }
  final repo = ref.read(repositoryProvider);
  final ledger = await repo.getLedgerById(ledgerId);
  if (ledger == null) {
    throw StateError('Recording ledger is unavailable');
  }
  final isEditorInShared = ledger.isShared && ledger.myRole != 'owner';
  if (res.accountId != null) {
    if (isEditorInShared && res.accountId! >= 0) {
      throw StateError(
          'Personal accounts cannot be used in a joined shared ledger');
    }
    if (!isEditorInShared && res.accountId! < 0) {
      throw StateError(
          'Shared accounts cannot be used outside a joined shared ledger');
    }
  }
  int transactionId;
  // §7 v25:Category 是来自 SharedLedger* 的 synthetic (id<0)时,
  // categoryId 留 null,override 走 syncId。同理对 account/toAccount。
  // res.accountId 可能也是 synthetic(Account picker 用同一规则)。
  final isSyntheticAccount = res.accountId != null && res.accountId! < 0;
  final categoryIdForWrite = isSyntheticCategory ? null : c.id;
  // synthetic / picker 返 null 时账户 id 写 null。
  // addTransaction 的 accountId 是 int?(直接传 null 即写 null);
  // updateTransaction 的 accountId 是 dynamic,dart null 被解释成
  // Value.absent(=不更新该字段) → 用户选"不选择账户"无效;必须显式
  // 传 d.Value<int?>(null) 才会真清空旧 accountId。
  final accountIdForAdd = isSyntheticAccount ? null : res.accountId;
  final accountIdForUpdate = d.Value<int?>(accountIdForAdd);
  final categoryOverride = isSyntheticCategory ? c.syncId : null;
  final accountOverride = isSyntheticAccount
      ? await _resolveSyncIdByAccountId(ref, res.accountId!, ledgerId)
      : null;
  if (isSyntheticAccount && repo is LocalRepository && accountOverride == null) {
    throw StateError('Selected shared account is no longer available');
  }
  if (editingId != null) {
    transactionId = editingId;
    // 上游 #658：编辑前校验这笔还在本账本，并把字段更新、标签/附件写库
    // 收进同一个 SQLite 事务（同步推送的 move 可能在中途把它搬走）。
    await _editExisting(ref, ledgerId, editingId, () async {
      await repo.updateTransaction(
        id: editingId,
        type: kind,
        amount: res.amount,
        categoryId: categoryIdForWrite,
        note: res.note,
        happenedAt: res.date,
        accountId: accountIdForUpdate,
        categorySyncIdOverride: categoryOverride,
        accountSyncIdOverride: accountOverride,
        excludeFromStats: res.excludeFromStats,
        excludeFromBudget: res.excludeFromBudget,
        currencyCode: res.currencyCode,
        nativeAmount: res.nativeAmount,
      );
      // 共享账本:本地 lastEditedByUserId 立即回填,UI 头像组直接展示
      // 当前 user 为编辑人(否则要等 server 下次 pull 才回来)。
      // 定制: 不 await —— 这一步要取云端 token,网络卡住会把「保存」按钮
      // 一直转圈(交易其实已经写进本地库)。改后台执行,内部另有超时兜底。
      unawaited(TxAuthorService.markEdited(ref, transactionId));
      await _persistRecordingMetadata(ref,
          transactionId: editingId, result: res, editing: true);
    });
  } else {
    transactionId = await repo.addTransaction(
      ledgerId: ledgerId,
      type: kind,
      amount: res.amount,
      categoryId: categoryIdForWrite,
      happenedAt: res.date,
      note: res.note,
      accountId: accountIdForAdd,
      categorySyncIdOverride: categoryOverride,
      accountSyncIdOverride: accountOverride,
      excludeFromStats: res.excludeFromStats,
      excludeFromBudget: res.excludeFromBudget,
      currencyCode: res.currencyCode,
      nativeAmount: res.nativeAmount,
    );
    onCreated(transactionId);
    // 共享账本:新建本地 tx 也回填创建人 + 编辑人(同一个 user)。
    // 定制: 同样不 await,避免保存流程阻塞在云端请求上(见上)。
    unawaited(TxAuthorService.markCreated(ref, transactionId));
    await _persistRecordingMetadata(ref,
        transactionId: transactionId, result: res, editing: false);
  }
  // 账本级账户记忆：新记的这笔用的账户记下来，下次同一账本同一种账默认就用它
  // （编辑历史流水不动记忆，避免改一笔旧账把默认账户带偏）。
  if (editingId == null) {
    await rememberRecordingAccount(ledgerId, kind, res.accountId);
    // 分类记忆同理：把这次用的分类提到记账页前 3 格的最前面。
    await rememberRecentCategory(ledgerId, kind, c);
  }
  // 统一处理：自动/手动同步与状态刷新（后台静默）
  unawaited(PostProcessor.sync(ref, ledgerId: ledgerId));
  // 刷新：账本笔数与全局统计
  ref.invalidate(countsForLedgerProvider(ledgerId));
  ref.read(statsRefreshProvider.notifier).state++;
  // 刷新：分类区「最近使用 / 常用」排序（刚记的这笔要立刻排到第一格）
  ref.invalidate(
      recordingCategoryUsageProvider((ledgerId: ledgerId, kind: kind)));
  ref.invalidate(
      recordingRecentCategoriesProvider((ledgerId: ledgerId, kind: kind)));
  // 刷新：预算数据
  ref.read(budgetRefreshProvider.notifier).state++;
}

/// App-owned transfer persistence; the caller retains a created identity on
/// metadata failure so retry updates that row instead of creating another.
Future<void> persistTransferDraft(
  WidgetRef ref, {
  required int ledgerId,
  required int fromAccountId,
  required int toAccountId,
  required AmountEditorResult result,
  required int? editingId,
  required ValueChanged<int> onCreated,
  Set<int> pinnedAccountIds = const {},
}) async {
  if (ledgerId != ref.read(currentLedgerIdProvider)) {
    throw StateError('Ledger context changed during transfer');
  }
  await validateTransferInlineWrite(ref,
      ledgerId: ledgerId,
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      amount: result.amount,
      currencyCode: result.currencyCode,
      nativeAmount: result.nativeAmount,
      editingId: editingId,
      pinnedAccountIds: pinnedAccountIds);
  final repo = ref.read(repositoryProvider);
  final category = await ref.read(transferCategoryProvider.future);
  final fromOverride = fromAccountId < 0
      ? await _resolveSyncIdByAccountId(ref, fromAccountId, ledgerId)
      : null;
  final toOverride = toAccountId < 0
      ? await _resolveSyncIdByAccountId(ref, toAccountId, ledgerId)
      : null;
  final fromId = fromAccountId < 0 ? null : fromAccountId;
  final toId = toAccountId < 0 ? null : toAccountId;
  late final int transactionId;
  if (editingId == null) {
    transactionId = await repo.addTransaction(
      ledgerId: ledgerId,
      type: 'transfer',
      amount: result.amount,
      categoryId: category.id,
      accountId: fromId,
      toAccountId: toId,
      accountSyncIdOverride: fromOverride,
      toAccountSyncIdOverride: toOverride,
      happenedAt: result.date,
      note: result.note,
      excludeFromStats: result.excludeFromStats,
      excludeFromBudget: result.excludeFromBudget,
      currencyCode: result.currencyCode,
      nativeAmount: result.nativeAmount,
    );
    onCreated(transactionId);
    await TxAuthorService.markCreated(ref, transactionId);
    await _persistRecordingMetadata(ref,
        transactionId: transactionId, result: result, editing: false);
  } else {
    transactionId = editingId;
    await _editExisting(ref, ledgerId, transactionId, () async {
      await repo.updateTransaction(
        id: transactionId,
        type: 'transfer',
        amount: result.amount,
        categoryId: category.id,
        accountId: d.Value<int?>(fromId),
        accountSyncIdOverride: fromOverride,
        happenedAt: result.date,
        note: result.note,
        excludeFromStats: result.excludeFromStats,
        excludeFromBudget: result.excludeFromBudget,
        currencyCode: result.currencyCode,
        nativeAmount: result.nativeAmount,
      );
      await repo.updateTransactionFields(
        id: transactionId,
        toAccountId: d.Value<int?>(toId),
        toAccountSyncIdOverride: toOverride,
        writeToAccountSyncIdOverride: true,
      );
      await TxAuthorService.markEdited(ref, transactionId);
      await _persistRecordingMetadata(ref,
          transactionId: transactionId, result: result, editing: true);
    });
  }
  // 定制: 同步不阻塞保存按钮(同上,网络慢时会让保存一直转圈)。
  unawaited(PostProcessor.sync(ref, ledgerId: ledgerId));
  ref.invalidate(countsForLedgerProvider(ledgerId));
  ref.read(statsRefreshProvider.notifier).state++;
}

/// A synced move can land while the editor is open. Keep the identity check,
/// financial update and its tags/attachments within the same SQLite transaction.
Future<void> _editExisting(
    WidgetRef ref, int ledgerId, int id, Future<void> Function() update) {
  final repo = ref.read(repositoryProvider);
  Future<void> checkedUpdate() async {
    final live = await repo.getTransactionById(id);
    if (live == null || live.ledgerId != ledgerId) {
      throw StateError('The entry is no longer in this ledger');
    }
    await update();
  }

  return repo is LocalRepository
      ? repo.db.transaction(checkedUpdate)
      : checkedUpdate();
}

Future<void> _persistRecordingMetadata(
  WidgetRef ref, {
  required int transactionId,
  required AmountEditorResult result,
  required bool editing,
}) async {
  final repo = ref.read(repositoryProvider);
  final res = result;
  if (editing || res.tagIds.isNotEmpty) {
    await repo.updateTransactionTags(
      transactionId: transactionId,
      tagIds: repo is LocalRepository
          ? res.tagIds
          : res.tagIds.where((id) => id >= 0).toList(),
    );
    ref.read(tagListRefreshProvider.notifier).state++;
  }
  // Save files after tag writes, so a failed tag retry cannot duplicate them.
  if (res.pendingAttachments.isNotEmpty) {
    final attachmentService = ref.read(attachmentServiceProvider);
    await attachmentService.saveAttachments(
      transactionId: transactionId,
      sourceFiles: res.pendingAttachments,
      startIndex: 0,
    );
    // 刷新附件列表缓存
    ref.read(attachmentListRefreshProvider.notifier).state++;
  }
}

/// 记账账户记忆的存储键：按「账本 + 收/支」记，值 0 表示上次明确选了
/// 「不选择账户」。
String recordingAccountMemoryKey(int ledgerId, String kind) =>
    'recording_account_memory.$ledgerId.$kind';

/// 保存时记下这笔用的账户，下次在同一个账本记同一种账默认就用它。
/// 共享账本的账户是临时 id（<0），跨会话不可靠，跳过不记。
Future<void> rememberRecordingAccount(
    int ledgerId, String kind, int? accountId) async {
  if (accountId != null && accountId < 0) return;
  final prefs = await SharedPreferences.getInstance();
  await prefs.setInt(recordingAccountMemoryKey(ledgerId, kind), accountId ?? 0);
}

/// 获取默认账户ID（先看本账本上次用的账户，其次全局默认，最后验证币种匹配）
Future<int?> defaultRecordingAccount(
    WidgetRef ref, String kind, int ledgerId) async {
  try {
    final ledger = await ref.read(ledgerByIdProvider(ledgerId).future);
    if (ledger == null) return null;
    // 他人共享账本（Editor）绝不自动带入本人默认个人账户。
    if (ledger.isShared && ledger.myRole != 'owner') return null;

    Future<bool> usable(int id) async {
      final account = await ref.read(accountByIdProvider(id).future);
      // 账户隐藏 #240 E3:默认账户已被隐藏时按「无默认」处理(defensive 兜底,
      // 正常路径下隐藏时已清 pref,这里防同步竞态等边缘情况)
      if (account == null || account.hidden) return false;
      return account.currency == ledger.currency;
    }

    // 1. 本账本上次记账用过的账户优先（账本级记忆）
    final prefs = await SharedPreferences.getInstance();
    final remembered = prefs.getInt(recordingAccountMemoryKey(ledgerId, kind));
    if (remembered != null) {
      if (remembered == 0) return null; // 上次明确选了「不选择账户」
      if (await usable(remembered)) return remembered;
    }

    // 2. 全局默认账户
    final defaultAccountId = kind == 'income'
        ? await ref.read(defaultIncomeAccountIdProvider.future)
        : await ref.read(defaultExpenseAccountIdProvider.future);
    if (defaultAccountId == null) return null;
    return await usable(defaultAccountId) ? defaultAccountId : null;
  } catch (e) {
    return null;
  }
}

/// §7 v25:account picker 返 synthetic Account(id<0)时,把 id 反查
/// SharedLedgerAccounts 拿 syncId,写到 tx.accountSyncIdOverride。
/// 失败返 null,调用方应回到 accountId int 路径(synthetic 不一致时的兜底)。
Future<String?> _resolveSyncIdByAccountId(
    WidgetRef ref, int accountId, int ledgerId) async {
  if (accountId >= 0) return null;
  final repo = ref.read(repositoryProvider);
  if (repo is! LocalRepository) return null;
  // 反查:本地 ledger.syncId → SharedLedgerAccounts ledgerSyncId 范围
  final ledger = await (repo.db.select(repo.db.ledgers)
        ..where((l) => l.id.equals(ledgerId)))
      .getSingleOrNull();
  if (ledger?.syncId == null) return null;
  final rows = await (repo.db.select(repo.db.sharedLedgerAccounts)
        ..where((t) => t.ledgerSyncId.equals(ledger!.syncId!)))
      .get();
  for (final r in rows) {
    if (syntheticIdForSyncId(r.syncId) == accountId) return r.syncId;
  }
  return null;
}
