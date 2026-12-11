import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../ai/core/bill_info.dart';
import '../../ai/core/prompt_builder.dart';
import '../../ai/providers/ai_provider_config.dart';
import '../../utils/app_localizations_resolver.dart';
import '../../utils/image_billing_result_sheet.dart';
import '../../main.dart' show globalNavigatorKey;
import '../../ai/providers/ai_provider_manager.dart';
import '../../l10n/app_localizations.dart';
import '../../providers.dart';
import '../../providers/ai_chat_providers.dart';
import '../ai/billing_image_service.dart';
import '../ai/bookkeeping_result.dart';
import '../attachment_service.dart';
import '../billing/post_processor.dart';
import '../data/tag_seed_service.dart';
import '../system/logger_service.dart';
import 'auto_billing_config.dart';

/// 自动记账服务 - 通用核心逻辑
/// Android和iOS共用的OCR识别和自动记账逻辑
class AutoBillingService {
  static const _ledgerIdKey = 'current_ledger_id';
  static const _processedScreenshotsKey = 'processed_screenshots';

  /// 后台记账成功后暂存结果的 prefs 键：JSON 化的 BookkeepingResult + ledgerId。
  ///
  /// 后台（锁屏/别的应用）里不能弹结果卡，只能发通知；用户点通知回到 App
  /// 时由 [_consumePendingResult] 取出并弹卡。存 JSON 而不是只存交易 ID：
  /// BillInfo 是 AI 当时提取的原件（分类名/账户名/金额），重查 DB 再反推
  /// 会有语义损失，且 toJson/fromJson 是无损往返。
  static const _pendingResultKey = 'auto_billing_pending_result';

  /// 通知 payload 里标识「这是图片记账结果通知」的魔法串。
  static const _resultPayload = 'image_billing_result';

  final ProviderContainer _container;
  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  // 防重复处理
  final Set<String> _processedPaths = {};
  String? _lastProcessedPath;
  int _lastProcessedTime = 0;

  AutoBillingService(this._container) {
    _initNotifications();
    _loadProcessedScreenshots();
  }

  /// 序列化结果到 prefs（后台记账成功时调用）。
  Future<void> _savePendingResult(BookkeepingResult result, int ledgerId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode({
        'ledgerId': ledgerId,
        'failedCount': result.failedCount,
        'transactionIds': result.transactionIds,
        'bills': [for (final b in result.savedBills) b.toJson()],
      });
      await prefs.setString(_pendingResultKey, encoded);
    } catch (e) {
      logger.warning('AutoBilling', '暂存后台记账结果失败(仅影响点通知弹卡): $e');
    }
  }

  /// 读取暂存结果（**不删除**）。
  ///
  /// 弹卡成功后才由 [_clearPendingResult] 清掉：冷启动等 Navigator 期间如果
  /// 就绪超时，数据还在，下次开 App 或再点通知仍能弹（旧实现先删再等，
  /// 一旦超时就永久丢失，表现为"点了通知什么都没发生"）。
  Future<({BookkeepingResult result, int ledgerId})?>
      _peekPendingResult() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingResultKey);
      if (raw == null) return null;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final result = BookkeepingResult(
        savedBills: [
          for (final b in (map['bills'] as List? ?? const []))
            BillInfo.fromJson(b as Map<String, dynamic>),
        ],
        transactionIds: [
          for (final id in (map['transactionIds'] as List? ?? const []))
            (id as num).toInt(),
        ],
        failedCount: (map['failedCount'] as num?)?.toInt() ?? 0,
      );
      final ledgerId = (map['ledgerId'] as num?)?.toInt();
      if (ledgerId == null ||
          result.transactionIds.isEmpty ||
          result.savedBills.length != result.transactionIds.length) {
        // 数据坏了就清掉，不留垃圾。
        await prefs.remove(_pendingResultKey);
        return null;
      }
      return (result: result, ledgerId: ledgerId);
    } catch (e) {
      logger.warning('AutoBilling', '读取暂存记账结果失败: $e');
      return null;
    }
  }

  Future<void> _clearPendingResult() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pendingResultKey);
    } catch (_) {}
  }

  /// 通知点击处理中的全局互斥。
  ///
  /// AutoBillingService 在截图监听/图片分享/AppLink 三处各建一个实例，它们
  /// 都会注册通知回调、也都会读启动详情 —— 不加锁的话冷启动会连着弹 3 张
  /// 结果卡（现场日志：通知启动详情打了 3 行）。
  static bool _tapHandling = false;

  /// 用户点了记账结果通知（前台/后台切回/冷启动）：等 Navigator 就绪后弹结果卡。
  ///
  /// 冷启动时 splash + 数据库初始化常超过几秒，这里最多等 15 秒
  /// （25 × 600ms）；等不到就**保留**暂存，下次再弹。
  Future<void> _handleResultNotificationTap() async {
    if (_tapHandling) return;
    _tapHandling = true;
    try {
      final pending = await _peekPendingResult();
      if (pending == null) {
        logger.info('AutoBilling', '点通知：无暂存结果（可能已弹过或已被清理）');
        return;
      }
      BuildContext? ctx;
      for (var i = 0; i < 25; i++) {
        ctx = globalNavigatorKey.currentContext;
        if (ctx != null && ctx.mounted) break;
        await Future.delayed(const Duration(milliseconds: 600));
      }
      if (ctx == null || !ctx.mounted) {
        logger.warning('AutoBilling', '点通知弹卡失败: 导航 15s 内未就绪（暂存保留）');
        return;
      }
      logger.info('AutoBilling', '点通知弹结果卡',
          '成功=${pending.result.savedCount} ledger=${pending.ledgerId}');
      await showImageBillingResultSheet(ctx,
          result: pending.result, ledgerId: pending.ledgerId);
      // 弹卡流程走完（用户关掉）再清，保证异常中断时数据还在。
      await _clearPendingResult();
    } finally {
      _tapHandling = false;
    }
  }

  /// 解析当前账本 ID(Provider → SharedPreferences → 数据库默认)。
  Future<int?> _resolveLedgerId() async {
    try {
      final id = _container.read(currentLedgerIdProvider);
      return id;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    final fromPrefs = prefs.getInt(_ledgerIdKey);
    if (fromPrefs != null) return fromPrefs;
    final repo = _container.read(repositoryProvider);
    final ledgers = await repo.getAllLedgers();
    if (ledgers.isEmpty) return null;
    final fallback = ledgers.first.id;
    await prefs.setInt(_ledgerIdKey, fallback);
    return fallback;
  }

  /// 初始化通知
  Future<void> _initNotifications() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings();

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    // 同 _showNotification:通知子系统任何异常都不允许影响记账主流程
    try {
      await _notificationsPlugin.initialize(
        initSettings,
        // 用户点通知（App 在后台被点击唤醒）时触发：结果通知带了
        // [_resultPayload] payload，命中就弹结果卡。
        onDidReceiveNotificationResponse: (resp) {
          logger.info('AutoBilling', '收到通知点击', 'payload=${resp.payload}');
          if (resp.payload == _resultPayload) {
            unawaited(_handleResultNotificationTap());
          }
        },
      );
      // 冷启动：用户从通知点进来时 App 进程是新起的，上面的回调不会触发，
      // 启动详情里带着那条通知的 payload —— 同样命中就弹卡（弹卡函数内部
      // 会等 Navigator 就绪）。
      final launch =
          await _notificationsPlugin.getNotificationAppLaunchDetails();
      final payload = launch?.notificationResponse?.payload;
      logger.info('AutoBilling', '通知启动详情',
          'launched=${launch?.didNotificationLaunchApp} payload=$payload');
      if (launch?.didNotificationLaunchApp == true &&
          payload == _resultPayload) {
        // 不等 Navigator：_handleResultNotificationTap 内部会轮询等就绪。
        unawaited(_handleResultNotificationTap());
      }
    } catch (e) {
      logger.warning('AutoBilling', '通知初始化失败(仅影响进度通知,不影响记账): $e');
    }
  }

  /// 加载已处理的截图列表
  Future<void> _loadProcessedScreenshots() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_processedScreenshotsKey) ?? [];
    _processedPaths.addAll(list);

    // 只保留最近N个，避免内存占用过大
    if (_processedPaths.length > AutoBillingConfig.maxProcessedCache) {
      final toRemove =
          _processedPaths.length - AutoBillingConfig.maxProcessedCache;
      _processedPaths.removeAll(_processedPaths.take(toRemove));
      await _saveProcessedScreenshots();
      logger.debug('AutoBilling', '清理已处理缓存',
          '移除=$toRemove, 保留=${AutoBillingConfig.maxProcessedCache}');
    }
  }

  /// 保存已处理的截图列表
  Future<void> _saveProcessedScreenshots() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        _processedScreenshotsKey, _processedPaths.toList());
  }

  /// 标记截图已处理
  Future<void> _markAsProcessed(String path) async {
    _processedPaths.add(path);
    await _saveProcessedScreenshots();
  }

  /// 检查截图是否已处理
  bool _isProcessed(String path) {
    return _processedPaths.contains(path);
  }

  /// 核心：处理截图并自动记账
  /// [imagePath] 截图文件路径
  /// [recognitionImagePath] 可选的识别副本路径，附件仍保存 [imagePath]。
  /// [showNotification] 是否显示通知（默认true）
  /// 返回：交易记录ID，失败返回null
  Future<int?> processScreenshot(
    String imagePath, {
    String? recognitionImagePath,
    bool showNotification = true,
  }) async {
    final totalStartTime = DateTime.now().millisecondsSinceEpoch;
    print('📸 [AutoBilling] 开始处理截图: $imagePath');
    logger.info('AutoBilling', '开始处理截图', imagePath);

    // 防重复处理: 已处理过的跳过
    if (_isProcessed(imagePath)) {
      print('⚠️ [AutoBilling] 截图已处理过，跳过');
      logger.warning('AutoBilling', '截图已处理过，跳过', imagePath);
      return null;
    }

    // 防重复处理: 配置时间窗口内相同路径只处理一次
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastProcessedPath == imagePath &&
        (now - _lastProcessedTime) < AutoBillingConfig.duplicateCheckWindow) {
      final timeDiff = now - _lastProcessedTime;
      print('⚠️ [AutoBilling] 重复截图，跳过处理 (${timeDiff}ms前已处理)');
      logger.warning('AutoBilling', '重复截图，跳过处理', '${timeDiff}ms前已处理');
      return null;
    }

    _lastProcessedPath = imagePath;
    _lastProcessedTime = now;

    const notificationId = 1001;
    // 最终结果(成功/失败)用独立 ID,避免 iOS 把它当成对 1001 的静默更新
    const resultNotificationId = 1101;

    try {
      // 检查文件是否存在
      final file = File(imagePath);

      // 如果文件不存在,可能需要短暂等待
      // (无障碍服务直接截图时文件已就绪,ContentObserver 可能需要等待)
      if (!await file.exists()) {
        logger.info('AutoBilling', '文件尚未就绪，开始等待',
            '路径=$imagePath, 超时=${AutoBillingConfig.fileWaitTimeout}ms');

        if (showNotification) {
          final l10n =
              resolveAppLocalizations(null);
          await _showNotification(
            id: notificationId,
            title: l10n.autoBillingNotifyDetectedTitle,
            body: l10n.autoBillingNotifyWaitingFileBody,
          );
        }

        final waitStartTime = DateTime.now().millisecondsSinceEpoch;
        var waitTime = 0;
        final maxWait = AutoBillingConfig.fileWaitTimeout;

        while (waitTime < maxWait) {
          if (await file.exists() && await file.length() > 0) {
            print('✅ 文件已就绪，等待时间=${waitTime}ms');
            logger.info('AutoBilling', '文件就绪', '等待时间=${waitTime}ms');
            break;
          }
          await Future.delayed(Duration(milliseconds: AutoBillingConfig.fileCheckInterval));
          waitTime = DateTime.now().millisecondsSinceEpoch - waitStartTime;
        }

        if (!await file.exists() || await file.length() == 0) {
          logger.error('AutoBilling', '截图文件等待超时',
              '路径=$imagePath, 等待时间=${waitTime}ms, 文件存在=${await file.exists()}');
          if (showNotification) {
            final l10n =
                resolveAppLocalizations(null);
            await _showFinalNotification(
              progressId: notificationId,
              finalId: resultNotificationId,
              title: l10n.autoBillingNotifyFileUnavailableTitle,
              body: l10n.autoBillingNotifyFileUnavailableBody,
            );
          }
          return null;
        }
      } else {
        print('✅ 文件已就绪,无需等待');
        logger.debug('AutoBilling', '文件已就绪，无需等待');
      }

      // 兜底:AI vision 未配置 → 系统通知告警,引导用户去设置(后台路径无 UI
      // context,只能 push 系统通知。点击跳转由 deep link 处理,这里先不带
      // payload)
      if (!await AIProviderManager.isCapabilityConfigured(
          AICapabilityType.vision)) {
        logger.warning('AutoBilling', 'AI vision 未配置,跳过自动记账');
        if (showNotification) {
          final l10n = resolveAppLocalizations(null);
          await _showFinalNotification(
            progressId: notificationId,
            finalId: resultNotificationId,
            title: l10n.aiNotConfiguredNotificationTitle,
            body: l10n.aiNotConfiguredNotificationBody,
          );
        }
        return null;
      }

      // 更新通知：开始识别
      if (showNotification) {
        final l10n =
            resolveAppLocalizations(null);
        await _showNotification(
          id: notificationId,
          title: l10n.autoBillingNotifyRecognizingScreenshotTitle,
          body: l10n.autoBillingNotifyVisionAnalyzingBody,
        );
      }

      // AI 视觉识别 + 多笔保存(全部委托 AiBookkeeper)
      final ledgerId = await _resolveLedgerId();
      if (ledgerId == null) {
        logger.error('AutoBilling', '无可用账本');
        if (showNotification) {
          final l10n =
              resolveAppLocalizations(null);
          await _showFinalNotification(
            progressId: notificationId,
            finalId: resultNotificationId,
            title: l10n.autoBillingNotifyNoLedgerTitle,
            body: l10n.autoBillingNotifyNoLedgerBody,
          );
        }
        await _markAsProcessed(imagePath);
        return null;
      }

      final aiStartTime = DateTime.now().millisecondsSinceEpoch;
      logger.info('AutoBilling', '开始 AI 视觉识别 + 落库');

      // 识别前压图：与「相册/相机」手动入口对齐（那里走 BillingImageService）。
      //
      // 小图直接跳过：压图要走 FlutterImageCompress（platform channel），后台被
      // 系统限速/冻结时这一步会挂住，反而把整条识别拖慢（现场：后台识别很久
      // 不出结果，切到前台点一下"测试"立刻出来）。截图常见 300-500KB，直接发
      // 原图即可；超大图才压。压图失败/超时一律退回原图，绝不阻断记账。
      const skipCompressBelow = 700 * 1024;
      const compressTimeout = Duration(seconds: 3);
      BillingImageFiles? prepared;
      int originalBytes = 0;
      try {
        originalBytes = await file.length();
      } catch (_) {}
      if (recognitionImagePath == null && originalBytes > skipCompressBelow) {
        final compressStart = DateTime.now().millisecondsSinceEpoch;
        try {
          prepared = await BillingImageService()
              .prepare(file, keepOriginal: true)
              .timeout(compressTimeout);
          logger.info(
              'AutoBilling',
              '识别图已压缩',
              '原=${originalBytes}B 压缩后=${await prepared.recognition.length()}B '
                  '耗时=${DateTime.now().millisecondsSinceEpoch - compressStart}ms');
        } catch (e) {
          logger.warning(
              'AutoBilling',
              '识别图压缩失败/超时，改用原图',
              '耗时=${DateTime.now().millisecondsSinceEpoch - compressStart}ms, err=$e');
          prepared = null;
        }
      } else if (recognitionImagePath == null) {
        logger.info('AutoBilling', '识别图较小，跳过压图', '大小=${originalBytes}B');
      }

      final autoAddAttachment =
          _container.read(smartBillingAutoAttachmentProvider);
      BookkeepingResult result;
      try {
        result = await _container.read(aiBookkeeperProvider).fromImage(
          image: prepared?.recognition ??
              (recognitionImagePath == null ? file : File(recognitionImagePath)),
          ledgerId: ledgerId,
          billGuard: PromptBuilder.billGuardForImage,
          billingTypes: const [
            TagSeedService.billingTypeImage,
            TagSeedService.billingTypeAi,
          ],
          l10n: resolveAppLocalizations(null),
          // 多笔截图(罕见,但 AI 可能识别出一张账单页里的多笔)时,每笔都挂
          // 同一张原图,与相册路径行为对齐。
          //
          // 走 urgent 模式:跳过 FlutterImageCompress(platform channel,后台冻
          // 结时会卡)和 _getImageInfo,用 sync File.copy 几十 ms 内完成。
          // 这样 attachment 在 perform() return 前就写完,不依赖用户开 app。
          onSaved: autoAddAttachment
              ? (txId, _) async {
                  try {
                    final attachmentService =
                        _container.read(attachmentServiceProvider);
                    await attachmentService.saveAttachment(
                      transactionId: txId,
                      sourceFile: file,
                      index: 0,
                      urgent: true,
                    );
                    _container
                        .read(attachmentListRefreshProvider.notifier)
                        .state++;
                  } catch (e, st) {
                    logger.error('AutoBilling', '保存截图附件失败', e, st);
                  }
                }
              : null,
        );
      } finally {
        // 压缩用的临时目录用完即删（附件存的是原图 file，不受影响）。
        await prepared?.dispose();
      }

      final aiElapsed = DateTime.now().millisecondsSinceEpoch - aiStartTime;
      logger.info('AutoBilling', 'AI 识别 + 落库完成',
          '耗时=${aiElapsed}ms, 成功=${result.savedCount} 笔, 失败=${result.failedCount}');

      // 不管成败,这张截图都不再处理
      await _markAsProcessed(imagePath);

      if (!result.success) {
        if (showNotification) {
          final l10n =
              resolveAppLocalizations(null);
          // failedCount>0:提取到账单但入库失败(真·错误);否则=AI 判定不是账单
          final isNoBill = result.failedCount == 0;
          await _showFinalNotification(
            progressId: notificationId,
            finalId: resultNotificationId,
            title: isNoBill
                ? l10n.autoBillingNotifyNoBillTitle
                : l10n.autoBillingNotifyRecognizeFailedTitle,
            body: isNoBill
                ? l10n.autoBillingNotifyNoBillBody
                : l10n.autoBillingNotifyRecognizeFailedBody,
          );
        }
        return null;
      }

      _container.read(statsRefreshProvider.notifier).state++;
      await PostProcessor.runC(_container, ledgerId: ledgerId, tags: true);

      // 结果卡：手动相册/相机入口早就有，自动截图这条链路以前只发通知，
      // 用户回到 App 根本看不出刚才记了哪几笔。只在 App 前台时直接弹 ——
      // 后台（锁屏/别的应用）里突然跳一个弹层会打断人，那种场景只发通知，
      // 用户点通知回 App 时由通知回调弹卡。
      final isForeground =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (showNotification) {
        final l10n = resolveAppLocalizations(null);
        // 后台成功（不论单笔多笔）：先暂存结果再发通知，通知带 payload。
        // 单笔以前不带 payload，导致"点通知只打开 App、看不到结果"（现场
        // 4.34：成功=1 笔，点通知无反应）—— 单笔同样需要能核对/撤销。
        // 前台已在下面直接弹卡，不暂存，避免以后点旧通知重复弹。
        if (!isForeground) {
          await _savePendingResult(result, ledgerId);
        }
        await _showFinalNotification(
          progressId: notificationId,
          finalId: resultNotificationId,
          title: _successTitle(result, l10n),
          body: _successBody(result, l10n),
          payload: isForeground ? null : _resultPayload,
        );
      }
      logger.info('AutoBilling', '自动记账成功',
          'ids=${result.transactionIds}, 总金额=${result.totalAbsAmount}, 前台=$isForeground');
      if (result.savedCount > 1 && isForeground) {
        final ctx = globalNavigatorKey.currentContext;
        if (ctx != null) {
          unawaited(showImageBillingResultSheet(ctx,
              result: result, ledgerId: ledgerId));
        }
      }
      return result.firstTransactionId;
    } catch (e, stackTrace) {
      print('❌ 处理截图失败: $e');
      logger.error('AutoBilling', '处理截图失败', {
        'path': imagePath,
        'error': e.toString(),
        'stage': '未知阶段',
      }, stackTrace);
      if (showNotification) {
        try {
          final l10n =
              resolveAppLocalizations(null);
          await _showFinalNotification(
            progressId: notificationId,
            finalId: resultNotificationId,
            title: l10n.autoBillingNotifyRecognizeFailedTitle,
            body: l10n.autoBillingNotifyRecognizeFailedBody,
          );
        } catch (_) {}
      }
      return null;
    } finally {
      final totalElapsed =
          DateTime.now().millisecondsSinceEpoch - totalStartTime;
      print('⏱️ [性能] 整个流程完成, 总耗时=${totalElapsed}ms');
    }
  }

  /// 核心：直接处理文本并自动记账(快捷指令推荐方式)
  /// [text] 快捷指令传递的识别文本
  /// [showNotification] 是否显示通知（默认true）
  /// 返回：交易记录ID，失败返回null
  Future<int?> processText(
    String text, {
    bool showNotification = true,
  }) async {
    final totalStartTime = DateTime.now().millisecondsSinceEpoch;
    print('📝 [AutoBilling] 开始处理文本: $text');

    try {
      const notificationId = 1002;
      const resultNotificationId = 1102;
      final l10n = resolveAppLocalizations(null);

      // 兜底:AI text 未配置 → 系统通知,引导用户去配置
      if (!await AIProviderManager.isCapabilityConfigured(
          AICapabilityType.text)) {
        logger.warning('AutoBilling', 'AI text 未配置,跳过文本记账');
        if (showNotification) {
          await _showNotification(
            id: notificationId,
            title: l10n.aiNotConfiguredNotificationTitle,
            body: l10n.aiNotConfiguredNotificationBody,
          );
        }
        return null;
      }

      // 显示"正在识别"通知
      if (showNotification) {
        await _showNotification(
          id: notificationId,
          title: l10n.autoBillingNotifyRecognizingTextTitle,
          body: l10n.autoBillingNotifyTextAnalyzingBody,
        );
      }

      // AI 文本提取 + 多笔保存(全部委托 AiBookkeeper)
      final ledgerId = await _resolveLedgerId();
      if (ledgerId == null) {
        if (showNotification) {
          await _showFinalNotification(
            progressId: notificationId,
            finalId: resultNotificationId,
            title: l10n.autoBillingNotifyNoLedgerTitle,
            body: l10n.autoBillingNotifyNoLedgerBody,
          );
        }
        return null;
      }

      final result = await _container.read(aiBookkeeperProvider).fromText(
        text: text,
        ledgerId: ledgerId,
        billingTypes: const [
          TagSeedService.billingTypeImage, // 通知文本场景沿用 image 标签习惯
          TagSeedService.billingTypeAi,
        ],
        l10n: l10n,
      );

      if (!result.success) {
        if (showNotification) {
          await _showFinalNotification(
            progressId: notificationId,
            finalId: resultNotificationId,
            title: l10n.autoBillingNotifyRecognizeFailedTitle,
            body: l10n.autoBillingNotifyNoAmountBody,
          );
        }
        return null;
      }

      _container.read(statsRefreshProvider.notifier).state++;
      await PostProcessor.runC(_container, ledgerId: ledgerId, tags: true);

      if (showNotification) {
        await _showFinalNotification(
          progressId: notificationId,
          finalId: resultNotificationId,
          title: _successTitle(result, l10n),
          body: _successBody(result, l10n),
        );
      }
      return result.firstTransactionId;
    } catch (e) {
      logger.error('AutoBilling', '文本处理失败', e);
      if (showNotification) {
        final l10n =
            resolveAppLocalizations(null);
        await _showNotification(
          id: 1002,
          title: l10n.autoBillingNotifyProcessFailedTitle,
          body: l10n.autoBillingNotifyProcessFailedBody(e.toString()),
        );
      }
      return null;
    } finally {
      final totalElapsed =
          DateTime.now().millisecondsSinceEpoch - totalStartTime;
      logger.debug('AutoBilling', '文本处理完成', '总耗时=${totalElapsed}ms');
    }
  }

  /// 通知标题统一格式
  String _successTitle(BookkeepingResult result, AppLocalizations l10n) {
    if (result.isMulti) {
      return l10n.autoBillingNotifySuccessMultiTitle(result.savedCount);
    }
    return l10n.autoBillingNotifySuccessSingleTitle(
        result.totalAbsAmount.toStringAsFixed(2));
  }

  /// 通知正文统一格式
  String _successBody(BookkeepingResult result, AppLocalizations l10n) {
    if (result.isMulti) {
      return l10n.autoBillingNotifySuccessMultiBody(
          result.totalAbsAmount.toStringAsFixed(2));
    }
    final note = result.firstBill?.note;
    return (note != null && note.isNotEmpty)
        ? l10n.autoBillingNotifySuccessSingleBodyNote(note)
        : l10n.autoBillingNotifySuccessSingleBodyDefault;
  }

  /// 显示通知。
  ///
  /// 通知失败**绝不向外抛**:通知只是进度提示,记账主流程不能因它中断。
  /// iOS 27 起对未授权通知的应用调 show() 会抛 PlatformException(Error 2003,
  /// "Source is not authorized"),而 iOS ≤26 同场景是静默不弹 —— 不隔离的话
  /// 截图还没进 AI 识别就在"开始识别"通知处整链失败(#322)。
  Future<void> _showNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    final l10n = resolveAppLocalizations(null);
    // 显式确保渠道存在并刷新本地化名字/描述(缺失时创建,已存在时刷新,
    // 见 notification_android._ensureChannel 注释);不能用
    // channelAction: update——渠道不存在时插件会跳过创建,通知被系统
    // 静默丢弃(全新安装首条通知丢失,QA 实测 numPostedByApp=0)。
    final androidPlugin = _notificationsPlugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    try {
      await androidPlugin?.createNotificationChannel(AndroidNotificationChannel(
        'screenshot_ocr',
        l10n.autoBillingChannelName,
        description: l10n.autoBillingChannelDescription,
        importance: Importance.high,
      ));
    } catch (e) {
      logger.warning('AutoBilling', '通知渠道创建失败(不影响记账): $e');
    }
    final androidDetails = AndroidNotificationDetails(
      'screenshot_ocr',
      l10n.autoBillingChannelName,
      channelDescription: l10n.autoBillingChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
    );

    const iosDetails = DarwinNotificationDetails();

    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    try {
      await _notificationsPlugin.show(id, title, body, details,
          payload: payload);
    } catch (e) {
      logger.warning('AutoBilling',
          '通知发送失败(未授权通知时属预期,不中断记账流程): $e');
    }
  }

  /// 显示「最终结果」通知。
  ///
  /// iOS 上,**用同一 ID 重复 `show()` 只会静默更新通知中心条目,不会重新弹
  /// banner**。所以「正在识别 → 成功/失败」如果共用 ID,用户只能看到第一条
  /// banner,直到进通知中心才看到结果。
  ///
  /// 这个方法用**新 ID** 发结果通知,iOS 把它当作新通知重新弹 banner。
  /// 不 cancel 旧的「正在识别」—— 实测在 AppIntent background-launch 状态下
  /// cancel + show 紧挨着的组合 iOS 会把它当成一次「替换」处理,banner 不弹;
  /// 留着旧的反而能保证新的作为独立通知正常弹出(旧的在结果通知出现后用户可自
  /// 行清理或自然过期)。
  Future<void> _showFinalNotification({
    required int progressId,
    required int finalId,
    required String title,
    required String body,
    String? payload,
  }) async {
    await _showNotification(
        id: finalId, title: title, body: body, payload: payload);
  }

  /// 释放资源(AI 服务无 native handle,不需要 dispose,保留方法以备后续添加)
  void dispose() {}
}
