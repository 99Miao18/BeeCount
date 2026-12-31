# 定制版合并记录（CUSTOM_MERGES）

> ⚠️ 本文档记录停在 2026-12-02（上游 `a432dcd2` #681，基线重置 `f405334` 之前），之后未再更新。现行的**覆盖点与定制清单**见 [`CUSTOM_OVERLAY.md`](CUSTOM_OVERLAY.md)；每个版本的合并进度见 `CHANGELOG.md` 与工作区 `D://DClaw//BeeCount-上游同步台账.md`。

本仓库是 [TNT-Likely/BeeCount](https://github.com/TNT-Likely/BeeCount) 的定制分支
（`custom-ledger-categories`），只改 App 端，保留对自建 BeeCount Cloud 的兼容。
所有定制都不涉及服务端，云端仍是官方 1.x 接口。

**基线**：`4fc788e`（上游 2026-11-25，feat(ai): 支持连续查账、账期复盘和记账后继续作答 #655）
**当前已合并到**：上游 `a432dcd2`（2026-12-02，洞察页自定义时间 #681），见下表。

> 别靠记忆判断「这条合没合」：跑 `python tool/custom/upstream_status.py`，它用 blob
> 内容哈希逐文件比对上游 main，输出 merged / partial / missing 三态。

---

## 一、数据库版本对照（升级前必看）

定制版与上游在迁移号上**存在错位**，合并时不能照抄上游的版本号。

| 版本 | 上游含义 | 定制版含义 |
| --- | --- | --- |
| v37 | `local_changes` 新增 6 个字段级补丁列 + 索引（#660） | 分类表新增 `ledger_id`（分类归属账本） |
| v38 | — | 取消通用分类，老分类归到最早创建的账本 |
| v39 | — | 本地「最近删除」回收站表（纯本地，不参与同步） |
| **v40** | — | **并入上游 v37 的全部列（幂等补列）** |

规则：

1. 新增迁移只准往后加号（当前最大是 40，下一个是 41）。
2. 合并上游新迁移时，先看上游号是否已被占用；被占用就整体后移到我们的下一个空号，
   并保证「从任意旧版本升上来」都能补齐（用 `_addColumnIfMissing` 幂等）。
3. 装过 v40 的包不能再回退到 v39 或更早（Drift 会因库版本高于代码版本报错）。

---

## 二、合并批次

### 第一批（2026-11-29）

| 上游提交 | 内容 | 处理方式 |
| --- | --- | --- |
| `5cb41bf1` #662 | 日志筛选、原文分享、应用内 GitHub 反馈 | 直接应用；新增 `log_export_service.dart`、`log_share_sheet.dart`、`feedback_link.dart`，原文件零冲突 |
| `e1732868` #660 | 修云端双向同步的编辑丢失与多账本补传（`local_changes` 字段级补丁、回执确认、四向用例） | 应用补丁，冲突 2 处：`db.dart`（迁移号，改并入 v40）、`local_repository.dart`（仅 import 区） |
| `861e3b8b` #665 | App 与 Cloud 双端版本兼容检测（最低 1.10.0 / 推荐 1.11.0）、升级提示 | 直接应用；新增 `cloud_version_policy.dart`、`cloud_version_notice_card.dart` |

> 顺序不能颠倒：`861e3b8b` 的补丁基于 `e1732868` 之后的树，先应用 #660 再应用 #665。
> `5cb41bf1` 早于两者，先应用最省事。

合并方式：本地 `git fetch --depth` 反复超时，改为用 GitHub API 取每个提交的 diff
（`Accept: application/vnd.github.diff`），再用 `git apply --reject` 应用，手工收掉
`.rej`。生成文件（`lib/l10n/app_localizations*.dart`、`lib/data/db.g.dart`）不参与
打补丁，由 CI 的 `flutter pub get` + `build_runner` 重新生成。

**语言包处理**：不是打补丁，而是取上游 `cddb72c8` 的 5 个 arb 作为底，再用
「定制版实际改过的键」覆盖（脚本逐语言对比基线 `4fc788e`，只覆盖真正改动的键），
最后把定制独有的键（项目、回收站、离线周期规则等）追加回去。本次上游新增
中文 175 键 / 英文 221 键；ko、ru 上游没提供那批新键，回退英文。

### 第二批（2026-11-30）

| 上游提交 | 内容 | 处理方式 |
| --- | --- | --- |
| `dd494baf` #658 | AI 4.x：按账本恢复会话、查账快照与依据、记账确认与撤销回执、分类匹配改同步 + `CategoryHierarchy` | `git apply --reject`，3 处 `.rej` 手工收；定制决策全部保留（见下） |
| `5a168c3a` #664 | 桌面小组件 4.x（8 类 14 尺寸、预览图、点击区域） | 只取 Android：`android/app/src` 整目录 + `lib/widget`（16 文件）+ 6 个无定制文件；`ios/` 一列不动 |

**#658 的定制取舍**

| 上游行为 | 我们的处理 |
| --- | --- |
| `BillCreationService._matchCategory` 改同步、父分类歧义时抛 `BillCategoryNeedsChoice` | 保留同步签名与 `hierarchy` 入参，但把我们的「剥叶子 / 归一化 / 进子树挑子类 / 唯一子类直取」重放进去；`requestCategoryChoice` 由调用方一律传 `false`（`local_agent_tools` 已改），挑不出来就落未分类 |
| `_fallbackCategoryId` 找不到「其他」时取 `categories.last` | **保持定制版：返回 null（落未分类）**，绝不把账单记到无关分类 |
| `getCategoriesByType(type)` 无账本参数 | 加可选 `ledgerId`，分类严格按账本取 |
| `AIChatService.undoTransaction` 加账本身份校验 + 事务 | 采纳，但删除走 `deleteTransactionToTrash`（回收站），`BaseRepository` 上只有这个方法 |
| `recording_save.dart` 引入 `_editExisting` 包裹（编辑时字段更新 + 标签/附件同事务） | 采纳；`TxAuthorService.markCreated/markEdited` 仍保持 `unawaited`（取云端 token 会卡保存按钮），另加分类最近使用记忆 |

**#664 的处理**

- `android/app/src`（113 文件，含预览 PNG）用 `git checkout cddb72c -- android/app/src` 整取。
- `lib/widget/**` 定制提交数为 0，直接覆盖为 4.x；`widget_manager.dart` 大幅瘦身，旧的
  `WidgetManager().updateAllWidgetsLocalized(...)` 全部换成 `updateAppWidget(ref)`
  （`app.dart`、`ledger_actions.dart`、`transaction_move.dart`、`transaction_editor_page.dart`）。
- `app.dart` 删掉 `didChangePlatformBrightness` override（4.x 由 `widget_provider` 内部处理明暗），
  `_openPageForDeepLink` 改用 `AppLinkService.mainTabForOpenPage`。
- `AndroidManifest.xml` 的 `.WidgetLocaleReceiver` 改成全限定
  `com.tntlikely.beecount.WidgetLocaleReceiver`：custom 变体 `applicationId` 带 `.dev.debug`
  后缀，相对类名在多 flavor 下解析不到 Kotlin 的 `com.tntlikely.beecount` 包。
- `ios/` 一个文件都没动，iOS 小组件仍是旧渲染器（只用 Android，暂不管）。

**语言包**：底本换成上游 `cddb72c8` 的 5 个 arb（含 #664），再把 #658 独有的键补进来
（实际为 0，全部已在 main），最后覆盖定制文案（zh 8 键、en 7 键）并追加定制独有键
（zh 40、en 42、zh_TW 28、ko 23、ru 24）。

### 定制功能补充（2026-11-30）

1. **记账页前 3 格 = 最近用过的分类**：新增
   `recording_category_recent.<ledger>.<kind>`（prefs，JSON 数组，去重、最多 8 条，
   共享账本另记 syncId），保存即写、保存即刷新；不足 3 个时用历史账目的
   `MAX(t.id)` 补齐，老用户升级后首屏不跳默认顺序。
2. **周期账单的分类只取当前账本**：`cloudRuleBookProvider` 不再直接用
   `shared-resources` 返回的分类（那是账本可访问的全集，多账本同名分类会叠成一堆），
   改走本地库 `filterCategoriesForLedger(loadLedgerPickerContext)`；本地分类都没有
   syncId 时才退回云端全集。

| `e20502e0` #661 | iOS 皮肤合集购买与全屏试穿 | 与 Android 无关，不合并 |
| `cddb72c8` #668 | iOS 付费皮肤构建开关（CI） | 与 Android 无关，不合并 |

### 第三批（2026-12-03）

| 上游提交 | 内容 | 处理方式 |
| --- | --- | --- |
| `a432dcd2` #681 | 洞察页自定义时间入口 + 按跨度自动分桶（天/月/年），打通分类下钻、AI 复盘与分享海报的日期口径 | `git apply --reject`，5 处 `.rej` 手工收（见下） |

**#681 的冲突点（4 处业务 + 3 处文案）**

| 文件 | 原因 | 处理 |
| --- | --- | --- |
| `lib/pages/main/analytics_page.dart` | 定制版在这页加了「账本切换」与页头改造，行号整体位移 | 手工补 3 处：`custom_range_dialog` 的 import、`activeCustomRange` 计算 + 塞进 `_queryKey` 元组、AI 按钮闭包里捕获并比对 `customRange` |
| `lib/pages/shared/sharing/bindings/month_summary_poster.dart` | 定制版没有 `communityMark` 参数，上下文对不上 | 手工按语义改成 `isCustom` 三分支（页头文案 / 标题 / 结余标签） |
| `lib/l10n/app_{en,zh,zh_TW}.arb` | 冲突点在 `githubHonorRewardCoCreator`（社区荣誉，我们没合），新键整块被拒 | 脚本取 `.rej` 里的 `+` 行，跳过那条不存在的键，追加到文件末尾并校验 JSON；en/zh/zh_TW 各补 39 行，三语键集一致（44 个新键） |

**生成文件照旧不打补丁**：`lib/l10n/app_localizations*.dart` 由 CI 的
`flutter build apk`（`generate: true` + `synthetic-package: false`）重新生成。
所以本地 arb 改完即可，不要去手改生成物。

**ko / ru 没有这批新键**：Flutter 会自动回退模板（英文），不影响构建。

**后续 9 条不合并**（2026-12-03 评估）：`e20502e0`/`cddb72c8`（iOS 付费皮肤、CI）、
`9636a7b9`/`cb09f44c`/`f7a26053`/`b93d63fa`/`6291ee2a`（社区皮肤、捐赠名单、荣誉体系）、
`49770f64`（暗色皮肤标签，我们隐藏了皮肤入口）、`3634c187`（Squash Merge 文档）。
理由统一：定制版剥掉了会员/皮肤/捐赠入口，这些代码进来只会增加合并面。

---

## 三、定制功能清单（上游没有的）

1. **底部第 5 个 tab 直接是记账页**，冷启动可直接进「记一笔」（`lib/app.dart`）
2. **四套内置账本模板**：蜜蜂 / 家庭 / 旅游 / 投资，新建账本时整套复制分类
   （`lib/services/data/preset_ledger_seed.dart`、`ledger_actions.dart`）
3. **本地回收站**：删除进回收站、30 天可恢复（`trash_page.dart` + v39 表）
4. **94 个彩色分类图标**与场景分组（11 支出段 / 5 收入段，彩色与单色同屏）
5. **图标尺寸规范**：彩色图标铺满容器（列表 34 / 图标选择格 36），线框图标 24；
   统一走 `CategoryIconBadge`
6. **记账页日期**在金额卡第一行「币种」右侧（紧凑布局回退详情卡）
7. **记账账户按账本记忆**（`recordingAccountMemoryKey`，键为 `账本 × 收支`）
8. **周期账单离线可建规则**，联网后由 `_adoptLocalRules` 自动交接给云端
9. **AI 记账分类候选是「父 / 子」路径**，匹配时剥父级、归一化、进子树挑子类，
   最终落「未分类」（`bill_creation_service.dart` + `prompt_builder.dart`）

---

## 四、下次合并的操作步骤

1. 取上游最新提交清单，确认与定制文件的重叠面（`git diff --name-only 基线 上游`）。
2. 用 API 下载各提交 diff，按时间顺序 `git apply --reject`，逐条收 `.rej`。
3. 迁移号按「一、」的规则后移，补幂等补列。
4. 语言包走上游 arb + 定制键覆盖的方式，不要直接打补丁。
5. 生成文件全部交给 CI 重新生成。
6. 自检：括号平衡、相对导入、5 个 arb 可解析。
7. **确认无误只 push 一次**，避免连续触发构建（该仓库曾因高频构建被 GitHub 关闭 Actions）。

---

## 五、怎么判断「上游这条合没合」

**不要靠记忆，也不要只看 `git log`** —— 定制分支是「基线 + 手工合并的上游提交」，
`git log` 看不到上游提交号，于是出现过「12-01 已经把 #660 合了，12-03 又当成待办
评估一遍」这种返工。

```bash
python tool/custom/upstream_status.py            # 最近 40 条
python tool/custom/upstream_status.py --limit 100
python tool/custom/upstream_status.py --since 2026-11-25
```

输出三态，判定依据是**内容哈希**（GitHub 给的文件 blob sha 对比我们 HEAD 里的同
路径 blob，git 的 blob sha 就是内容哈希，相等即「这段改动已在树里」）：

| 状态 | 含义 | 该怎么做 |
| --- | --- | --- |
| `merged` | 该提交改的每个文件内容都与上游一致 | 已合，**别再评估** |
| `partial` | 合过，但被定制改回去了 / 我们在同文件上有别的改动 | 已合，看本文件对应批次的「定制取舍」 |
| `missing` | 一个文件都对不上 | 真没合；先看本文件有没有「不合并」的决定，再评估 |

Token 走 `git credential fill`（与推送脚本同一套），只读；本机 git 协议 SSL 不通，
脚本全部走 `https://api.github.com`，不需要 `git fetch`，也不需要 upstream remote。

**每次都记一笔**：合完在本文件「二、合并批次」追加一行（上游 sha、PR 号、内容、
冲突处理），并在该批次里写清「定制取舍」—— 半年后回来看的是这张表，不是提交历史。
