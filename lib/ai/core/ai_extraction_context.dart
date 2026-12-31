import 'package:shared_preferences/shared_preferences.dart';

import '../../data/category_node.dart';
import '../../data/db.dart' show Account, Category;
import '../../data/repositories/base_repository.dart';
import '../../data/repositories/local/local_repository.dart';
import '../../utils/shared_ledger_picker_filter.dart';
import '../providers/ai_constants.dart';

/// 喂给 AI 的账户候选:名称 + 币种。
///
/// 带币种是多币种记账的前提(.docs/multi-currency-ai A3)——AI 要能看出
/// 「Chase 是美元账户」,才可能在用户说「用我的美元卡付的」时选中它。
typedef AiAccountRef = ({String name, String currency});

/// AI 多模态记账底座 · 上下文
///
/// 把 prompt 拼装需要的「用户可用分类 / 账户 / 币种 / 自定义模板」打包成 value
/// object,由应用层显式构造后传入底座。底座只读取字段,**不**反向依赖
/// Repository / SharedPreferences。
class AiExtractionContext {
  /// 用户可用支出分类（#716 起一级、二级都可选）。
  /// 有父级的写成「父 / 子」,便于模型照抄父级语境。
  final List<String> expenseCategories;

  /// 用户可用收入分类(格式同 [expenseCategories])。
  final List<String> incomeCategories;

  /// 可用账户(名称 + 币种)。**不再按账本本位币过滤** —— 见 [AiAccountRef]。
  final List<AiAccountRef> accounts;

  /// 账本本位币(ISO 大写)。AI 未给币种时交易回落到它。
  final String ledgerCurrency;

  /// 这个账本上下文里「见得到」的币种:本位币 ∪ 账户币种。
  /// 用途有二:prompt 里列给 AI 参考;口语别名的消歧上下文
  /// (`$` 在只有 CNY/USD 的账本里就能确定是 USD)。
  final List<String> availableCurrencies;

  /// 用户自定义 prompt 模板。`null` 或空白 = 使用默认模板。
  final String? customPromptTemplate;

  const AiExtractionContext({
    this.expenseCategories = const [],
    this.incomeCategories = const [],
    this.accounts = const [],
    this.ledgerCurrency = 'CNY',
    this.availableCurrencies = const [],
    this.customPromptTemplate,
  });

  /// 无账本场景的 fallback。prompt 走 hardcoded 默认分类,至少能识别金额。
  static const AiExtractionContext fallback = AiExtractionContext();

  /// 把分类渲染成「父 / 子」路径（一级写自身名字）。
  ///
  /// 定制模板的账本大都是两层(餐饮 → 买菜做饭)。只给 AI 一串叶子名
  /// (「买菜做饭、外出就餐、公共交通…」)时,模型容易按常识回父级泛称
  /// (「餐饮」「交通」)。#716 起一级也能直接记账，所以一级本身也进列表，
  /// 二级写成「餐饮 / 买菜做饭」让模型能精确引用。
  static List<String> _namesWithParents(List<Category> cats) {
    final byId = {for (final c in cats) c.id: c};
    final out = <String>[];
    for (final c in cats) {
      final pid = c.parentId;
      if (pid == null || c.level == 1) {
        out.add(c.name);
        continue;
      }
      final parent = byId[pid]?.name ?? '';
      out.add(parent.isEmpty ? c.name : '$parent / ${c.name}');
    }
    return out;
  }

  /// 某一侧（expense / income）在当前账本里的**可记账分类有序名单**
  /// （一级 + 二级，二级带「父 / 子」路径）。
  ///
  /// prompt 用它给分类编号，落库时按同一个编号反查 —— 两边必须同源同序，
  /// 否则序号会错位。所以 [forLedger] 也走这里，不允许各写一份。
  static Future<List<String>> namesFor({
    required BaseRepository repository,
    required int ledgerId,
    required String type,
  }) async {
    // 与 BillCreationService 落库共用同一份「账本作用域」分类树：
    // 一级、二级都列出（#716），共享账本 Editor 走 Owner 镜像。
    final ledger = await repository.getLedgerById(ledgerId);
    final cats = (await CategoryHierarchy.forLedger(repository, ledger))
        .where((c) => c.kind == type)
        .toList();
    return _namesWithParents(cats);
  }

  /// 根据当前账本查询用户可用分类 + 账户(带币种),再加载用户自定义 prompt
  /// 模板,组装成 context。
  ///
  /// 5 个调用渠道(chat / image / voice / auto-screenshot / auto-text)统一
  /// 用这个工厂,避免重复 query 与漏传字段。
  static Future<AiExtractionContext> forLedger({
    required BaseRepository repository,
    required int ledgerId,
  }) async {
    // 定制：分类严格归属账本 —— 只把**当前账本**的可选分类喂给 AI，否则
    // 其他账本的同名分类（家庭账本的「餐饮」等）会被 AI 选中并写进本账本的
    // 账单里，形成「账本里没这个分类却有这笔账」的脏数据。
    // 名单顺序即序号顺序，落库时用同一个 [namesFor] 反查。
    final expenseCats = await namesFor(
        repository: repository, ledgerId: ledgerId, type: 'expense');
    final incomeCats = await namesFor(
        repository: repository, ledgerId: ledgerId, type: 'income');

    final accountRefs = <AiAccountRef>[];
    var ledgerCurrency = 'CNY';
    final currencies = <String>{};
    final ledger = await repository.getLedgerById(ledgerId);
    if (ledger != null) {
      if (ledger.currency.isNotEmpty) {
        ledgerCurrency = ledger.currency.toUpperCase();
      }
      final isEditorInShared = ledger.isShared && ledger.myRole != 'owner';
      final List<Account> candidateAccounts;
      if (repository is LocalRepository) {
        final pickerCtx = LedgerPickerContext(
          ledgerSyncId: ledger.syncId,
          isShared: ledger.isShared,
          myRole: ledger.myRole,
        );
        if (pickerCtx.isEditorInShared &&
            (pickerCtx.ledgerSyncId == null ||
                pickerCtx.ledgerSyncId!.isEmpty)) {
          candidateAccounts = const [];
        } else {
          final allAccounts = await repository.getAllAccounts();
          candidateAccounts = await repository.db
              .filterAccountsForLedger(allAccounts, pickerCtx);
        }
      } else if (isEditorInShared) {
        candidateAccounts = const [];
      } else {
        candidateAccounts = (await repository.getAllAccounts())
            .where((a) => !a.hidden)
            .toList();
      }
      // 账户隐藏(#240)与共享账本隔离:仅向 AI 暴露当前账本可见的非隐藏账户
      // （加入的共享账本仅使用 Owner 的公开共享账户镜像，绝不泄漏 Editor 个人账户）。
      //
      // 多币种(A3):**不再**按 `a.currency == ledger.currency` 过滤。过滤掉外币
      // 账户会让 AI 永远看不见它们,「用我的美元卡付的」这类指令无解(#437);
      // 币种匹配下沉到 BillCreationService,按这笔交易的币种去筛。
      for (final a in candidateAccounts) {
        if (a.hidden) continue;
        final code =
            (a.currency.isNotEmpty ? a.currency : ledgerCurrency).toUpperCase();
        accountRefs.add((name: a.name, currency: code));
        currencies.add(code);
      }
    }
    currencies.add(ledgerCurrency);

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(AIConstants.keyAiCustomPrompt);
    final customTemplate =
        (saved != null && saved.trim().isNotEmpty) ? saved : null;

    return AiExtractionContext(
      expenseCategories: expenseCats,
      incomeCategories: incomeCats,
      accounts: accountRefs,
      ledgerCurrency: ledgerCurrency,
      availableCurrencies: currencies.toList()..sort(),
      customPromptTemplate: customTemplate,
    );
  }
}
