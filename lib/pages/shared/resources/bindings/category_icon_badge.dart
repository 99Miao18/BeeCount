import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';

import '../../../../data/db.dart';
import 'category_icon_glyph.dart';
import 'recording_category_icon.dart';

/// 列表 / 格子里的分类图标徽章。
///
/// 彩色图标自带一层淡色圆角底块，再套一层浅灰方框会形成「灰块 → 彩块 →
/// 线框」三层，既显得层级冗余又把图形压得很小。所以：
/// * 彩色图标：直接铺满徽章，不再画灰底；
/// * 线框图标：保留浅灰底，图形按 0.7 缩放，铺满会显得过粗。
class CategoryIconBadge extends StatelessWidget {
  const CategoryIconBadge(
      {super.key,
      required this.category,
      this.extent = 34,
      this.borderRadius = 12,
      this.color});

  /// null 表示「未分类」这类没有分类记录的行，画一个中性线框图标。
  final Category? category;

  /// 徽章边长。彩色图标会铺满这个尺寸。
  final double extent;
  final double borderRadius;

  /// 线框图标的颜色；彩色图标忽略。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final onSurface = color ?? Theme.of(context).colorScheme.onSurface;
    final current = category;
    final colored =
        current != null && CategoryIconStyle.accentOf(current.icon) != null;

    if (colored) {
      return SizedBox(
          width: extent,
          height: extent,
          child: RecordingCategoryIcon(
              category: current, size: extent, color: onSurface));
    }

    return Container(
        width: extent,
        height: extent,
        decoration: BoxDecoration(
            color: BeeCardTheme.of(context).soft,
            borderRadius: BorderRadius.circular(borderRadius)),
        child: Center(
            child: current == null
                ? BeeLineIcon('Shapes', size: extent * .7, color: onSurface)
                : RecordingCategoryIcon(
                    category: current, size: extent * .7, color: onSurface)));
  }
}
