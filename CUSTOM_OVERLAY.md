# 99账本 · 覆盖点与定制清单

> 仓库位置：`CUSTOM_OVERLAY.md`（工作区副本：`D://DClaw//99账本-覆盖点与定制清单.md`）

> **用途**：当策略切换为「**上游代码照单全收，不裁切；不想要的功能只做覆盖（默认关 / 隐藏入口）**」时，每次合并上游照这张表逐项核对。
> **当前策略（4.68.0+68，2026-12-31）**：仍是「按需合并 + 裁剪」，尚未切换；本表同时记录每个覆盖点在当前做法下的状态。
> **关联文档**：`BeeCount-上游同步台账.md`（合了什么）、`BeeCount-待办-2026-12-02.md`（每版点验/四十九节）、`BeeCount/CUSTOM_MERGES.md`（旧合并记录，内容停在 #681，已过时）。

---

## 使用方式（每次同步）

1. 拉上游最新提交清单，判断是否触及本表任一「覆盖点」或「定制侵入点」。
2. 按前面讨论的策略二选一：
   - **按需合并**（现状）：只要的提交，不要的直接不引入；
   - **全收 + 覆盖**（目标态）：全部合入，按下表把不要的「关掉/藏起来」。
3. 构建前逐行核对「覆盖动作」；装机后按「验证点」点验。
4. 改完回填本表「状态/日期」+ 台账 + 待办。

---

## 一、覆盖点清单（上游有代码，但我们要「关掉 / 藏起来」）

| # | 功能（上游出处） | 上游默认表现 | 我们要的效果（覆盖动作） | 上游涉及位置 | 当前状态（4.68 裁剪式） | 全收后的覆盖做法 | 验证点 |
|---|---|---|---|---|---|---|---|
| 1 | **本机模型 / 端侧 AI**（#757 含本机、#773 魔搭镜像、#792 端侧、#804–806、#812 场景路由与诊断） | AI 设置/服务商列表有「本机」卡与模型下载页（Qwen3.5 2B / SenseVoice）；识别可走本机；APK 含 native 推理库 | 入口隐藏或永远「不可用」，不下载模型、不触发端侧推理；AI 功能全走云端服务商 | `lib/ai/local/*`（`on_device_model` / `native_local_model` / `native_local_speech` / `on_device_text` / `on_device_vision` / `model_download_source`）、`lib/pages/ai/providers/on_device_model_page.dart`、`lib/pages/ai/providers/bindings/ai_provider_catalog.dart`、`lib/pages/ai/settings/bindings/ai_settings_capabilities.dart`、`lib/pages/ai/bindings/ai_scene_picker_sheet.dart`（#812 新增）、`lib/ai/providers/ai_provider_factory.dart`｜`ai_provider_manager.dart`（isOnDevice 分支）、`lib/providers/ai_config_providers.dart`、`pubspec.yaml`（ffi）、`android/app/build.gradle`（local_ai 原生块） | **裁剪**：删 `on_device_model_page.dart`、`native_local_model.dart`、`native_local_speech.dart`、`model_download_source.dart`；`lib/ai/local/` 只留 3 个占位（永远 unavailable）；无 ffi、无 local_ai gradle 块；服务商只留云端 | 代码全留；入口不显示（服务商卡 / 下载页 / 设置本机状态行）；**要控体积就只去掉 `android/app/build.gradle` 的 local_ai 块 + `pubspec.yaml` 的 ffi**（Dart 侧留占位或让 phase 恒 unavailable） | AI 服务商列表无「本机」；无法下载模型；识别全走云端；APK 无 `liblocal_ai.so`（若禁打包）；设置里无本机状态/校验入口 |
| 2 | **VoxPop 问卷 / 投票（poll）**（上游固有；#770 已删「打开计数上报」） | 首页顶部问卷横幅、我的页问卷入口、poll WebView 页；冷启动/回前台拉取 poll；旧版还上报打开计数 | 不显示横幅与入口、不请求 poll 接口、不上报打开计数 | `lib/services/polls/*`、`lib/providers/voxpop_poll_providers.dart`、`lib/pages/settings/poll_webview_page.dart`、`home_reminders.dart`（`onPoll`/`bannerPoll`）、`mine_page.dart`、`app.dart`（`loadCached` / `refreshIfNeeded`） | 基线后**未引入**（无 poll 代码） | 不渲染横幅（`home_reminders` 不传/不显示 `bannerPoll`）、我的页不显示入口、`app.dart` 不调用 `refreshIfNeeded`；或让 `voxPopPollStateProvider` 恒空 | 首页无问卷横幅；我的页无问卷入口；日志无 poll 请求；本地无 `voxpop_activity_*` 写入 |
| 3 | **App 更新提醒**（#747，未合） | 首页「有新版本」横幅（`AppUpdateOffer`）、下载确认与安装弹窗、回前台静默检查新版本 | 自建渠道自签名，关掉自动检查与所有更新提醒 | `lib/providers/app_update_providers.dart`、`lib/services/system/update_service.dart`、`lib/services/update/*`、`home_reminders.dart`（`onUpdate`/`updateOffer`）、`mine_page.dart`、`app.dart`、`home_page.dart`（`_openAppUpdate`） | 未合（无 `app_update_providers`；`update_service.dart` 为旧版，无首页入口） | 不调用 `refreshIfEligible()`；`home_reminders` 的 `onUpdate` 传 null；`mine_page` 不显示更新入口 | 首页无更新横幅；无「发现新版本」弹窗；不会提示安装官方包 |
| 4 | **社区荣誉 / 社区档案 / 帖子印章**（#827、社区系列、#681 communityMark） | 年度/分享海报盖社区印章；社区荣誉档案经 BeeCount Cloud 双端同步；我的页/设置社区入口 | 不显示印章与入口、不调用社区接口（自建云 1.13.0 无这些接口） | `lib/pages/*/widgets/community_honor_widgets.dart`（#827）、`githubCommunityProvider`、`annual_report_page.dart`（`communityMark`）、`packages/beecount_business_ui/.../share_card.dart`・`receipt_components.dart`（`communityMark`）、个人页入口 | 未合 #827；4.67 特意保留「无 communityMark」的年度页；无社区荣誉文件 | `communityMark` 传 null / 保持未绑定态；不显示社区入口；不触发社区同步 | 年度海报、分享海报无印章；「我的」无社区荣誉；同步不报社区接口错误 |
| 5 | **信用卡账单 / 账单日规则**（旧功能，4.58 合 #777 时删） | 信用卡账户设置账单日/还款日、按周期自动生成账单流水与账单横幅 | 不启用账单/账单日规则：信用账户按普通账户流水统计 | `CreditCardBillingRuleStore`（旧）、账户编辑/详情里的账单日/还款日入口、设置里的规则入口（若有） | **已删**（4.58 起无 `CreditCardBillingRuleStore`、`creditStatementBanner`） | 合入代码后隐藏/禁止这些入口，或保留字段只展示不启用 | 信用账户不出现账单/账单日入口；不自动生成账单流水；统计正常 |
| 6 | **分类排序 #720**（只取过回顶） | 分类排序（自定义 / 按笔数 / 最近使用）+ 云端外观同步 | 保持我们的「最近使用 + 频次」定制排序，不用上游排序 | 分类管理/选择器排序逻辑、云端外观同步字段 | 未合排序部分；回顶已摘（4.63） | 排序默认走我们的规则；云端外观同步不启用 | 分类列表/选择器顺序仍为最近使用+频次 |
| 7 | **桌面小组件优化 #783** | 新版小组件视觉层次、添加预览页 | 不需要（无覆盖动作，纯外观） | `lib/widget/*`、`android/.../widget` | 未合（保持旧小组件） | 无需覆盖 | — |
| 8 | **推广型入口**（#796 曦纪推荐/产品截图/内测指引；社区皮肤、捐赠支持者名单、会员/付费皮肤等） | 我的页/设置/首页出现推荐位、捐赠名单、付费皮肤购买入口 | 不显示这些入口 | 我的页/设置/个人页对应区块、`docs/donate/supporters.json`、`assets/community_skins/` | 均未合 | 入口隐藏或默认关闭 | 我的/设置无推荐位、无捐赠/付费皮肤购买入口 |
| 9 | **打开计数上报（voxpop activity）** | 冷启动/回前台记录本地打开次数并匿名上报 | 不上报 | 旧 `lib/services/polls/voxpop_activity_store.dart`（上游 #770 已删） | 4.68 已合 #770 适用部分；本地无此模块 | 全收上游最新即天然没有；只需确认无 `voxpop_activity_*` 残留键 | 本地无 `voxpop_activity_*` 键 |

### 集成注意点（不是覆盖，但全收时要检查）

| 点 | 说明 |
|---|---|
| 首屏公告只留一条 | 年度回顾邀请（`AnnualInvitation`）的 `blocked` 条件要涵盖 `bannerPoll` / `updateOffer`；若 poll/更新横幅被关掉，则只剩纯年度邀请 |
| AI 默认开关 | 上游 #770 之后 `aiAssistantEnabledProvider` / 首页 AI 入口默认 `false`（与我们 4.68 一致）——需保持一致，若上游改回 `true` 则列为覆盖点 |
| 云端推荐版本 | `kRecommendedCloudVersion = '1.13.0'`（#789 已合，与 NAS 1.13.0 一致）；NAS 升级时要同步改这里 |

---

## 二、定制清单（上游没有的；按「能否模块化」分两类）

### A. 可模块化（新增功能/入口/配置，尽量不碰上游内部逻辑）

| # | 定制 | 内容 / 关键文件 | 回归点 |
|---|---|---|---|
| A1 | 底部第 5 个 tab = 记账页、冷启动直达 | `lib/app.dart`、`kRecordingTabIndex`；底部导航扩展 | 启动落在记账 tab；tab 切换正常 |
| A2 | 四套内置账本模板（蜜蜂/家庭/旅游/投资） | `lib/services/data/preset_ledger_seed.dart`、`ledger_actions.dart` | 新建账本可选模板并整套复制分类 |
| A3 | 本地回收站（30 天可恢复） | `trash_page.dart` + 回收站表；删除走 `deleteTransactionToTrash` | 删明细→回收站→可恢复/彻底删除 |
| A4 | 94 个彩色分类图标 + 场景分组 + 图标尺寸规范 | `CategoryIconBadge`、图标资源与选择器 | 图标选择、列表/金额卡图标大小 |
| A5 | 记账页细节 | 日期放金额卡币种行右侧（紧凑布局回退）；账户按账本记忆；分类最近使用记忆（`recording_category_recent.<ledger>.<kind>`） | 记账页日期/账户/最近分类 |
| A6 | 周期账单离线可建规则 | 本地规则表 + 联网 `_adoptLocalRules` 交接云端 | 断网建规则→联网后同步 |
| A7 | 项目标签去编码前缀显示 | `ProjectTags.displayName`（周期账单、详情等） | 周期账单标签显示不带前缀 |
| A8 | 自建云接入 | local-login 免密 + `X-Mylife-Client-Key`、退出登录清凭证、`cloudErrorText` | 自建云登录/退出/同步 |
| A9 | 图片多笔结果卡 | `showImageBillingResultSheet`、`_openThisBatch`（多草稿时弹出，可编辑/撤销） | 相册多张→识别多笔→结果卡 |
| A10 | AI 分类编号方案 | `bill_creation_service.dart` + `prompt_builder.dart`（「父 / 子」编号候选，剥父级/进子树/落未分类） | AI 记账分类命中/未分类 |
| A11 | AI 任务中心与队列（#757 裁剪版） | 任务队列/任务中心/待确认区/首页状态条/通知；无本机模型 | 单图/语音/分享/截图走队列；计数一致 |
| A12 | 命名与渠道 | App 名「99账本」、包名/签名/CI 工作流 | 关于页版本名；覆盖安装保留数据 |

### B. 必须改上游内部（侵入点——合并时最容易冲突）

| # | 定制 | 改了什么 | 关键文件 |
|---|---|---|---|
| B1 | 分类严格按账本归属 | `categories.ledger_id`、`getCategoriesByType(..., ledgerId:)`、`CategoryHierarchy.forLedger`、分类选择器按账本过滤、分类预算按账本取 | `db.dart`、`category_hierarchy.dart`、`category_picker.dart`、`category_selector_dialog.dart`、`budget_editor_actions.dart` |
| B2 | 共享账本镜像 | Editor 用 `SharedLedgerCategories` 镜像；`shared history_hydrated_at`（DB v41）；共享账户 hidden/exclude_from_total 镜像 | `shared_ledger_providers.dart`、`db.dart` |
| B3 | 分类弹层 UI 定制 | 「更多分类」1.25x；一级→二级弹层：一级独占一行「未细分」+ 二级两列、1.35x、图标同比放大 | `recording_category_section.dart`、`subcategory_grid.dart`、`recording_components.dart`、`category_picker.dart` |
| B4 | 保存后首页回顶 | `homeScrollToTopProvider` + 列表 `keepPosition`；内嵌 tab / 独立路由两条路径 | `transaction_editor_page.dart`、`transaction_list.dart`、`home_scroll_to_top_provider`（按实际名） |
| B5 | 无信用卡账单/账单日规则 | 4.58 删除相关 Store 与横幅，随 #777 账户体系合并 | 账户详情/编辑、`account_detail_*`、`overview/*` |
| B6 | 资产页 4 分组折叠 | `_buildAccountGroupSections` / `AccountGroupSectionBinding` | `account_overview.dart`、`account_sections.dart` |
| B7 | AI 任务计数一致 | 首页/我的/智能记账统一 `anomalyCount`（失败+无账单） | `ai_task_providers.dart`、`home_reminders.dart`、`mine_page.dart`、`smart_billing_entries.dart` |
| B8 | 年度报告分类图标字形 | 保留 `CategoryIconGlyph`（上游是 `CategoryService.getCategoryIcon`） | `annual/widgets/annual_report_sections.dart` |
| B9 | DB schema 定制版本 | 定制 v40–v44（见下节） | `lib/data/db.dart` |
| B10 | 年度回顾邀请集成（4.67） | `AnnualInvitation` + `AnnualReminder`（上游 #797）；`blocked` 条件与我们的 AI 条/云提示共存 | `home_reminders.dart`、`annual_reminder.dart` |
| B11 | AI 默认关闭 / 隐私同意 | `aiAssistantEnabledProvider ?? false`、首页 AI 入口 `?? false`、配置导入尊重 AI 隐私同意（4.68，与上游 #770 后一致） | `ui_state_providers.dart`、`home_header.dart`、`config_export_service.dart` |

### 合并热点文件（最容易冲突，改前先查定制）

`lib/pages/main/home/widgets/home_reminders.dart` · `lib/pages/main/home_page.dart` · `home_header.dart` · `lib/pages/main/mine_page.dart` · `lib/app.dart`、`lib/main.dart` · `lib/pages/ai/**`（#812 后变化最大）· `lib/pages/account/**`（#777 后）· `lib/pages/report/annual_report_page.dart` + `annual/widgets/annual_report_sections.dart` · `lib/pages/shared/selectors/category_selector_dialog.dart` · `lib/data/db.dart`（迁移号）· `lib/l10n/*.arb`（键级合并）· `lib/services/export/config_export_service.dart` · `packages/beecount_business_ui/**`

---

## 三、已冻结的决定（不做 / 不要）

- 不做**本机模型**（全部走云端 AI）
- 不做 **#783 桌面小组件优化**
- 不做 **#720 分类排序**（只摘回顶）
- 不做 **信用卡账单/账单日规则**
- 不引入 **VoxPop 问卷 / 打开计数**
- 不引入 **App 更新提醒**（自建渠道）
- 不引入 **社区荣誉/社区皮肤/捐赠名单/会员付费皮肤/曦纪推荐** 等推广内容
- 不拆分「服务商目录+思考控制」（若做 #812 就整体合）

---

## 四、DB schema 与迁移号规则（摘要）

| 定制版 | 上游版 | 含义 |
|---|---|---|
| v37 | v37 并入 v40 | 定制：分类表 `ledger_id` |
| v38 | — | 取消通用分类，老分类归最早创建的账本 |
| v39 | — | 本地回收站表 |
| **v40** | 上游 v37 全并入 | 幂等补列 |
| **v41** | — | 共享账本 `history_hydrated_at` |
| **v42** | 上游并入（#777） | 账户体系 `exclude_from_total` / `hidden` / legacy notices |
| **v43** | 上游并入（#721） | `recurring_transactions.tag_sync_ids_json` |
| **v44** | 上游并入（#757） | `ai_recognition_tasks` / `ai_recognition_drafts` + 3 索引 |

规则：新增迁移只往后加；合并上游新迁移先看号是否被占，被占后移到下一个空号；迁移必须幂等（`_addColumnIfMissing`）；装过 v44 的包不能降级；`db.g.dart` 交 CI 重新生成。

---

## 五、什么时候切「全收 + 覆盖」

满足任一条件就考虑把策略从「按需合并」切到「全收代码 + 覆盖点」：
- 一轮里想要的提交占比 > 2/3（目前 25/62 ≈ 40%，且剩下多为文档/triage）
- 某次大提交要手工裁剪的地方 > 10 处（#812 是 6–8 处）
- 连续两个版本都在重复裁同一块（例如本机模型/poll）

切换时先把本表「全收后的覆盖做法」逐行落实并过一遍验证点；`pubspec`/gradle/资源需一次性对齐（ffi、gradle local_ai 块、`assets/icons/ai/` 等）。

---

## 六、变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-12-31 | 4.68.0+68 | 初版：覆盖点 9 项 + 集成注意点 3 项；定制清单 A12/B11；冻结决定 8 条 |
| 2027-01-01 | 4.68.0+68 | 文档入库 `CUSTOM_OVERLAY.md`；`CUSTOM_MERGES.md` 标注过时；workflow 对纯 `*.md` 推送跳过构建 |
