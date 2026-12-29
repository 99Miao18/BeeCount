import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_cloud_sync/flutter_cloud_sync.dart';
import 'package:http/http.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/db.dart';
import '../../data/repositories/base_repository.dart';
import '../../data/repositories/local/local_repository.dart';
import '../../services/system/logger_service.dart';
import '../../utils/shared_ledger_picker_filter.dart';
import 'recurring_handoff.dart';

final _activeReads = <String, Object>{};

bool _isTransientRecurringReadError(Object error) =>
    error is SocketException ||
    error is TimeoutException ||
    error is ClientException ||
    error is CloudNetworkException ||
    (error is RecurringRuleException &&
        (error.status >= 500 || error.status == 429));

/// 缓存键版本。
///
/// v4：Editor 的分类再收敛到「本账本用过的」之后又变了语义 —— 旧快照（v3）
/// 里存的是 owner 全部账本的并集（实测有一条 69 条全库分类的记录），离线读到
/// 就会串账本。升版本让旧快照全部失效，升级后首次联网重新拉取。
const _recurringCacheKeyPrefix = 'recurring-cache.v4.';

CloudRuleBook? readCachedRuleBook(SharedPreferences prefs,
    BeeCountCloudProvider api, Ledger ledger, String scope) {
  final raw = prefs.getString('$_recurringCacheKeyPrefix$scope');
  if (raw == null) return null;
  try {
    final snapshot = jsonDecode(raw) as RuleJson;
    if (snapshot['items'] is! List ||
        snapshot['categories'] is! List ||
        snapshot['accounts'] is! List) {
      return null;
    }
    return CloudRuleBook(api, ledger, scope, snapshot, true);
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

/// Both the page refresh and sync warmup persist the same complete snapshot.
Future<CloudRuleBook> refreshRecurringRuleBook({
  required BeeCountCloudProvider api,
  required Ledger ledger,
  required BaseRepository repo,
  required String userId,
}) async {
  final external = ledger.syncId ?? ledger.id.toString();
  final scope = ruleScope(api, userId, external);
  final prefs = await SharedPreferences.getInstance();
  final key = '$_recurringCacheKeyPrefix$scope';
  final auth = api.auth;
  final read = Object();
  _activeReads[scope] = read;
  try {
    final pendingRefs = api
        .fetchSharedResources(ledgerId: external)
        .then<BeeCountCloudSharedResources?>((value) => value,
            onError: (Object _, StackTrace __) => null);
    final response = await api.recurringRules(external);
    final refs = await pendingRefs;
    if (auth is BeeCountCloudAuthService && auth.currentUserId != userId) {
      throw CloudNotAuthenticatedException();
    }
    final cached = readCachedRuleBook(prefs, api, ledger, scope);
    // 定制：分类只取「当前账本」的。上游这里直接用 shared-resources 返回的
    // refs.categories，而那是**按 owner 返回的全部账本并集** —— 多账本里的
    // 同名分类（餐饮 / 食 / 支付宝）会在选择器里叠成一堆，甚至把别的账本的
    // 分类挂到这笔规则上。改为本地按账本过滤：取消/新建规则时看到的就是本账本
    // 的分类；空账本交给编辑器显示「新建/从其他账本复制」空态，绝不回退全集。
    response['categories'] =
        await _ledgerScopedCategoryOptions(repo, ledger.id);
    response['accounts'] = refs != null
        ? [
            for (final a in refs.accounts)
              {'id': a.syncId, 'name': a.name, 'currency': a.currency}
          ]
        : cached?.options('accounts') ??
            [
              if (!ledger.isShared)
                for (final a in await repo.getAllAccounts())
                  if (a.syncId != null)
                    {'id': a.syncId, 'name': a.name, 'currency': a.currency}
            ];
    response['tags'] = refs != null
        ? [
            for (final tag in refs.tags)
              if (tag.syncId.isNotEmpty && tag.name.isNotEmpty)
                {'id': tag.syncId, 'name': tag.name, 'color': tag.color}
          ]
        : cached?.snapshot['tags'] ??
            [
              if (!ledger.isShared || ledger.myRole == 'owner')
                for (final tag in await repo.getAllTags())
                  if (tag.syncId != null)
                    {'id': tag.syncId, 'name': tag.name, 'color': tag.color}
            ];
    if (identical(_activeReads[scope], read)) {
      await prefs.setString(key, jsonEncode(response));
    }
    return CloudRuleBook(api, ledger, scope, response, false);
  } catch (error) {
    if (_isTransientRecurringReadError(error)) {
      final cached = readCachedRuleBook(prefs, api, ledger, scope);
      if (cached != null) return cached;
    } else if (identical(_activeReads[scope], read)) {
      await prefs.remove(key);
    }
    rethrow;
  } finally {
    if (identical(_activeReads[scope], read)) _activeReads.remove(scope);
  }
}

/// 当前账本可用的分类，转成规则接口使用的 JSON 选项（id 用 syncId）。
///
/// 与记账页/筛选页同一口径：`filterCategoriesForLedger` 已按账本收敛，Editor
/// 在共享账本下拿到的是该账本的镜像分类（synthetic id），Owner 拿到主表本账本行。
Future<List<Map<String, dynamic>>> _ledgerScopedCategoryOptions(
    BaseRepository repo, int ledgerId) async {
  if (repo is! LocalRepository) return const [];
  final all = await repo.getAllCategories();
  final scope = await repo.db.loadLedgerPickerContext(ledgerId);
  final visible = await repo.db
      .filterCategoriesForLedger(all, scope, topLevelOnly: false);
  // Editor 的镜像来自 /shared-resources，是**按 owner 返回的全部账本并集**，
  // 按 ledgerSyncId 过滤挡不住同一 owner 的其它账本分类（现场：YO 的周期账单里
  // 出现别的账本的分类）。与筛选页/记账页同一口径，再收敛到「本账本用过的分类」，
  // 二级分类连带保留祖先链；一笔都没用过时退回全量，否则连第一笔都建不了规则。
  var effective = visible;
  var usedCount = 0;
  if (scope != null && scope.isEditorInShared) {
    final used = await repo.db.usedCategorySyncIdsForLedger(ledgerId);
    usedCount = used.length;
    if (used.isNotEmpty) {
      final byId = {for (final c in visible) c.id: c};
      final keep = <int>{};
      for (final c in visible) {
        final sid = c.syncId;
        if (sid == null || !used.contains(sid)) continue;
        keep.add(c.id);
        var parentId = c.parentId;
        var guard = 0;
        while (parentId != null &&
            byId.containsKey(parentId) &&
            guard++ < 8) {
          keep.add(parentId);
          parentId = byId[parentId]?.parentId;
        }
      }
      final narrowed = visible.where((c) => keep.contains(c.id)).toList();
      if (narrowed.isNotEmpty) effective = narrowed;
    }
  }
  // 诊断：Editor 报"分类不是本账本"时看这一行 —— 镜像是 owner 全集，
  // used>0 时必须收敛成功（采用应明显小于镜像）。
  logger.info('CloudRecurring', '规则分类口径',
      '账本=$ledgerId editor=${scope?.isEditorInShared} 镜像=${visible.length} '
          '用过=$usedCount 采用=${effective.length}');
  final syncIdById = <int, String>{
    for (final c in effective)
      if ((c.syncId ?? '').isNotEmpty) c.id: c.syncId!,
  };
  return [
    for (final c in effective)
      if ((c.syncId ?? '').isNotEmpty)
        {
          'id': c.syncId,
          'name': c.name,
          'kind': c.kind,
          'icon': c.icon,
          'parent_id': c.parentId == null ? null : syncIdById[c.parentId],
        }
  ];
}
