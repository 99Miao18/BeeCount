import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_cloud_sync/flutter_cloud_sync.dart';
import 'package:http/http.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/db.dart';
import '../../data/repositories/base_repository.dart';
import '../../data/repositories/local/local_repository.dart';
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
/// v3：分类选项改为「只取当前账本」后，旧快照里存的是 owner 全部账本的并集
/// （实测有一条 69 条全库分类的记录）——离线时会读到它，正是"串账本"的根源。
/// 升版本号让所有旧快照自然失效，升级后首次联网重新拉取。
const _recurringCacheKeyPrefix = 'recurring-cache.v3.';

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
  final syncIdById = <int, String>{
    for (final c in visible)
      if ((c.syncId ?? '').isNotEmpty) c.id: c.syncId!,
  };
  return [
    for (final c in visible)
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
