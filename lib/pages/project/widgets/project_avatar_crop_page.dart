import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 项目头像裁剪页：拖动 / 双指放大缩小，取中间正方形。
///
/// 为什么自己写而不引 `image_cropper`：那个包要改 Android 的 Activity 配置和
/// iOS 的 pod，跨端构建风险大；这里用 `InteractiveViewer` + `RepaintBoundary`
/// 就够用（正方形视口 + 3x 截图 → 压到 256），零原生依赖。
class ProjectAvatarCropPage extends StatefulWidget {
  const ProjectAvatarCropPage({super.key, required this.source});

  final File source;

  /// 返回裁剪好的 PNG 字节；用户取消返回 null。
  static Future<Uint8List?> show(BuildContext context, File source) =>
      Navigator.of(context).push<Uint8List>(MaterialPageRoute<Uint8List>(
          fullscreenDialog: true,
          builder: (_) => ProjectAvatarCropPage(source: source)));

  @override
  State<ProjectAvatarCropPage> createState() => _ProjectAvatarCropPageState();
}

class _ProjectAvatarCropPageState extends State<ProjectAvatarCropPage> {
  final GlobalKey _boundaryKey = GlobalKey();
  final TransformationController _controller = TransformationController();
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final boundary =
          _boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        Navigator.of(context).pop();
        return;
      }
      // 3x 截图：视口在 380dp 左右时约 1140px，压到 256 足够清晰。
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (!mounted) return;
      Navigator.of(context)
          .pop(data == null ? null : data.buffer.asUint8List());
    } catch (_) {
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final side = (media.shortestSide * .86).clamp(200.0, 420.0);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(children: [
              TextButton(
                  onPressed:
                      _saving ? null : () => Navigator.of(context).pop(),
                  child: const Text('取消',
                      style: TextStyle(color: Colors.white))),
              const Spacer(),
              const Text('拖动 / 双指缩放',
                  style: TextStyle(color: Colors.white54, fontSize: 12)),
              const Spacer(),
              TextButton(
                  onPressed: _saving ? null : _confirm,
                  child: const Text('确定',
                      style: TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w600)))
            ]),
          ),
          Expanded(
            child: Center(
              child: SizedBox(
                width: side,
                height: side,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: RepaintBoundary(
                    key: _boundaryKey,
                    child: ColoredBox(
                      color: Colors.black,
                      child: InteractiveViewer(
                        transformationController: _controller,
                        minScale: 1,
                        maxScale: 6,
                        // 只在视口内平移，避免拖出黑边后截到空白。
                        boundaryMargin: EdgeInsets.zero,
                        constrained: true,
                        child: SizedBox(
                          width: side,
                          height: side,
                          child: Image.file(widget.source,
                              fit: BoxFit.cover, gaplessPlayback: true),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
            child: Text('头像会以正方形显示在项目列表与项目详情页',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Colors.white.withValues(alpha: .55), fontSize: 11)),
          )
        ]),
      ),
    );
  }
}
