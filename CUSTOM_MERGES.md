# 定制版合并记录（CUSTOM_MERGES）

本仓库是 [TNT-Likely/BeeCount](https://github.com/TNT-Likely/BeeCount) 的定制分支
（`custom-ledger-categories`），只改 App 端，保留对自建 BeeCount Cloud 的兼容。
所有定制都不涉及服务端，云端仍是官方 1.x 接口。

**基线**：`4fc788e`（上游 2026-11-25，feat(ai): 支持连续查账、账期复盘和记账后继续作答 #655）
**当前已合并到**：上游 `cddb72c8`（2026-11-28）的部分提交，见下表。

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

### 待办（第二批，未合并）

| 上游提交 | 内容 | 备注 |
| --- | --- | --- |
| `dd494baf` #658 | AI 4.x 重构：按账本恢复会话、查账明细、记账确认与撤销；`_matchCategory` 改为同步 + `CategoryHierarchy` | 与我们的「父 / 子」路径候选耦合最重；**决策：保留「落未分类」，不启用上游的父分类歧义选择弹层** |
| `5a168c3a` #664 | 桌面小组件 4.x | 只取 Android 侧（`android/` + `lib/widget`），`ios/BeeCountWidget` 整目录还原；新增 receiver 必须改成全限定类名（我们的 `applicationId` 带 `.dev.debug` 后缀） |
| `e20502e0` #661 | iOS 皮肤合集购买与全屏试穿 | 与 Android 无关，不合并 |
| `cddb72c8` #668 | iOS 付费皮肤构建开关（CI） | 与 Android 无关，不合并 |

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
