import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'recording_components.dart';
import '../resources/categories/category_choice.dart';

/// Four columns in source order. Long labels span two cells and wrap within
/// that width. This widget never queries data or changes selection by itself.
class RecordingSubcategoryGrid extends StatelessWidget {
  const RecordingSubcategoryGrid({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.selectedAnchorKey,
    this.textScale = 1.0,
    this.columns = 4,
  });
  final List<BeeCategoryChoice> items;
  final String? selected;
  final ValueChanged<String> onSelected;
  final Key? selectedAnchorKey;

  /// 字体倍率（默认 1.0=11/10px）。记账页二级弹层 / 更多分类弹层用 1.35 / 1.25。
  final double textScale;

  /// 每行列数（默认 4）。记账页点一级分类后的二级网格用 2 列。
  final int columns;
  static const spacing = 5.0;
  static const minimumItemHeight = 44.0;

  /// 图标 + 间距随字号一起缩放，再加左右 padding 12。
  static double _labelChrome(double textScale) => (16 + 5) * textScale + 12.0;

  static int _span(BuildContext context, BeeCategoryChoice item, double cell,
      {double textScale = 1.0, int columns = 4}) {
    // Reserve selected weight so choosing a chip never changes its span.
    final text = RecordingSubcategoryChip.labelPainter(context, item.label,
        inlineDetail: item.inlineDetail,
        selected: true,
        maxLines: 1,
        textScale: textScale)
      ..layout();
    final tooLong = text.width + _labelChrome(textScale) > cell;
    final span = tooLong ? math.min(2, columns) : 1;
    text.dispose();
    return span;
  }

  /// Natural height of the recording chips before the parent limits scrolling.
  static double recordingHeightFor(BuildContext context,
      List<BeeCategoryChoice> items, double width, String? selected,
      {double textScale = 1.0, int columns = 4}) {
    final cell = (width - (columns - 1) * spacing) / columns;
    var used = 0;
    var runHeight = 0.0;
    var height = 0.0;
    for (final item in items) {
      final span =
          _span(context, item, cell, textScale: textScale, columns: columns);
      if (used + span > columns) {
        height += runHeight + spacing;
        used = 0;
        runHeight = 0;
      }
      final text = RecordingSubcategoryChip.labelPainter(context, item.label,
          inlineDetail: item.inlineDetail,
          selected: item.id == selected,
          textScale: textScale)
        ..layout(
            maxWidth: math.max(
                0,
                cell * span +
                    spacing * (span - 1) -
                    _labelChrome(textScale)));
      runHeight =
          math.max(runHeight, math.max(minimumItemHeight, text.height + 14));
      text.dispose();
      used += span;
    }
    return height + runHeight;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width = box.maxWidth;
        final cell = (width - (columns - 1) * spacing) / columns;
        return Wrap(spacing: spacing, runSpacing: spacing, children: [
          for (final item in items)
            Builder(builder: (context) {
              final span = _span(context, item, cell,
                  textScale: textScale, columns: columns);
              return SizedBox(
                  key: item.id == selected ? selectedAnchorKey : null,
                  width: cell * span + spacing * (span - 1),
                  child: ConstrainedBox(
                      constraints:
                          const BoxConstraints(minHeight: minimumItemHeight),
                      child: Opacity(
                          opacity: item.enabled ? 1 : .4,
                          child: Tooltip(
                              message: item.label,
                              child: RecordingSubcategoryChip(
                                  key:
                                      ValueKey('recording-category-${item.id}'),
                                  label: item.label,
                                  detail: item.detail,
                                  inlineDetail: item.inlineDetail,
                                  icon: SizedBox(
                                      width: 16 * textScale,
                                      height: 16 * textScale,
                                      child: item.icon),
                                  selected: item.id == selected,
                                  wrapLabel: true,
                                  textScale: textScale,
                                  onTap: item.enabled
                                      ? () => onSelected(item.id)
                                      : null)))));
            }),
        ]);
      });
}
