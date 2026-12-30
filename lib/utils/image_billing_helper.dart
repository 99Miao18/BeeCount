import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../ai/core/prompt_builder.dart';
import '../ai/providers/ai_provider_config.dart';
import '../ai/providers/ai_provider_manager.dart';
import '../l10n/app_localizations.dart';
import '../pages/shared/feedback/recording_progress_dialog.dart';
import '../providers.dart';
import '../providers/gallery_billing_preferences.dart';
import 'gallery_billing_flow.dart';
import '../providers/ai_chat_providers.dart';
import '../services/ai/billing_image_service.dart';
import '../services/attachment_service.dart';
import '../services/billing/post_processor.dart';
import '../services/data/tag_seed_service.dart';
import 'package:beecount_ui/beecount_ui.dart';

import '../pages/transaction/search/bindings/transaction_search.dart';
import '../pages/transaction/search_page.dart';
import 'image_billing_result_sheet.dart';

/// 图片记账入口(相册/相机)。瘦身后:UI 流程 + 兜底,业务调 [AiBookkeeper]。
class ImageBillingHelper {
  /// 从相册选择图片并自动记账
  static Future<void> pickImageForBilling(
    BuildContext context,
    WidgetRef ref,
  ) =>
      _processImageBilling(context, ref, ImageSource.gallery);

  /// 打开相机拍照并自动记账
  static Future<void> openCameraForBilling(
    BuildContext context,
    WidgetRef ref,
  ) =>
      _processImageBilling(context, ref, ImageSource.camera);

  /// 跳到搜索/明细页并预设「图片记账」标签 + 今天，用来事后回看这一批。
  ///
  /// 明细页本身没有筛选面板，筛选能力在搜索页（`SearchPage.initialFilter`），
  /// 所以这里直接带条件进去，不额外做一套过滤 UI。
  static Future<void> _openThisBatch(
      BuildContext context, WidgetRef ref, AppLocalizations l10n) async {
    final tag = await ref
        .read(repositoryProvider)
        .getTagByName(l10n.tagDefaultImageBilling);
    final today = DateUtils.dateOnly(DateTime.now());
    if (!context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SearchPage(
            initialFilter: TransactionSearchFilter(
                tagId: tag?.id, start: today, end: today))));
  }

  static Future<void> _processImageBilling(
    BuildContext context,
    WidgetRef ref,
    ImageSource source,
  ) async {
    final l10n = AppLocalizations.of(context);
    final imageService = BillingImageService();
    BillingImageFiles? images;
    final saving = ValueNotifier(false);
    NavigatorState? progressNavigator;
    DialogRoute<void>? progressRoute;
    void closeProgress() {
      final route = progressRoute;
      if (route != null && route.isActive && progressNavigator!.mounted) {
        progressNavigator.removeRoute(route);
      }
      progressRoute = null;
    }

    try {
      // 1. 选图
      final keepOriginal =
          await ref.read(attachmentKeepOriginalProvider.future);
      if (!context.mounted) return;
      final multiSelect = source == ImageSource.gallery &&
          await ref.read(galleryBillingPreferencesProvider.future);
      final selected = multiSelect
          ? await imageService.pickGalleryImages(keepOriginal: keepOriginal)
          : null;
      final File? imageFile = selected == null
          ? await imageService.pickImage(source, keepOriginal: keepOriginal)
          : selected.firstOrNull;
      if (imageFile == null) return;
      if (!context.mounted) return;

      // 3. AI vision 兜底
      if (!await AIProviderManager.isCapabilityConfigured(
          AICapabilityType.vision)) {
        if (!context.mounted) return;
        showBeeToast(context, l10n.aiNotConfiguredHint, tone: BeeTone.warning);
        return;
      }

      // 4. 当前账本
      final currentLedger = await ref.read(currentLedgerProvider.future);
      if (currentLedger == null) {
        if (!context.mounted) return;
        showBeeToast(context, l10n.aiOcrNoLedger, tone: BeeTone.warning);
        return;
      }

      if (!context.mounted) return;
      if (selected != null && selected.length > 1) {
        await runGalleryBillingFlow(context, ref,
            files: selected,
            service: imageService,
            keepOriginal: keepOriginal,
            ledgerId: currentLedger.id,
            ledgerName: currentLedger.name);
        return;
      }
      progressNavigator = Navigator.of(context, rootNavigator: true);
      progressRoute = DialogRoute<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => RecordingProgressDialog(
          saving: saving,
          sourceLabel: source == ImageSource.gallery
              ? l10n.smartBillingImageBilling
              : l10n.smartBillingCameraBilling,
          ledgerName: currentLedger.name,
        ),
      );
      progressNavigator.push(progressRoute!);

      // 5. 委托 AiBookkeeper(自动查 categories/accounts + 多笔保存)
      final autoAddAttachment = ref.read(smartBillingAutoAttachmentProvider);
      final billingTypes = <String>[
        source == ImageSource.gallery
            ? TagSeedService.billingTypeImage
            : TagSeedService.billingTypeCamera,
        TagSeedService.billingTypeAi,
      ];

      final attachmentService = ref.read(attachmentServiceProvider);
      final bookkeeper = ref.read(aiBookkeeperProvider);
      images =
          await imageService.prepare(imageFile, keepOriginal: keepOriginal);
      final result = await bookkeeper.fromImage(
        image: images.recognition,
        ledgerId: currentLedger.id,
        billGuard: PromptBuilder.billGuardForImage,
        billingTypes: billingTypes,
        l10n: l10n,
        onSaving: () => saving.value = true,
        // 多笔时每笔都挂同一张原图,方便后续从任意一笔溯源
        onSaved: autoAddAttachment
            ? (txId, _) => attachmentService.saveAttachment(
                  transactionId: txId,
                  sourceFile: images!.attachment,
                  index: 0,
                )
            : null,
      );

      if (!context.mounted) return;
      closeProgress();

      // 6. 提示用户
      if (!result.success) {
        // failedCount>0:提取到账单但入库失败(真·错误);否则=AI 判定不是账单/没提取到
        showBeeToast(context,
            result.failedCount > 0 ? l10n.aiOcrCheckLog : l10n.aiOcrNoBill,
            tone: BeeTone.warning);
        return;
      }

      await PostProcessor.run(
        ref,
        ledgerId: currentLedger.id,
        tags: true,
        attachments: autoAddAttachment,
      );
      if (!context.mounted) return;

      // 多笔：列出「刚记了哪几笔」。以前只弹 toast，用户想去核对只能翻明细，
      // 而明细里同一天可能混着别的账，看不出哪几笔是这次识别的。
      if (result.savedCount > 1) {
        await showImageBillingResultSheet(context,
            result: result,
            ledgerId: currentLedger.id,
            onViewAll: () => _openThisBatch(context, ref, l10n));
        if (context.mounted && result.unconvertedCurrencies.isNotEmpty) {
          showBeeToast(
              context,
              l10n.aiBillingRateMissingHint(
                  result.unconvertedCurrencies.join('、')),
              tone: BeeTone.warning);
        }
        return;
      }

      final firstBill = result.firstBill!;
      final typeText = firstBill.type?.name == 'income'
          ? l10n.aiTypeIncome
          : l10n.aiTypeExpense;
      final amountStr = result.totalAbsAmount.toStringAsFixed(2);
      final toastText = result.isMulti
          ? '${l10n.aiOcrSuccess(typeText, amountStr)} × ${result.savedCount}'
          : l10n.aiOcrSuccess(typeText, amountStr);
      // 多币种降级提示(A5):缺汇率已按 1:1 暂记,指路统计页补折算
      showBeeToast(
          context,
          result.unconvertedCurrencies.isEmpty
              ? toastText
              : '$toastText\n${l10n.aiBillingRateMissingHint(result.unconvertedCurrencies.join('、'))}',
          tone: result.unconvertedCurrencies.isEmpty
              ? BeeTone.success
              : BeeTone.warning);
    } catch (e) {
      if (!context.mounted) return;
      closeProgress();
      showBeeToast(context, l10n.aiOcrFailed(e.toString()),
          tone: BeeTone.error);
    } finally {
      closeProgress();
      saving.dispose();
      await images?.dispose();
    }
  }
}
