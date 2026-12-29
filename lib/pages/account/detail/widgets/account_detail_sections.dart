import 'package:beecount_business_ui/beecount_business_ui.dart';
import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../data/db.dart' as db;
import '../../../../l10n/app_localizations.dart';
import '../../../../providers.dart';
import '../../../../utils/account_type_utils.dart';
import '../../../../utils/credit_card_amounts.dart';
import '../../../../utils/currencies.dart';
import '../../../../utils/format_money.dart';
import '../../../../utils/category_utils.dart';
import '../bindings/account_detail.dart';
import '../../../../services/currency/rate_math.dart';

class AccountDetailSummary extends ConsumerWidget {
  const AccountDetailSummary(
      {super.key,
      required this.account,
      required this.stats,
      required this.onRetry,
      required this.onRepay,
      required this.onValue,
      this.ledgerCount = 0,
      this.onLedgers,
      this.onInfo,
      this.actions});
  final db.Account account;
  final AsyncValue<({double balance, double income, double expense})> stats;
  final VoidCallback onRetry, onRepay, onValue;
  final int ledgerCount;
  final VoidCallback? onLedgers, onInfo;
  final Widget? actions;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context),
        hidden = ref.watch(hideAmountsProvider);
    final compact = ref.watch(compactAmountProvider);
    final base = ref.watch(baseCurrencyProvider);
    final rates = ref.watch(effectiveRatesProvider).valueOrNull;
    final credit = account.type == 'credit_card';
    final loan = account.type == 'loan';
    final symbol = getDistinctCurrencySymbol(account.currency);
    final metadata = [
      if (account.bankName?.isNotEmpty == true) account.bankName!,
      if (account.cardLastFour?.isNotEmpty == true)
        '**** ${account.cardLastFour}',
      if (account.note?.isNotEmpty == true) account.note!
    ];
    String number(double value) => hidden
        ? '••••'
        : compact
            ? formatDisplayAmount(value,
                currencyCode: account.currency,
                useCompactFormat: true,
                isChineseLocale:
                    Localizations.localeOf(context).languageCode == 'zh',
                signed: false)
            : formatMoneyCompact(value, trimZeros: false);
    String money(double value) => hidden ? '••••' : '$symbol${number(value)}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      stats.when(
          skipLoadingOnReload: true,
          data: (s) {
            final amounts =
                CreditCardAmounts(s.balance, limit: account.creditLimit);
            final debt = amounts.debt, available = amounts.estimatedAvailable;
            final value = credit
                ? (amounts.overpayment > 0 ? amounts.overpayment : debt)
                : loan && s.balance <= 0
                    ? s.balance.abs()
                    : s.balance;
            final label = credit
                ? (amounts.overpayment > 0
                    ? l.creditCardOverpayment
                    : l.creditCardOwed)
                : loan
                    ? (s.balance > 0
                        ? l.loanOverpayment
                        : l.valuationCurrentDebt)
                    : (account.type == 'investment' ||
                            account.type == 'social_fund' ||
                            account.type == 'insurance' ||
                            account.type == 'real_estate' ||
                            account.type == 'vehicle')
                        ? l.valuationCurrentValue
                        : l.accountBalance;
            final due =
                daysUntilAccountPayment(account.paymentDueDay, DateTime.now());
            final scheme = Theme.of(context).colorScheme;
            final usage = available != null
                ? (debt / account.creditLimit!).clamp(0.0, 1.0)
                : null;
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  BeeAccountSummaryCard(
                      title: account.name,
                      caption:
                          '${getAccountTypeLabel(context, account.type)} · ${account.currency}',
                      icon: AccountTypeIcon(type: account.type, size: 32),
                      balanceLabel: label,
                      currency: account.currency,
                      prefix: hidden ? '' : symbol,
                      amount: number(value),
                      privacyLabel: hidden ? l.v4AmountsShow : l.v4AmountsHide,
                      onPrivacy: () => ref
                          .read(hideAmountsProvider.notifier)
                          .state = !hidden,
                      properties: [
                        BeeAccountProperty(
                            label: l.v4AccountNetWorthLabel,
                            value: account.excludeFromTotal
                                ? l.accountExcludedTag
                                : l.v4AccountIncluded,
                            icon: BeeLineIcon(
                                account.excludeFromTotal ? 'EyeOff' : 'Check',
                                size: 11),
                            onPressed: onInfo),
                        BeeAccountProperty(
                            label: l.v4AccountLinkedBooks,
                            value: l.v4AccountLedgerCount(ledgerCount),
                            onPressed: onLedgers),
                      ],
                      conversion: account.currency.toUpperCase() ==
                              base.toUpperCase()
                          ? null
                          : TextButton(
                              onPressed: () => showBeeSheet<void>(context,
                                  title: l.v4AccountNetWorthLabel,
                                  child:
                                      Text(l.netWorthTrendMultiCurrencyNote)),
                              child: Row(children: [
                                Expanded(
                                    child: Text(l.v4DetailConvertedScope(base),
                                        style: const TextStyle(fontSize: 10))),
                                Text(
                                    hidden
                                        ? '••••'
                                        : rates == null ||
                                                computeNativeAmount(
                                                        amount: s.balance,
                                                        accountCurrency:
                                                            account.currency,
                                                        ledgerBase: base,
                                                        rates: rates) ==
                                                    null
                                            ? l.unconvertedBadge
                                            : '≈ ${getDistinctCurrencySymbol(base)}${number(computeNativeAmount(amount: s.balance, accountCurrency: account.currency, ledgerBase: base, rates: rates)!)}',
                                    style: const TextStyle(fontSize: 11)),
                                const SizedBox(width: 4),
                                const BeeLineIcon('ChevronRight', size: 12)
                              ]))),
                  if (actions != null) ...[
                    const SizedBox(height: 12),
                    actions!
                  ],
                  if (metadata.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    BeeSurface(
                        child: Text(metadata.join(' · '),
                            style: TextStyle(
                                fontSize: 12,
                                height: 1.6,
                                color: Theme.of(context).hintColor))),
                  ],
                  if (credit) ...[
                    const SizedBox(height: 12),
                    if (account.creditLimit != null)
                      BeeSurface(
                          child: Row(children: [
                        Expanded(
                            child: Text(
                                '${l.creditLimit}\n${money(account.creditLimit ?? 0)}')),
                        if (available != null)
                          Expanded(
                              child: Text(
                                  '${l.creditAvailable}\n${money(available)}')),
                      ])),
                    const SizedBox(height: 8),
                    BeeCreditCardTerms(
                        usage: hidden ? null : usage,
                        usageColor: usage == null
                            ? null
                            : usage < .5
                                ? const Color(0xff25856d)
                                : usage < .8
                                    ? const Color(0xffaa8b29)
                                    : scheme.error,
                        estimateHint:
                            available == null ? null : l.creditCardEstimateHint,
                        billingLabel: account.billingDay != null &&
                                account.paymentDueDay != null
                            ? l.creditCardBillingInfo(
                                account.billingDay!, account.paymentDueDay!)
                            : null,
                        paymentLabel: due == null
                            ? null
                            : due == 0
                                ? l.creditCardPaymentDueToday
                                : l.creditCardDaysUntilPayment(due),
                        paymentColor: due == null
                            ? null
                            : due <= 3
                                ? scheme.error
                                : due <= 7
                                    ? const Color(0xffaa8b29)
                                    : scheme.primary,
                        showRepayButton: actions == null,
                        repayLabel: l.creditCardQuickRepay,
                        onRepay: onRepay),
                  ],
                ]);
          },
          loading: () => const BeeSurface(
              child: SizedBox(
                  height: 170,
                  child: Center(child: CircularProgressIndicator()))),
          error: (_, __) => BeeStatus(
              label: l.commonError,
              tone: BeeTone.error,
              action:
                  BeeButton(label: l.v4RecordingRetry, onPressed: onRetry))),
    ]);
  }
}



/// 贷款账户超额还本转正时的温和提示条（不阻塞操作）。
class LoanOverpaymentNoticeBanner extends StatelessWidget {
  const LoanOverpaymentNoticeBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final tint = isDark ? const Color(0xFF60A5FA) : const Color(0xFF1890FF);
    return Container(
      key: const ValueKey('loan-overpay-notice'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tint.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: BeeLineIcon('Info', size: 15, color: tint),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// v40 云同步升级检测到的原估值账户历史遗留流水一次性核对横幅（防多设备二次扣减）。
class LegacyValuationNoticeBanner extends StatelessWidget {
  const LegacyValuationNoticeBanner({
    super.key,
    required this.title,
    required this.body,
    required this.keepOldLabel,
    required this.recalcLabel,
    required this.onKeepOld,
    required this.onRecalc,
  });

  final String title;
  final String body;
  final String keepOldLabel;
  final String recalcLabel;
  final VoidCallback onKeepOld;
  final VoidCallback onRecalc;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final warnColor = beeToneColor(context, BeeTone.warning);
    return Container(
      key: const ValueKey('legacy-valuation-notice-banner'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: warnColor.withValues(alpha: isDark ? 0.16 : 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: warnColor.withValues(alpha: 0.35)),
      ),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final stackActions = bounds.maxWidth < 310 ||
              MediaQuery.textScalerOf(context).scale(12) > 14;
          final keepBtn = BeeButton(
            key: const ValueKey('legacy-notice-keep-old'),
            compact: true,
            label: keepOldLabel,
            onPressed: onKeepOld,
          );
          final recalcBtn = BeeButton(
            key: const ValueKey('legacy-notice-recalc'),
            compact: true,
            kind: BeeButtonKind.secondary,
            label: recalcLabel,
            onPressed: onRecalc,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: BeeLineIcon('TriangleAlert',
                        size: 16, color: warnColor),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                        color: warnColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                body,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: theme.hintColor,
                ),
              ),
              const SizedBox(height: 10),
              if (stackActions) ...[
                keepBtn,
                const SizedBox(height: 6),
                recalcBtn,
              ] else
                Row(
                  children: [
                    Expanded(child: keepBtn),
                    const SizedBox(width: 8),
                    Expanded(child: recalcBtn),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

class AccountDetailDistribution extends ConsumerStatefulWidget {
  const AccountDetailDistribution(
      {super.key,
      required this.accountId,
      required this.credit,
      required this.value,
      required this.onChanged,
      this.startDate,
      this.endExclusive});
  final int accountId;
  final bool credit;
  final String value;
  final ValueChanged<String> onChanged;
  final DateTime? startDate, endExclusive;
  @override
  ConsumerState<AccountDetailDistribution> createState() =>
      _AccountDistributionState();
}

class _AccountDistributionState
    extends ConsumerState<AccountDetailDistribution> {
  int _selected = -1;
  String _signature = '';
  static const colors = [
    Color(0xff5b8ff9),
    Color(0xff5ad8a6),
    Color(0xfff6bd16),
    Color(0xffe86452),
    Color(0xff6dc8ec),
    Color(0xff945fb9),
    Color(0xffff9845),
    Color(0xff1e9493),
    Color(0xffff99c3)
  ];
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final hidden = ref.watch(hideAmountsProvider);
    final kind = widget.credit ? 'expense' : widget.value;
    final params = (accountId: widget.accountId, type: kind);
    final periodParams = (
      accountId: widget.accountId,
      type: kind,
      start: widget.startDate,
      end: widget.endExclusive,
    );
    final allTime = widget.startDate == null && widget.endExclusive == null;
    final data = allTime
        ? ref.watch(accountCategoryStatsProvider(params))
        : ref.watch(accountPeriodCategoryStatsProvider(periodParams));
    return BeeSurface(
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.credit)
        Text(l.accountCategoryExpense,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))
      else
        BeeSegmented<String>(
            value: widget.value,
            items: [
              BeeSegment('expense', l.accountCategoryExpense),
              BeeSegment('income', l.accountCategoryIncome)
            ],
            onChanged: widget.onChanged),
      const SizedBox(height: 12),
      data.when(
          skipLoadingOnReload: true,
          data: (rows) {
            final positive = rows
                .where((r) => r.total > 0 && r.total.isFinite)
                .toList()
              ..sort((a, b) => b.total.compareTo(a.total));
            if (positive.isEmpty) return BeeEmptyState(title: l.commonEmpty);
            final total = positive.fold(0.0, (sum, r) => sum + r.total);
            final parts = positive
                .take(8)
                .map((r) => (
                      label: CategoryUtils.getDisplayName(r.name, context,
                          kind: kind),
                      value: r.total
                    ))
                .toList();
            final other = positive.skip(8).fold(0.0, (sum, r) => sum + r.total);
            if (other > 0) parts.add((label: l.commonOther, value: other));
            final signature =
                '$kind:${parts.map((p) => '${p.label}:${p.value}').join('|')}';
            if (signature != _signature) {
              _signature = signature;
              _selected = -1;
            }
            final chosen = _selected >= 0 && _selected < parts.length
                ? parts[_selected]
                : null;
            String number(double value) =>
                hidden ? '••••' : formatMoneyCompact(value, trimZeros: false);
            return BeeDonutChart(
                items: [
                  for (var i = 0; i < parts.length; i++)
                    BeeChartSlice(
                        label: parts[i].label,
                        value: parts[i].value,
                        color: colors[i % colors.length],
                        valueLabel:
                            '${number(parts[i].value)} · ${(parts[i].value / total * 100).toStringAsFixed(1)}%')
                ],
                centerLabel:
                    '${chosen?.label ?? l.analyticsTotalAmount}\n${number(chosen?.value ?? total)}',
                selected: _selected,
                onSelected: (i) => setState(() => _selected = i));
          },
          loading: () => const SizedBox(
              height: 180, child: Center(child: CircularProgressIndicator())),
          error: (_, __) => BeeStatus(
              label: l.commonError,
              tone: BeeTone.error,
              action: BeeButton(
                  label: l.v4RecordingRetry,
                  onPressed: () {
                    if (allTime) {
                      ref.invalidate(accountCategoryStatsProvider(params));
                    } else {
                      ref.invalidate(accountPeriodCategoryStatsProvider(periodParams));
                    }
                  }))),
    ]));
  }
}
