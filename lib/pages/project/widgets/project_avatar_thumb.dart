import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/sync_providers.dart' as sp;
import '../../../services/project/project_avatar_service.dart';

/// 项目头像缩略图。
///
/// 头像文件在云端（user-global 附件通道），本地只缓存；所以这个 widget 自己
/// 负责"缓存有就直接画，没有就按 fileId 拉一次"。**跨设备能显示的前提就是
/// 这里**：另一台手机只同步到标签名里的 fileId，图要靠它下载。
///
/// 下载失败/无云同步时静默回退到 [fallback]（首字 + 颜色），不打断列表渲染。
class ProjectAvatarThumb extends ConsumerStatefulWidget {
  const ProjectAvatarThumb({
    super.key,
    required this.fileId,
    required this.size,
    required this.radius,
    required this.fallback,
  });

  final String? fileId;
  final double size;
  final double radius;
  final Widget fallback;

  @override
  ConsumerState<ProjectAvatarThumb> createState() => _ProjectAvatarThumbState();
}

class _ProjectAvatarThumbState extends ConsumerState<ProjectAvatarThumb> {
  File? _file;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant ProjectAvatarThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fileId != widget.fileId) {
      _file = null;
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final id = widget.fileId;
    if (id == null || id.isEmpty) return;
    await ProjectAvatarService.warmUp();
    final cached = await ProjectAvatarService.cacheFile(id);
    if (cached.existsSync()) {
      if (mounted) setState(() => _file = cached);
      return;
    }
    try {
      final provider = await ref.read(sp.beecountCloudProviderInstance.future);
      if (provider == null) return;
      final bytes = await provider.downloadAttachment(fileId: id);
      if (bytes.isEmpty) return;
      await ProjectAvatarService.writeCache(id, bytes);
      if (mounted) setState(() => _file = cached);
    } catch (_) {
      // 静默：无网络 / 云端没有这个文件时保持首字头像。
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: file == null
            ? widget.fallback
            : Image.file(file,
                width: widget.size, height: widget.size, fit: BoxFit.cover),
      ),
    );
  }
}
