# 更新记录

版本号规则：`4.<APK 序号>.0+<APK 序号>`，每出一次包把序号 +1。装完后可在「设置 → 关于」核对，文件名与 CI 产物名也会带上。

> 为什么不用 1.x：服务端 `/version` 的 `min_app_version` 是 `4.0.0`，`is_version_below()` 对 `major > 0` 的客户端逐个 sync 请求校验，低于就返回 426 强制升级。`0.0.1` 因 `major == 0` 被跳过才一直没被拦；一旦改成 `1.x` 会导致同步全线失败。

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
