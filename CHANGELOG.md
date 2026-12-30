# 更新记录

版本号规则：`4.<APK 序号>.0+<APK 序号>`，每出一次包把序号 +1。装完后可在「设置 → 关于」核对，文件名与 CI 产物名也会带上。

> 为什么不用 1.x：服务端 `/version` 的 `min_app_version` 是 `4.0.0`，`is_version_below()` 对 `major > 0` 的客户端逐个 sync 请求校验，低于就返回 426 强制升级。`0.0.1` 因 `major == 0` 被跳过才一直没被拦；一旦改成 `1.x` 会导致同步全线失败。

---

## 4.64.0 (2026-12-30)

### 合并上游 #704：相册多选记账与批次识别

- 「我的 → 智能记账」新增「相册多选记账」开关（默认关闭，关闭时体验不变）。
- 开启后从相册记账可一次选多张图片：每批最多 4 张同时识别，按选图顺序保存；
  同一张图识别出多笔时各自关联该来源图；批次结束显示成功记账图片数、保存笔数与失败图片序号。
- 识别失败且未写账的图片可单独重试；已保存的账单不会重复入账。
- 进度卡片支持显示处理进度与底部信息；`AiBookkeeper` 抽出单图识别方法供批次复用。
- l10n 新增 13 个文案键（en/zh/zh_TW）。

---

## 4.63.0 (2026-12-30)

### 保存新账单后首页自动回顶（取自上游 #720 的回顶部分）

- 新记一笔（支出/收入）或新转账保存成功后，回到明细页时自动滚回顶部，
  让日期最新的那一笔立刻可见：
  - 内嵌「记账」Tab 保存：切回明细后直接触发回顶；
  - 从其它页面打开的记账页：等记账页退出后触发回顶（连续「保存并再记一笔」只滚一次）。
- 编辑已有账单、取消/放弃记账保持原浏览位置；不看分类排序（与我们定制的
  「最近使用+频次」排序重叠，未采用 #720 的分类排序、云端偏好同步部分）。
- 首页流水列表 `keepPositionOffset: 1`，停在顶部时新一天分组插入仍保持可见；
  `jumpToTop()` 改为直接跳到列表顶部（minScrollExtent）。

---

## 4.62.0 (2026-12-30)

### 合并上游 #785：资产构成升级为彩色环形图（按类型 / 按分组）

- **资产页「构成」视图**：单色横条改为左侧彩色圆环 + 右侧可点选图例；点扇区/图例双向高亮，
  中心显示总额/占比；超过 7 类自动收拢 Top 6 +「其他（N 项）」；支持隐私遮罩、深色模式、
  小屏/大字号折行兜底。
- **双视角切换**：构成标题旁新增「按类型 / 按分组」胶囊；按分组按 4 大分组汇总。
- **14 类语义色盘**：修正现金/投资、支付宝/银行卡等撞色；信用卡/贷款溢缴款归入负债分组；
  修正单外币时构成金额的币种显示。
- **组件层**：`BeeAssetComposition` 新增 `totalLabel/totalAmount/formatAmount/groupMode` 等参数；
  `BeeAssetChartSection` 新增 `titleAccessory` 槽位；l10n 新增 4 键（en/zh/zh_TW）。
- 无数据库、无同步变更；保留定制（资产页 4 分组列表、账户设置、信用卡账单/账单日规则已移除）。

---

## 4.61.0 (2026-12-29)

### 修复分类预算「选择分类」混入其它账本分类

- 添加/编辑分类预算时，「选择分类」改为只列**当前账本的支出一级分类**
  （`getTopLevelCategories('expense', ledgerId: 当前账本)`），不再用 `getAllCategories()`
  把其它账本的一级分类按 `sortOrder` 混排进来；二级分类不会出现。

---

## 4.60.0 (2026-12-29)

### 修复周期账单标签显示编码 + 合并上游 #738 预算预留本期周期支出

- **修复**：周期账单编辑器标签选择器/已选回显/云端规则编辑器改为经
  `ProjectTags.displayName` 展示，项目标签不再显示 `◆<账本钥匙>|<项目名>|a=…` 原始存储名
  （与记账页、筛选等处此前的处理一致）。
- **预算预留（#738）**：
  - 预算页新增「预留本期周期支出」开关（按账本本地偏好，不改预算/不上云）；
    开启后预算卡显示「周期支出预留」与「可支配」（剩余预算 − 预留）及按设备时区的剩余天数/日均；
  - 点预留金额或「明细」查看本期待入账周期支出逐笔清单（日期/备注/金额，合计）；
  - 支持本地规则估算（与周期编辑器同一游标，只算不生成）与云端预算用量接口
    （含旧服务端仅总额回退）；已入账/跨账期/禁用/其他账本/外币规则不参与；
  - 预算页跨零点自动刷新；预算相关 Provider 订阅统计刷新，自动入账后已用金额即时更新；
  - Android/iOS 原生新增 `com.beecount.device_time_zone` 通道用于跨夏令时按设备时区估算；
  - 配置/界面适配：预算概览组件新增 footer；本地预算仓库按账期提取内部方法；l10n 新增 12 键（en/zh/zh_TW）。

---

## 4.59.0 (2026-12-29)

### 合并上游 #721：周期账单支持选择标签

- **周期模板可选标签**：新增/编辑周期账单时可多选标签、回显已选、清空；模板保存标签的
  `syncId`（`recurring_transactions.tag_sync_ids_json`），每次到期生成流水时按账本字典
  实时解析并写入交易标签（共享账本 Editor 走 Owner 镜像标签）。
- **数据库 v43**（并入上游 v38 迁移）：`recurring_transactions` 新增 `tag_sync_ids_json`。
- **云端规则**：周期规则同步握手/缓存/编辑携带 `tag_ids`（旧服务端回退 `tags` 名称）；
  `tagsForLedgerProvider` 按账本过滤标签（保留定制项目标签作用域）。
- **导入导出**：配置导出/导入 YAML 支持周期账单 `tag_names`，启用标签/被引用时一并导出。
- **保留定制**：分类账本作用域、账本收敛的周期规则缓存、共享账本 Editor 标签镜像逻辑。

---

## 4.58.0 (2026-12-29)

### 合并上游 #777：统一账户体系大改造 + 记账页分类弹层微调

- **账户体系**：4 组 14 类（日常资金 / 信用与负债 / 投资与储蓄 / 固定与应收，新增定期存款 `deposit`、应收款 `receivable`）；所有 14 类账户统一按期初余额 + 流水实时计算，新增单 SQL 批量余额聚合。
- **不计入总资产**：账户新增 `exclude_from_total`（共享账户镜像同时带 `hidden` / `exclude_from_total`）；新增统一「更新市值 / 校准 / 更新欠款」弹窗（`account_reconcile_sheet.dart`）、贷款超额还本提示、旧估值账户升级核对横幅（纯本地 `legacy_valuation_notices`）。
- **数据库 v42**（定制版版本号顺延，并入上游 v40 迁移）：accounts.exclude_from_total、shared_ledger_accounts.hidden/exclude_from_total、legacy_valuation_notices。
- **全链路适配**：资产页 4 分组折叠卡、账户编辑/详情页、记账/转账账户选择器分层、AI 记账与记账保存共享账本隔离、定期/周期账单、同步/ZIP 导入导出、WebDAV/云端 JSON、小组件与预览、组件画廊。
- **保留定制**：无信用卡账单/账单日归属功能、分类与账户账本作用域、自建云退出登录等；#777 引入的新界面已按定制精简处理。
- **分类弹层微调**：点一级分类后的弹层改为一级分类单独一整行（直接记到一级）、二级分类另起一行两列排列；「更多分类」字号与图标回调到 1.25 倍（二级弹层保持 1.35 倍）。

---

## 4.57.0 (2026-12-29)

### 构建切换为 AOT Release 瘦身 + 分类弹层字号回调 1.35 倍

- **瘦身**：定制构建从 debug 改为 `flutter build apk --release --flavor dev`（AOT + R8 + 资源裁剪），
  预计 APK 从约 82MB 降到 30~40MB。
  - dev 风味包名保持 `com.tntlikely.beecount.dev.debug`（`.debug` 后缀从 buildType 移到 dev flavor），
    release 用定制固定签名（`BEECOUNT_RELEASE_CUSTOM_SIGNING=true` → `signingConfigs.custom`），
    与旧 debug 包同证书同包名，可直接覆盖安装、本地数据不丢。
  - release 不再带 `-debug` 版本名后缀；日志/调试工具关闭，业务日志与功能不变。
- **字体**：记账页二级弹层与「更多分类」的字号从原 1.5 倍回调为当前的 0.9 倍（=原字号 1.35 倍）；
  同组图标按同倍率放大（分类图标底框/箭头/图标间隙与 `RecordingSubcategoryGrid` 图标格同步缩放），
  主记账网格与其它选择器不受影响。

---

## 4.56.0 (2026-12-28)

### 记账页分类弹层字体放大 1.5 倍

- 点带二级的一级分类弹出的二级弹层（`RecordingSubcategoryGrid`）与「更多分类」
  选择器（`BeeCategoryPicker`）的分类名称 / 内联说明 / 笔数说明字体放大到 1.5 倍
  （11px→16.5px、10px→15px）；主记账页分类网格、明细筛选等其它选择器保持原字号。
- 组件层加可选 `textScale`（默认 1.0）：`RecordingCategoryTile` /
  `RecordingSubcategoryChip` / `RecordingSubcategoryGrid` / `BeeCategoryPicker`，
  label 测量（`labelPainter` / `heightFor` / `recordingHeightFor`）与渲染同步缩放，
  避免放大后换行/宽度判断错位。

---

## 4.55.0 (2026-12-28)

### 合并上游 #716：支持一级分类直接记账与统一统计

- **记账页一级直接记账（定制交互）**：点带二级的一级格仍弹二级弹层，弹层第一格为
  「父分类本身（未细分）」，下面才是二级；「更多分类」选择器启用一级可选并显示
  「使用『XX』」确认按钮。筛选（收支分区网格）本来就能按一级整块过滤。
- **统计统一按一级汇总 + 下钻**：新增 `category_rollup.dart`（`directTotal` /
  `subCategories`）；分析页分类排行展开后多一行「未细分」，点击进入
  `CategoryDetailPage(directOnly: true)`，详情页可切「仅一级直属 / 查看全部」。
  标签详情、年度账单、海报、小组件、账户分布、分析数据全部改按一级汇总口径。
- **分类选择器 / 迁移**：支持 `transactionCounts` / `inlineDetail` / `useParentLabelBuilder`；
  分类迁移按直属笔数展示（名称后内联），选择器不再强制落二级；搜索单类型筛选、
  周期账单、分类编辑都允许选一级。
- **AI 记账（保留编号方案）**：分类清单纳入一级（二级仍写「父 / 子」），
  `category_index` 反查与落库共用 `CategoryHierarchy.forLedger`（定制：严格按
  `ledgerId` 过滤，共享账本 Editor 走 Owner 镜像）；父级泛称先按备注挑子类，
  挑不出来直接落父级本身，不再抛 `BillCategoryNeedsChoice` 或落未分类；
  移除选择子类对话链路与 `agentRecordChooseSubcategory` 文案。
- **共享账本同步加固**：分类推送/pull 按 level 父子排序；Editor pull 严格走
  `SharedLedgerCategories` 镜像防同名本地分类劫持；二级 synthetic 分类补齐
  `parentId`；一级序列化清空旧父引用；周期规则缓存选项带 `parent_id`（我们原有
  的 `_ledgerScopedCategoryOptions` 已覆盖该语义，未重复引入上游改动）。
- 适配定制：`CategoryHierarchy.forLedger` 按账本过滤；分析排行保留未分类下钻与
  彩色图标；账单创建保留账本作用域与 AI 序号匹配，新增共享分类
  `categorySyncIdOverride` 写入；导出 CSV/统计合并上游共享分类修复。

---

## 4.54.0 (2026-12-28)

### 合并上游 #708：修复内置计算器（切换运算符归零 / 退格删运算符）

- 新增 `RecordingAmountCalculator` 纯逻辑状态机（`recording_amount_calculator.dart`）：
  - 还没输入右操作数时切换运算符，只原地换符号，不再误把累计值归零（乘除变 0）；
  - 退格能逐级删右操作数 → 删运算符并还原左操作数 → 继续删左操作数；
  - 负数中间态、`0.` 补零、非有限值拦截、十进制精度（超出 double 时用 BigInt 比对）。
- 金额卡显示「实际入账」提示（四舍五入 / 精度变化时），并在矮屏或弹出键盘时把
  「实际入账提示 + 折算」合并成一行（`singleAuxiliaryRow`），避免溢出。
- 适配我们的定制布局：保留备注行常驻、日期挪到金额卡第一行（`trailing`）、
  `denseLayout` 紧凑间距与键盘行高；`RecordingFrame` 新增 `compactSpacing`
  （与 dense 同口径收紧间距），未采用上游整段重写的布局（避免动我们定制的分类/明细滚动结构）。

---

## 4.53.0 (2026-12-27)

### 合并上游「低风险修复」10 条 + 应用更名「99账本」

| 上游 PR | 内容 |
|---|---|
| #780 | CSV 导出/导入：备注里含孤立回车（旧 Mac 换行）会把 CSV 断行，时间被挤到分类列；导出统一成 `\n`、导入只在引号外切行 |
| #555 | 分类增改与「待上传记录」放进同一事务，写失败整体回滚，不再留下只在本机、永远同步不出去的分类 |
| #762 | 换机/重装时先恢复附件包再导账单会把旧小票挂到别的账单上；改为恢复附件只补文件，关联统一由 CSV/云同步建立 |
| #767 | 恢复明细筛选结果的左滑删除（单笔删除保留筛选条件，批量仍只动选中） |
| #746 | 修复桌面小组件在 HyperOS 上空白/多占行；Android 改用解码位图 + 像素预算（延续我们此前的 HyperOS 兼容改动并升级） |
| #803 | 账单变动后年度账单仍显示旧数据 |
| #790 | 补齐 46 条缺失的繁体中文词条 |
| #765 | 「检查更新」也走所选的下载镜像（失败自动回退 GitHub API，6 秒超时） |
| #751 | 开启半透明皮肤时弹窗内控件随背景透明不可见 |
| #722 | CSV 导出支持按月份/自定义日期范围以及按账本导出 |

- **应用更名「99账本」**：Android 桌面名（`app_name` / `app_name_test`）、应用内简体中文品牌文案 31 处、分享海报 1 处。

**暂缓一条**：#708 记账计算器（切换运算符归零 / 退格删运算符）——与该提交同时进行的记账页布局重构和我们对记账页的定制布局（dense / fitCategory）正面冲突，需单独排期合并。

---

## 4.52.0 (2026-12-27)

### 修复 4.51 冷启动红屏（改 provider 时机不对）

- 4.51 在 `BeeApp.initState` 里直接改 `bottomTabIndexProvider`，被 Riverpod 禁止：
  `Tried to modify a provider while the widget tree was building`（大红屏）。
- 改为把 `bottomTabIndexProvider` 的**默认值本身设成 `kRecordingTabIndex`**，
  不做任何运行期写入：首帧即记账页，无闪烁、无违规。
- 同时删掉原来的 `_maybeOpenStartupRecording` / 800ms 定时器与相关字段。

---

## 4.51.0 (2026-12-27)

### 冷启动直接进入记账页 + 应用更名为「咪咪记账」

- **冷启动不再先闪明细页**：原来在首帧后起 800ms 定时器才把底部 tab 切到记账页
  （index 4），第一帧会先画出明细页再跳转。改为在 `BeeApp.initState` 里（早于首帧
  build）同步切到记账 tab；应用锁与冷启动深链仍优先（有待处理深链时不抢焦点）。
- **应用更名为「咪咪记账」**：
  - Android 桌面名（`app_name` / `app_name_test`，dev 与 debug 构建都显示「咪咪记账」）
  - 应用内简体中文文案 31 处（标题、启动页、分享海报、引导说明等）
  - 分享海报品牌文案 1 处

---

## 4.50.0 (2026-12-11)

### 自建 BeeCount Cloud 补上「退出登录」

- 云同步页（自建云专用页）的账号卡原来只显示邮箱、不可点击，用户无法主动退出/换账号。
- 现在点击账号卡 → 确认框 → 退出登录，三步一起做：
  1. `signOut()` 清会话（内部同时清静默重登用的内存凭证）；
  2. **清 config 里保存的邮箱/密码**——否则未登录态的「重新登录」按钮会用保存的密码
     一键登回去，退出等于没退；
  3. 让用户态 provider 重新求值，卡片切回「登录」入口。
- 退出后需要手输邮箱密码重新登录（标准退出语义）。

---

## 4.49.0 (2026-12-11)

### 修复：4.48 的错误文案没真正生效

- 4.48 只改了页面渲染，但引擎在 `checkSyncHealth` 的 catch 里已经把异常转成了
  字符串（`error: e.toString()`），页面拿到的是 `String`，`cloudErrorText()`
  认不出类型，原样输出 → 用户仍看到 `检测失败：CloudNetworkException: ...`。
- 修法：`SyncHealthReport.error` 字段与 `copyWithError` 改为保存 **异常对象**
  （`Object?`），引擎不再 `toString()`；页面统一 `cloudErrorText(...)` 翻译。
  `SyncResult.error` 保持 `String?` 不变，避免影响推送结果链。

---

## 4.48.0 (2026-12-11)

### 云同步页两处改进

> **交付实况（后补注）**：本节两个改动中，
> ①「错误文案」在 **4.49.0 才真正生效**——4.48 只改了页面渲染，引擎在
> `sync_engine_status.dart` 的 catch 里已经把异常 `toString()` 成字符串，
> 渲染层认不出类型，仍原样输出 `CloudNetworkException: ...`；
> ②「退出登录」加错了页面——改的是 supabase/webdav 用的通用页
> `cloud_backup_controls.dart`，而自建云走的是 `BeeCountCloudSyncPage`，
> 该页账号区仍是只读展示、**看不到退出入口**（后续方案见交付文档待办 P0）。

- **错误文案不再暴露内部类名**：原先把 `e.toString()` 直接塞进状态卡，用户会看到
  `检测失败：CloudNetworkException: 无法连接服务器`。改为保存异常对象、渲染时统一
  过 `cloudErrorText()`（网络超时/不可达/登录失效各有人话），失败 toast 同口径。
- **自建 BeeCount Cloud 增加「退出登录」入口**：原先账号行只对 supabase 渲染，
  自建云用户无法主动换账号。现对 supabase 与 beecountCloud 都显示账号行
  （未登录时点它进登录页，已登录时点它确认退出）。
- **退出登录真正"站得住"**：`signOut()` 现在无论有无会话都会执行清理，并一并清掉
  静默重登用的邮箱/密码、冷却计时与失败记录——否则下次鉴权会拿保存的凭证把用户
  又登回去，退出按钮形同虚设（离线退出后恢复网络这一路尤其明显）。

---

## 4.47.0 (2026-12-11)

### 分类迁移页图标改用统一徽章

- 迁移页两处（"从 / 到"）原直接使用 `RecordingCategoryIcon`：线框分类没有底块，
  和其它页面（记账、筛选、分类管理、周期账单）的观感不一致。
- 改为 `CategoryIconBadge(extent: 24)`，与分类管理列表同尺寸：彩色分类铺满、
  线框分类浅灰圆角底 + 图形缩放到 0.7。

---

## 4.46.0 (2026-12-09)

### 修复：离线时点「+」建的是云端草稿，不参与自动交接

- 现场：断网建规则 → 页面上出现「本机草稿，待提交」，关飞行模式后一直不交接。
- 原因：离线时「+ / 添加周期账单」走的仍是 Cloud 编辑器，它把内容存成
  SharedPreferences 草稿（`<draftKey>.<id>`），草稿只有用户再次打开并保存时才
  提交，SyncEngine 的规则交接只处理 `recurring_transactions` 里的本机规则。
- 修法：创建入口统一分流——`book.offline`（读的是缓存）时直接建**本机规则**
  （写本地表、`cloudRuleId` 为空，联网后自动交接）；在线才走 Cloud 编辑器。
- 已有的离线草稿不会丢：联网后在列表里点它即可打开并提交。

---

## 4.45.0 (2026-12-09)

### 修复：断网建的周期规则联网后不自动交接

- 现场：飞行模式建了一条本机规则，关掉飞行模式后一直停在「未交接」。
- 原因：交接挂在**推送**流程里（`_adoptBeforeUpload`）。本机规则不产生
  `local_changes`，静息状态下没有推送可触发，于是永远等不到交接。
- 修法：
  1. 页面打开/刷新时，只要存在「待交接且无冲突标记」的规则，主动触发一次
     同步（10 秒节流），同步前置的交接就会把规则交出去。
  2. 待交接条目右侧「等待同步」改为可点的「立即同步」，用户可强制触发。
  3. 交接链路补诊断日志：`周期规则交接开始/结束 待交接=N 剩余=N 标记=...`，
     以及「Cloud 未启用规则能力」的跳过原因，下次可直接从 logcat 定位。

---

## 4.44.0 (2026-12-09)

### 修复：断网冷启动抛「Unhandled Exception: WebSocketChannelException」

- 现场：飞行模式冷启动 App，日志里有一条未捕获的 WebSocket 握手异常。
- 原因：`web_socket_channel` 3.x 的握手失败不会在 `connect()` 抛出，而是让
  `channel.ready` 以错误完成；没 await 它就变成未捕获异常。
- 修法：显式 `await channel.ready`（10 秒超时），失败走既有重连调度，并清掉
  死连接（取消订阅 + 关 sink + 置空），避免后续写入挂在坏 channel 上。
- 顺带：`connected` 事件现在只在握手成功后才发出，离线累积的变更不会被误判为
  已连上。

---

## 4.43.0 (2026-12-09)

### 合并上游 #685（第三批，C 批）：周期账单页

- 采用上游重画的页面结构（本地优先：有缓存先渲染、加载中不用转圈、
  15 秒静默刷新、草稿列表统一走 provider）。
- **保留我们的核心定制：断网也能建规则**。Cloud 读不到时不再只给「重试」，
  而是本机兜底页——说明原因 + 本机待交接规则列表 + 「新建本机规则」入口 + 重试；
  服务端明确拒绝（版本太旧/规则冲突）时不给该入口，避免产生永远交接不了的规则。
  新建的规则 `cloudRuleId` 为空，联网后由 SyncEngine 自动交接给 Cloud。

---

## 4.42.0 (2026-12-09)

### 诊断：周期规则分类口径日志

- 新增一行 `[CloudRecurring] 规则分类口径 账本=.. editor=.. 镜像=.. 用过=.. 采用=..`，
  用于在真机上确认 Editor 的收敛是否生效（镜像是 owner 全集，采用数应明显小于镜像数）。
- 其余内容与 4.41.0 相同（Editor 分类收敛 + 缓存 key v4）。

---

## 4.41.0 (2026-12-09)

### 修复：Editor（共享账本被邀请方）的周期账单里出现别的账本的分类

- 现场：MI（Owner）正常，YO（Editor）的周期规则分类不是当前账本的。
- 原因：Editor 的分类来自服务端 `/shared-resources` 镜像，那是**按 owner
  返回的全部账本并集**，按 ledgerSyncId 过滤挡不住同一 owner 其它账本的分类。
  筛选页在 4.37 已经用「本账本用过的分类」收敛解决过，周期规则这里漏了同一层。
- 修法：`_ledgerScopedCategoryOptions` 在 Editor + 共享账本时再收敛到
  `usedCategorySyncIdsForLedger`（二级连带保留祖先链）；一笔都没用过时退回全量，
  避免空账本连规则都建不了。
- 缓存键再升到 `recurring-cache.v4.<scope>`，作废 4.40 那批含全集分类的快照。

---

## 4.40.0 (2026-12-09)

### 修复：周期规则缓存里还留着「全库分类」的旧快照

- 4.39 把分类改成"只取本账本"后，实测手机上仍有一条旧缓存是 **69 条全库分类**
  （升级前由另一条链路写入）。离线打开规则编辑器会读到它，重新出现串账本。
- 缓存键升到 `recurring-cache.v3.<scope>`，所有旧快照自然失效，升级后首次联网
  重新拉取（会按账本正确收敛：家庭 38 条 / 投资 22 条 / 旅游 6 条）。

---

## 4.39.0 (2026-12-09)

### 合并上游 #685（第二批）：分类管理弹窗 + 周期规则缓存

- **分类管理弹窗（二级分类）改「本地优先」**：打开时直接用父级的在内存快照渲染，
  不再先转圈等数据库；随后静默刷新覆盖。列表为空/失败时才显示对应状态。
  图标继续用全 App 统一的 `CategoryIconBadge`（未采用上游的新图标组件）。
- **分类排序保存后刷新列表**：吸收上游修复，拖动排序后其它入口能立即看到新顺序。
- **周期规则取数与缓存**：采用上游新结构（`recurring_rule_cache.dart`）——
  同一 scope 的并发读合并成一次请求、写入前校验登录态是否切换、缓存 key 统一为
  `recurring-cache.<scope>`（旧 v2 key 自然失效，升级后会重新拉一次）。
- **保留我们的关键定制**：规则里的分类选项**只取当前账本**，不回退到
  shared-resources 的全集——否则多账本的同名分类（餐饮/食/支付宝）会叠成一堆，
  甚至把别的账本的分类挂到这笔规则上。

---

## 4.38.0 (2026-12-08)

### 合并上游 #685（第一批）：低风险部分

- **数据库索引**：transactions 的 category_id / account_id / to_account_id /
  recurring_id / category_sync_id_override，categories 的 parent_id 全部建索引，
  `schemaVersion` 不变（41），不触发迁移。
- **同步与刷新修复**：sync_engine、时钟周期规则、本地仓储的一批缺陷修复
  （周期记账/分类/标签刷新、转账草稿丢失）。
- **云同步页本地优先**：有缓存会话时立即返回，不再因为等 token 刷新而转圈；
  后台静默校验，状态变化再刷新页面。
- **记账作者改为读本地**：不再为了取「当前用户」发网络请求（原来的 4 秒超时
  兜底随之作废），保存更快且不受网络影响。
- **统计页缓存 key**：拆成「时间范围 key + 刷新 tick」，切账本/自定义时间段时
  的重复计算减少。
- **登录会话策略**：采用上游的 `_RefreshRejectedException`（400/401/403 才清
  会话），其余异常（断网、超时、5xx）保留会话并记录原因，弱网不再把用户踢下线。
- **推送超时后退役半开连接**：push 超时会主动关闭该 HTTP client，避免后续请求
  继续挂在坏连接上。

**暂未合并（下一批处理）**：分类管理弹窗、周期账单页、周期规则缓存这三处与
我们的定制改动深度交叉，当前保留我们的实现，待逐个人工合并。

---

## 4.37.0 (2026-12-06)

### 修复：Editor（共享账本被邀请方）的分类筛选仍然串账本

- Editor 的分类镜像来自服务端 `/shared-resources`，是**按 owner 而不是按账本**
  返回的全部账本并集；按 ledgerSyncId 过滤只能挡住别的 owner，挡不住同一 owner
  其它账本的分类。所以 4.36 之后 Owner(MI) 正常了，Editor(YO) 仍看到投资/旅游/
  家庭的分类混在一起。
- 现在与记账页同一口径：Editor + 共享账本时，筛选页只列「**本账本用过的分类**」
  （按 `category_sync_id_override` 统计，二级连带保留祖先链）。一笔都没记过时
  自动退回全量，避免连第一笔都选不了。

---

## 4.36.0 (2026-12-06)

### 修复：冷启动可能连弹多张结果卡

- AutoBillingService 在截图监听 / 图片分享 / AppLink 三处各建一个实例，它们都会
  注册通知回调、也都读「通知启动详情」。冷启动点通知时会同时触发三次弹卡
  （日志里"通知启动详情"打了 3 行可以佐证）。加全局互斥，只处理一次。

---

## 4.35.0 (2026-12-06)

### 修复：后台识别慢 / 点通知看不到结果

- **识别慢**：压图走 platform channel，后台被系统限速时这一步会挂住，整条识别
  跟着卡住（现场：后台很久不出结果，切到前台点一下「测试」立刻出来）。现在
  ≤700KB 的截图**跳过压图**直接识别；超大图才压，超时 8s→3s，并打印压缩耗时。
- **点通知只打开 App**：原设计只有多笔才暂存结果、通知才带 payload，单笔点通知
  自然没反应（现场：成功=1 笔）。现在后台成功**不论笔数**都暂存 + 带 payload，
  点开一律出结果卡（单笔就一条，可编辑/撤销）。
- **冷启动弹卡更稳**：改为「先读暂存、等 Navigator 最多 15s、弹卡成功后才清」，
  旧实现先删再等，一旦超时数据永久丢失。点击链路补了日志
  （payload / 是否有暂存 / 弹卡结果）。

### 修复：结果卡「编辑」进去是空白的新建页

- 原实现只传了 `editingTransactionId` 和写死的 `initialKind: 'expense'`，编辑器
  拿不到金额/备注/分类/账户，按新建渲染。现在走标准入口
  `TransactionEditUtils.editTransaction`，完整回填；收入账单也不会再显示成支出。

### 修复：明细筛选的分类列出所有账本的分类

- 现场：家庭账本应有 9 个支出一级分类，实际显示 19 个 = 投资 4 + 旅游 5 +
  家庭 9 + 1 条无账本孤儿（重复的「餐饮」）。根因是分类选择器没拿到当前
  账本 id，`filterCategoriesForLedger` 空上下文时直接返回全量。
- 现在 `CategorySelectorDialog` 自己兜底取当前账本（传入为空/0 时），并加诊断
  日志 `账本=5 传入=null 条数=32`；一级判定改用 `level == 1`，避免共享账本镜像
  父级 id 缺失时把二级分类当一级铺出来。

---

## 4.34.0 (2026-12-06)

### 修复（重要）：后台/分享图片识别报「Network error: null」

- 真因：自动截图/分享链路把**原图**直接 base64 传给视觉模型；「相册/相机」手动
  入口会先压到 ≤1920px（BillingImageService）。设置页的「大模型测试」用内置小图，
  所以测试通过、真实识别失败（现场连续两次 `DioExceptionType.unknown`）。
- 现在自动链路识别前同样压图（8s 超时，失败/超时自动退回原图，不阻断记账），
  临时文件用完即删，附件仍存原图。
- 智谱 Provider：瞬时网络错误（unknown / 连接类）自动重试一次；日志补打
  `e.error` 真因，不再只有「Network error: null」。

### 改进：明细筛选的分类选择改成「支出在上、收入在下」分区网格

- 原来树形展开，收支混在一列、二级分类和一级交错缩进，查找慢。
- 现在与记账页「更多分类」同款：支出一区、收入一区，一级分类四列平铺；
  点带二级的分类弹出二级网格（首个格子是该一级分类本身，便于整块过滤），
  点即选中返回。保留搜索框。其它入口（记账、分类迁移、周期记账）不受影响。

---

## 4.33.0 (2026-12-06)

### 修复：筛选面板「标签」下拉显示一串代码

- 项目标签的存储名是 `◆<账本钥匙>|<项目名>|a=<fileId>`，筛选下拉里直接显示
  会带出编码。现在统一剥成展示名（如「云南」），普通标签不受影响；筛选存的
  仍是标签 id，过滤逻辑不变。

### 改进：项目编辑面板色卡排成 7×4

- 调色板从 20 色补到 28 色（新增浅红/浅紫/浅靛蓝/天蓝/浅蓝绿/嫩绿黄/浅橙/
  浅棕），固定 7 列排布，末行不再缺角；窄屏机型圆点自动缩一档，不溢出。
- 标签编辑页等其它色卡入口保持原自动换行，不受影响。

### 修复：项目编辑面板头像与名称输入框底边对齐

- 头像原来固定 56px，比「标题行 + 输入框」矮一截。现在头像高度自动撑满右列
  总高（约 67px），底边严格同一条水平线；宽度放大到 64。

---

## 4.32.0 (2026-12-05)

### 新增：后台识别后，点通知打开多笔结果卡

- 截图自动记账在**后台**（锁屏/别的应用）识别出多笔时，以前只发一条通知，
  回到 App 根本看不出记了哪几笔。现在：识别完成时先把结果暂存到本地，
  通知带上标记；**点这条通知回到 App（含冷启动）自动弹出多笔结果卡**，
  逐笔核对 / 撤销 / 编辑。App 在前台时行为不变（直接弹卡，不走通知）。
- 结果卡上每笔新增「编辑」按钮：直接进交易编辑页改分类/金额，不用再去
  明细里翻。

### 修复：结果卡弹出加诊断日志

- 「结果卡弹出: 成功=N 失败=M」——以后反馈"没看到结果卡"，先看日志能区分
  「没走到」和「弹了但被划掉」。

### 改进：筛选入口带文字

- 「全部交易」标题行的筛选按钮从纯图标改为带文字，不再让人猜那个滑块图标
  是干嘛的。

### 改进：项目编辑面板排版重排

- 头像、名称、选择/移除图片整合为一张身份卡：头像 56、名称行右侧字数
  3/20、下方一行按钮，去掉"高高低低左左右右"的散乱布局。

---

## 4.31.0 (2026-12-05)

### 修复（重要）：当前账本悬空导致「本地找不到 ledger=N」、明细全空

`current_ledger_id` 存的是**本地自增 id**。换手机、重建库、或删过账本之后这个 id
可能已经不存在（现场：YO 那台停在 2，本地只剩 3/4/5），而启动时是直接把它塞回
provider、**不校验**。结果所有按账本的查询全空，云同步页报「检测失败：本地找不到
ledger=2」。

- 启动恢复时校验：账本不存在就回落到第一个并写回 prefs；
- 再监听 `ledgersStreamProvider`：运行期账本被删 / 全量拉取重建 id 后自动纠正。

### 修复：项目头像入口不全 / 不能改

- 项目详情页的「编辑」以前进的是标签编辑页（没有头像），现在项目走项目编辑面板。
  这就是"已建好的项目加不了头像"的真实原因。
- 头像支持**裁剪与放大**：新增 `ProjectAvatarCropPage`（InteractiveViewer + 3x 截图，
  零原生依赖），选图后可拖动/双指缩放取正方形，再压到 256。已设置头像的项目可
  重新选择或移除。

### 修复：自动截图记账的多笔结果卡

4.30 的结果卡只挂在「相册/相机」手动入口，实际常用的**自动截图记账**（AutoBilling）
没有，所以看起来"没实现"。现在 AutoBilling 完成且 App 在前台时同样弹结果卡；
后台仍只发通知（避免打断）。

### 新增：结果卡「在明细里查看这几笔」

带 `SearchPage(initialFilter: 标签=图片记账 + 今天)` 跳转（明细页没有筛选面板，
筛选在搜索页），便于事后回看。

### 改进：筛选面板按钮不再占三行

取消 / 确定 同一行左右并排，清空筛选留在左侧。

---

## 4.30.0 (2026-12-05)

### 新功能：项目头像（跨设备可见，服务端零改动）

项目在数据层是「带 ◆ 前缀的标签」，`tags` 表只有 name/color/sortOrder/syncId，
没有头像字段，服务端同步白名单里也没有 project 实体。所以头像用两个现成能力拼出来：

- **文件**走云端已有的 user-global 附件通道（`/attachments/category-icons/upload`：
  `ledger_id=NULL`、按 `(user, sha256)` 去重、同账号任意设备可下载）。实测上传 →
  去重 → 下载 sha256 一致 → 缩略图接口可用。
- **引用**编码进标签名：`◆<账本钥匙>|<项目名>|a=<fileId>`。标签名本来就会同步，
  于另一台设备拿到 fileId 后按需下载并缓存（`ProjectAvatarThumb`）。服务端不改一行。

UI：项目列表 38×38 圆角从「首字」换成头像；项目详情在金额右侧显示 72×72 缩略图
（`BeeResourceHero` 新增可选 `trailing`，默认 null 时布局不变）；项目编辑面板加
「头像」入口（选择图片 / 移除）。从「标签编辑」改名也不会把头像洗掉。

### 改进：AI 分类改用序号引用（category_index）

诊断：prompt 里其实一直带着当前账本的分类列表，但 few-shot 示例写死了「餐饮/咖啡/
购物」，模型倾向照示例回常识名（如「瑞幸咖啡」→「咖啡」），而账本里叫「外出就餐」，
字符串匹配（完全→归一→模糊→关键词）一路失败，只能落「未分类」。

- 分类列表改为**带编号**（支出/收入各自编号），新增 `category_index` 字段，落库时按
  同一份有序名单反查（`AiExtractionContext.namesFor` 与 prompt 同源，避免序号错位）。
- 示例里**不再写死分类名**，只教格式，消除「照抄示例」的诱导。
- 序号越界/非法一律回退原来的名字匹配链，不改变旧行为。

### 修复：图片识别多笔只弹一个 toast，看不到记了哪几笔

`BookkeepingResult` 本来就有 `savedBills` + `transactionIds`，但入口只弹
「已记账 ¥X × N」。现在多笔（≥2）改为弹**结果卡**：逐条列出备注/金额/分类/时间，
点开进详情核对，每条可单独撤销，底部还有「全部撤销」（进回收站，可恢复）。

---

## 4.29.0 (2026-12-03)

### 修复（真因）：明细页一次返回，同时出现「再按一次退出应用」和「放弃本次记账？」

4.27 / 4.28 两次都没修对，因为按「不该拦」的方向去改了 —— 真因不在 `canPop`，
而在**回调的语义**：

`PopScope.canPop` 只决定「能不能 pop」；而一次返回一旦被**任何** PopScope 拦下
（主壳的「再按一次退出应用」就是常驻的 `canPop: false`），Flutter 会把
`onPopInvokedWithResult(didPop: false)` **广播给该路由上所有注册的 PopScope**。
记账页的回调只写了 `if (!didPop) 弹窗`，没区分「这次拦截是不是我造成的」，
于是它 `canPop` 明明已经是 `true`（人不在记账 tab），照样弹窗。

现场证据：截图上「再按一次退出应用」toast 与「放弃本次记账？」同时出现 —— 主壳和
记账页都收到了同一个返回事件。

修法：把 `canPop` 提成局部变量 `final canPop = ...`，回调里只有 `canPop == false`
（即拦截确实是本页造成的）才弹确认框。同时把诊断日志挂在这个分支里。

### 新功能（并入上游 #681）：洞察页自定义时间段

洞察页顶部原来的「月 / 年 / 全部」保留，右侧新增一个日历小图标：

- 可选任意起止日期，另带 6 个快捷区间（近 7 天 / 近 30 天 / 本季度 / 上季度 /
  近半年 / 近一年），带起止校验
- 按跨度自动换分桶粒度：≤ 60 天按天、≤ 24 个月按月、更长按年
- 日均按「已过去的天数」算，选到未来日期也不会把日均摊薄
- 分类下钻、AI 复盘、分享海报三处都跟随同一个日期口径（海报页头显示
  `CUSTOM RANGE`，标题用区间文本）

合并细节与冲突处理见 `CUSTOM_MERGES.md` 第三批；生成文件（`app_localizations*.dart`）
由 CI 重新生成，本地只改 arb。

---

## 4.28.0 (2026-12-03)

### 修复：明明在看明细页，右滑/后退却弹「放弃本次记账？」

4.27.0 用「当前 tab 索引 == 记账 tab」判断要不要拦返回键，实测仍有误拦：明细页
（tab 0）做系统返回手势时，弹的却是记账页的放弃弹窗。记账页/转账页被
`IndexedStack` 保活，只要它的 `PopScope` 还注册在根路由上，就会参与返回键裁决。

修法：判据改成「这一刻真的显示在屏幕上」——用主壳已经包好的
`TickerMode(enabled: i == idx)`（非当前 tab 恒为 false，push 出来的独立页面恒为
true）作为主判据，再叠一层 tab 索引兜底，两条任一不满足都不拦。同时在弹窗前打
一行 `[BCC] 放弃记账弹窗: isFirst=… tab=… ticker=… draft=…`，若再复现可直接定位。

---

## 4.27.0 (2026-12-03)

### 修复：连不上服务器时被误报成「登录状态已失效」，且静默重登失败无任何日志

承接 4.26.0 的弱网改造。4.26.0 区分了「网络不通」和「凭证失效」，但只覆盖了
**本地还有会话** 的那条路径。当会话已经被清掉（4.26.0 之前的老版本在弱网下会
清，属于历史遗留）、App 改用保存的邮密静默重登时，这条路径仍在吞异常：

1. `_tryRecoveryLogin()` 以前 `catch (_) { return null; }`，异常不进日志、不留
   痕迹。现在记下 `_lastRecoveryFailure` 并打一行 `[BCC] 静默重登失败(...)`，
   排查时能直接看到是超时、拒绝连接还是 401。
2. `requireAccessToken()` 在没有会话、静默重登又失败时，以前无脑抛
   `CloudNotAuthenticatedException` → 页面提示「登录状态已失效，请到云同步重新
   登录」。但网络断着的时候去重登一样失败，用户被引到死角。现在若是
   `CloudNetworkException` 就原样抛出，页面改为提示「连接服务器超时 / 无法连接
   服务器，请检查网络后重试」。
3. `lastSessionFailure` 现在同时覆盖「会话还在但刷新失败」和「会话已清、静默
   重登失败」两种情况；`cloudSharedUserProvider` 只在**网络类**失败时抛异常，
   凭证被拒（密码错 / token 被 revoke）仍展示登录入口，不用网络文案掩盖真因。

预期表现：手机从家里 Wi-Fi 切到移动数据后进「云同步」，8 秒内出网络提示而不是
转圈；回到 Wi-Fi 后自动恢复同步，**不需要重新登录**。

### 修复：记账页按后退 → 确认「放弃本次记账」→ 黑屏

根因：记账页/转账页是底部 tab 的**常驻页**（`app.dart` 里 `embedded: true`），
不在路由栈里。但 `_confirmCardDiscard()` 确认后无条件 `Navigator.pop()`，弹掉的
是主壳根路由 —— 整个界面就没了，只剩黑屏（`adb logcat` 里能看到之后按后退直接
走「再按一次退出应用」）。

修法：内嵌场景（`ModalRoute.isFirst`）不再 pop，改为清空草稿并切回「明细」tab，
与「保存成功后回明细」完全一致；只有作为独立页面 push 出来时（编辑已有交易）
才按原逻辑 pop。转账表单同样补了 `onDiscardDraft`，并把选择的账户一起回退，
否则 `externalDraftChanged` 一直是 true，草稿永远清不掉、后退还会再弹一次窗。

### 修复：横屏时记账页出现黄黑斜条纹（Bottom overflowed by 107 pixels）

App 全量代码里**没有任何横屏适配**（没有一处 `OrientationBuilder` /
`Orientation.landscape`），Manifest 里只有 uCrop 锁了竖屏，`MainActivity` 是可
自由旋转的。横过来后可用高度只有 300 多 dp，塞不下「金额卡 + 分类两排 + 备注行
+ 数字键盘 4 行 + 按钮 + 底部导航」，`RecordingFrame` 的 Column 就画出
RenderFlex overflow 警示条。

修法：锁竖屏，双保险 —— `AndroidManifest` 的 `MainActivity` 加
`android:screenOrientation="portrait"`（系统层），启动时
`SystemChrome.setPreferredOrientations([portraitUp])`（兜住 OEM 强制旋转/
开发者选项的覆盖）。若以后真要横屏，需要按 `LayoutBuilder` 高度重排整页，
不是删掉这两行就行。

---

## 4.26.0 (2026-12-03)

### 修复：网络不可达时同步无限转圈、会话被误清、成员收支报 `User not authenticated`

背景：手机 Wi-Fi 信号弱时，系统会把默认网络切到移动数据。App 用默认网络去访问
局域网里的自建服务器（如 `192.168.124.53`），请求就从运营商网络出去，永远连不上。
此前有三个问题叠在一起，让这个场景表现成「一直在转圈」：

1. **所有 HTTP 请求都没有超时**。`_request` / `_authedRequest` 用
   `http.Client.send()` 直连，Dart 的 HttpClient 默认没有连接超时，连接会挂到
   分钟级。现在统一走 `_sendWithTimeout()`：连接 8 秒、整体 20 秒、上传 3 分钟；
   超时抛 `CloudNetworkException`，与「凭证失效」严格区分。
2. **网络异常被当成凭证失效**。`_doRefreshSession()` 以前 `catch (_)` 一律
   `_clearSession()`，弱网抖动一次就把登录态连 prefs 一起删掉。现在只有服务端
   明确返回 **400 / 401**（refresh token 真的不可用）才清会话；5xx、429、超时、
   网络不可达一律保留会话，等下一次重试。
3. **静默恢复的 30 秒冷却挡住了用户主动操作**。冷却本意是防止 UI rebuild 把
   `/auth/login` 打到 429，但用户点「重试」也被挡，看起来像功能永久坏了。新增
   `warmUpAuth()`：用户主动进入云同步页 / 成员收支页、或点重试时清掉冷却，
   让这次操作能立即重试一次。

配套改动：

- 成员收支页：遇到瞬时 `CloudNotAuthenticatedException` 先自动恢复登录并重试
  一次，仍失败才把错误抛给 UI；错误文案不再显示 `CloudSyncException: ...`
  原始串，网络类显示「连接服务器超时，请检查网络后重试（Wi-Fi 可能已切换到
  移动数据）」，认证类显示「登录状态已失效，请到「云同步」重新登录」。
- 云同步页：进入时同样清一次冷却；错误态沿用同一套文案。

---

## 4.25.0 (2026-12-03)

### 修复：Editor 点「删除本地账本」会把共享账本的云端数据删光

**现象**：共享账本里，Editor 长按账本 →「仅删除本地账本」，提示写的是「云端备份会保留，您可以随时恢复」，实际结果是云端交易被清空、账本壳还在、同步页常驻「N 条未确认」。

**根因**：这个入口复用了 `repo.deleteLedger`，它不分入口，一律登记 `N 条 transaction:delete + budget:delete + 1 条 ledger_snapshot:delete`。服务端 push 路径只挡 `ledger` / `ledger_snapshot`（`push.py` 的 owner 校验），**不挡 transaction**，于是 Editor 的删除被逐条接受，云端投影被清空；那条 `ledger_snapshot:delete` 被拒 `ledger_owner_required`，永不 settle，每轮同步重推一次。

**修法（三条）**：

1. **Editor 不再有删除入口**，换成「退出账本」，直接进成员页走 `DELETE /members/{id}`（云端数据不动，本地由 `member_change.removed` 触发 purge）。这是 Editor 唯一正确的语义。
2. **`deleteLedger(id, localOnly: true)` 成为纯本地操作**：只清本地行，不登记任何 change；账本下未结算的 `local_changes` 一并丢弃（账本行都没了，这些 change 永远不会被调度，留着只会让「未确认」永不归零），并顺手清掉悬空的 budgets。菜单口径同步收紧：**只有没上过云的本地账本**才显示这个入口——云端账本如果只删本地，下一次 `syncLedgersFromServer` 会把它按空账本重新 insert 回来，而补历史只对启动时「新 insert 的账本」跑一次，会留下一个永远补不回历史的空壳。云端账本因此只保留「删除账本」（Owner，云端一起删）。
3. **客户端主动处理账本墓碑**：`ledger_snapshot` + `delete` 以前在 apply 里直接 `return false` 跳过，只要 `syncLedgersFromServer` 的 GC1 兜底；现在按墓碑立即 purge 本地账本（交易 / 预算 / local_changes / SharedLedger* 镜像 / 附件文件），且**不进** `_deferOrSkipRemote`（本地有未推变更时也不会被延后）。自己推上去的回声仍由 deviceId 挡掉。

`_purgeLocalLedgerByExternalId` 同时补上 budgets 与残留 local_changes 的清理。

**未并入本包**（服务端 Python，不在 APK 里）：push 路径补账本删除语义（现在只写墓碑，不 truncate / 不清成员）、`_is_ledger_deleted` 改为「存在墓碑即视为删除」（堵住 owner 事后改名把删掉的账本复活）。这两条要改 beecount-cloud 镜像，单独立项。

---

## 4.24.0 (2026-12-03)

### 修复：加入共享账本后历史永远补不下来，界面却提示「已自动同步」

**现象**：Editor 在 20:09 接受「投资」「旅游」两本账本的邀请后，同步页一直显示「已自动同步」，但账本里只有 0 / 3 笔，云端分别是 5 / 19 笔。此后无论怎么同步、怎么重启都不再变化。

**根因（两步）**：

1. **补历史只有一次性入口**。普通 pull 用的是「每设备一个全局游标」，这两本账本的历史 `change_id` 全都落在游标之下，增量永远返回「无新变更」。唯一能补历史的是 `hydrateLedgerFromServer()`（按账本拉正式快照），而它只在「该账本首次被 insert」时调用一次。这两本账本 20:09 就已经 insert 进本地表了，之后每次启动 `syncLedgersFromServer` 都是 `inserted=0`，`hydrateNewLedgers` 的差集恒为空 —— 补历史再没有任何入口。
2. **第一次水合就失败了，而且没人知道**。4.22.0 之前镜像表联合主键那处 `Too many elements` 让首次水合在第一条交易上整包 rollback；水合失败只写一行 `logger.warning`，不进 `sync_pull_errors`、不上 UI。

**修法**：`ledgers` 新增 `history_hydrated_at`（v41 迁移）。`hydrateLedgerFromServer` 成功才置位，失败保持 null；启动 bootstrap 在拉完账本列表后调用新的 `hydrateUnhydratedSharedLedgers()`，把「共享账本 + Editor 角色 + 标记为空」的账本各补一次正式快照（apply 按 syncId upsert，幂等可重跑）。本地还有未推变更时跳过（避免快照盖掉未上云的编辑），下次启动再补。补历史失败会把 `shared_history_incomplete:N` 写进 `lastSyncErrorProvider`，不再假装同步成功。

### 修复：pull 被单条 apply 错误阻塞时，同步结果仍报「成功」

**现象**：日志里 `pull 被错误阻塞 cursor 停在 1590` + `SyncErrorStore 新增 pull error`，但 `sync()` 返回 `SyncResult(pushed=0, pulled=0)`，UI 显示「已自动同步」。

**根因**：`_runPullLoop` 遇到 apply 抛错会整页 rollback 并停住 cursor，但 `pull()` 只返回成功条数，`sync()` 据此构造出「0 条变更」的成功结果，错误被完全吞掉。

**修法**：`_PullPageOutcome` 带上 `failingChangeId`，`_runPullLoop` 记到 `_lastPullBlockedChangeId`，`sync()` 在结果里写入 `error: pull_blocked_change_<change_id>` —— 同步页会显示异常而不是绿灯。

---

## 4.23.0 (2026-12-02)

### 修复：共享 2 个以上账本后同步报「Bad state: Too many elements」

**现象**：Editor 侧共享了 3 个账本后，云同步页显示「检测失败：Bad state: Too many elements」，账本数据拉不下来。

**根因**：`shared_ledger_categories` / `shared_ledger_accounts` / `shared_ledger_tags` 三张镜像表的**主键是 `(ledgerSyncId, syncId)`** —— 同一个 Owner 的分类/账户/标签，在 N 个共享账本下会存 **N 行**。而代码里有 6 处按 `syncId` 单独查这些表，用的是 `getSingleOrNull()`，一旦 N > 1 就抛 `StateError: Bad state: Too many elements`，把整轮 pull/push 打断。

之前只共享 1 个账本时 N=1，所以一直没暴露；加到 3 个账本立刻必现。

**修法**：新增 `pickSharedMirrorRow()`（`transaction_sync_payload.dart`），统一按「本账本那行 → 第一行」取值，6 处全部改用它：

| 文件 | 位置 | 用途 |
|---|---|---|
| `lib/cloud/sync/sync_engine_apply.dart` | 分类 / account / toAccount 的 override 回填 | pull 应用交易 |
| 同上 | `_syncTransactionTags` | tag override 回填（新增 `ledgerSyncId` 命名参数） |
| `lib/cloud/sync/transaction_sync_payload.dart` | 分类 / account / toAccount 的冗余名字字段 | push 序列化交易 |
| `lib/data/repositories/local/local_account_repository.dart` | `getSharedAccountBySyncId` | synthetic 账户反查 |

**注意**：镜像表「按账本各存一套」是上游设计，本次不改；修的是「按 syncId 单独查」的写法。以后凡是查 `sharedLedger*` 都禁止用 `getSingleOrNull()`。

---

## 4.22.0 (2026-12-02)

### 新增：分类管理里两个维护工具

菜单路径「分类管理 → 右上角工具菜单」，与「收支图标对齐」并排，都是先预览再确认。

**① 清理无归属分类**：删掉 `ledger_id` 为空、或指向已不存在账本的分类。判定上做了三层保护——转账分类跳过、仍被任何账目引用的跳过、子分类被引用的父级也保留（`deleteCategoriesByIds` 会连带删 `parentId` 命中的子行，不保父级会误删）。删除后照常触发一次 sync，云端投影跟着清。

**② 账本内分类归属修正**：扫当前账本里 `category_id` 指向**其他账本**分类的账目，按「同名 + 同收支」批量改回本账本分类。`ledger_id` 为 null 的内部虚拟分类（转账）不参与判定，避免把每笔转账都当成错归属。只改本地 `category_id`，不动金额/时间/账户/备注，也不触发 sync（上传 payload 用的是分类 syncId，本地 int id 不进同步包）。

### 改进：共享账本 Editor 记账页分类收敛到「本账本用过的」

服务端 `/shared-resources` 是**按 owner 而不是按账本**返回分类的，Editor 拉下来的镜像实际是 owner 全部账本的分类并集。以前这些分类会全部铺在记账页上，很容易在「家庭账本」里记进「投资账本」的分类——金额时间都对，只有分类维度串了，而且当事人自己看不出来。

现在 Editor + 共享账本默认只显示本账本历史用过的分类（按 `category_sync_id_override` 统计，二级分类会连带保留祖先链）。「更多分类」弹层底部新增切换：「显示全部分类 / 只看本账本用过的分类」。还没记过账时自动退回全量，否则第一笔记不了。

> 这只是缓解，不是根治。彻底解决要服务端投影表加 `ledger_sync_id` 并按账本过滤，属于后续可选项。

### 修复：邀请分享链接指向上游作者域名

服务端返回的 `share_url` 固定是 `https://count.beejz.com/invite/<code>`，自建服务器场景下会把对方导到别人的站点。改为用当前配置的 `beecountCloudBaseUrl` 重拼，只保留服务端给的路径。

---

## 4.21.0 (2026-12-01)

### 修复：桌面小组件整张卡片全透明

**现象**：小组件能在选择器里添加，放到桌面后完全透明。收支速览、最近交易、综合仪表盘、快速记账、蜜蜂轨迹全部如此。

**原因**：不是渲染问题（Flutter 渲染出的 PNG 完全正常），是小米 HyperOS 的 launcher 解析不了我们发过去的 RemoteViews。上游 #664 把原生原来用的 `setImageViewBitmap` 换成了 `Icon` + 双图标 `RemoteViews.setIcon(id, "setImageIcon", light, dark)`，这个 API 生成的是 `NightModeReflectionAction`（parcel `tag=30`），而 HyperOS 用 Rust 重写的解析器（`hyos_spawner`）不认识该 tag：

```
[RV_DESER] NightModeReflectionAction read_from_parcel failed: BAD_VALUE
[RV_DESER] read_actions_from_parcel failed: BAD_VALUE
[RV_DESER] RemoteViews::read_from_parcel FAILED (top-level)
```

反序列化一失败，**整份 RemoteViews 被丢弃**，卡片留在初始空布局 → 全透明。因为失败发生在 launcher 进程，App 侧完全无感：`onUpdate` 正常、`updateAppWidget` 返回成功、日志中心零报错。

**修复**：`WidgetArtwork.kt` 改回 `setImageViewBitmap`（`BitmapReflectionAction`，任何 launcher 都支持），按当前深色/浅色模式只选一张，避免两张位图撞 launcher 单组件预算；`<API31` 两个 ImageView id 都设（深色布局换了 id）。`setImageViewIcon` / `setIcon(…)` 双图标写法全部移除，并在代码里留了禁止回退的注释。

### 修复：小组件内分类图标改字体图标

`widgetCategoryIcon` 之前走 `CategoryIconGlyph`，内部是 `SvgPicture.asset`（异步解码）。桌面小组件是**离屏同步渲染**，`build/layout` 完立刻 `toImage()`，那一帧 SVG 还是空的。改用字体图标 `Icon(IconData)`，并把 `color:<Lucide>` 经新增的 `CategoryIconStyle.legacyKeyOf()` 反查回旧持久化键，再按分类强调色着色。

> 这两条一起构成硬约束，以后改小组件必须遵守：Flutter 侧不能出现任何异步资源（SVG / 网络图 / FutureBuilder），原生侧只能用 `setImageViewBitmap`。

---

## 4.20.0 (2026-12-01)

### 修复：分类图标在多处仍显示旧图标

定制版的彩色图标存成 `color:<Lucide名>`，旧的 `CategoryService.getCategoryIcon()` 只认 Material 白名单，遇到彩色值会兜底成 `Icons.category`，于是这些位置显示的还是官方旧图标。

- **月 / 年 / 账本账单分享海报**（`poster_projection.dart`）：分类排行图标改走 `CategoryIconGlyph`，四种海报一次性修好
- **年度报告页**分类排行（`annual_report_sections.dart`）
- **预算页**分类预算条目（`category_budget_tile.dart`）
- **桌面小组件**分类图标兜底（`widget_view_style.dart`）；recent / dashboard 卡片同步生效
- **`CategoryIconWidget`** 本身补上 `color:` 彩色分支，此前它只处理 `iconType='custom'`，所有调用它的位置都会退化成旧图标

### 新增：包版本号

`pubspec.yaml` 由 `0.0.1` 改为 `4.20.0+20`，`versionCode=20`。此前 apk17/18/19 在系统里完全一样，装完无法区分。

---

## 未编号历史（4.20.0 之前）

- **apk19**：收支同名分类图标一键对齐（分类管理 → 工具菜单）
- **apk18**：云服务地址支持多入口切换；分类严格绑定账本；记账页分类即时置顶；周期账单分类只取本账本；分类整套复制
- **apk17 及更早**：免密本地登录、固定签名、云服务地址可配置、会员/配额限制全开
