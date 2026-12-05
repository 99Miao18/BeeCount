import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:beecount_business_ui/beecount_business_ui.dart';
import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/db.dart';
import '../../l10n/app_localizations.dart';
import '../../providers.dart';
import '../../providers/sync_providers.dart' as sp;
import '../../services/billing/post_processor.dart';
import '../../services/data/tag_seed_service.dart';
import '../../services/project/project_avatar_service.dart';
import '../../services/project/project_tags.dart';
import 'widgets/project_avatar_crop_page.dart';
import '../tag/detail/bindings/tag_detail.dart' show tagDetailColor;
import '../tag/editor/bindings/tag_editor.dart';

/// 新建 / 编辑项目。
///
/// 项目不是独立实体，落库时用 [ProjectTags.storageName] 写入带前缀的标签名，
/// 因此校重名、写库、同步都复用标签那套逻辑，不需要额外通道。
class ProjectEditSheet extends ConsumerStatefulWidget {
  const ProjectEditSheet({super.key, this.project});
  final Tag? project;

  static Future<Tag?> show(BuildContext context, {Tag? project}) =>
      showModalBottomSheet<Tag>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          // 键盘弹起时 BeeSheet 会垫上 viewInsets；限高后剩余内容改为滚动，
          // 否则色板 + 保存键会顶出屏幕（Bottom overflowed）。
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .86),
          backgroundColor: BeeCardTheme.of(context).overlay,
          shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(25))),
          builder: (_) => ProjectEditSheet(project: project));

  @override
  ConsumerState<ProjectEditSheet> createState() => _ProjectEditSheetState();
}

class _ProjectEditSheetState extends ConsumerState<ProjectEditSheet> {
  late final _name = TextEditingController(
      text: ProjectTags.displayName(widget.project?.name ?? ''));
  late String _color =
      widget.project?.color ?? TagSeedService.getRandomColor();
  bool _saving = false;

  /// 云端头像文件 id（来自标签名里的 `|a=`），以及本次新选待上传的图片字节
  /// （裁剪 + 压缩后的最终结果，选完即上传）。
  String? _avatarId;
  Uint8List? _pickedBytes;
  bool _avatarBusy = false;

  @override
  void initState() {
    super.initState();
    _avatarId = widget.project == null
        ? null
        : ProjectTags.avatarIdOf(widget.project!.name);
    // 目录预热后 [ProjectAvatarService.cacheFileSync] 才能同步取缓存；
    // 预热完成后重建一次，否则首次打开编辑面板只能看到首字。
    unawaited(ProjectAvatarService.warmUp().then((_) {
      if (mounted) setState(() {});
    }));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// 选图 → 压缩 → 立刻上传，拿到云端 fileId 后写本地缓存。
  ///
  /// 上传失败不阻断保存：头像丢了可以再选一次，但项目名/颜色不该因为网络
  /// 抖动而存不下来。所以这里返回 null，由 [_save] 提示后继续保存。
  Future<void> _pickAvatar() async {
    if (_avatarBusy || _saving) return;
    final l = AppLocalizations.of(context);
    setState(() => _avatarBusy = true);
    try {
      final raw = await ProjectAvatarService.pick(ImageSource.gallery);
      if (raw == null || !mounted) return;
      // 先给用户裁剪/放大，再压到 256 方图 —— 直接压缩成方图会把主体裁掉。
      final cropped = await ProjectAvatarCropPage.show(context, raw);
      if (cropped == null || !mounted) return;
      final compressed =
          await ProjectAvatarService.compressBytes(cropped) ?? cropped;
      if (!mounted) return;
      setState(() => _pickedBytes = compressed);
      await _uploadAvatar(silent: false, l: l);
    } catch (e) {
      if (mounted) {
        showBeeToast(context, '${l.commonError}: $e', tone: BeeTone.error);
      }
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Future<String?> _uploadAvatar(
      {required bool silent, required AppLocalizations l}) async {
    final bytes = _pickedBytes;
    if (bytes == null) return _avatarId;
    try {
      final provider = await ref.read(sp.beecountCloudProviderInstance.future);
      if (provider == null) {
        if (!silent && mounted) {
          showBeeToast(context, l.projectAvatarCloudOnly, tone: BeeTone.warning);
        }
        return null;
      }
      final result = await provider.uploadCategoryIcon(
        bytes: bytes,
        fileName: 'project_avatar_${DateTime.now().millisecondsSinceEpoch}.jpg',
        mimeType: 'image/jpeg',
      );
      await ProjectAvatarService.writeCache(result.fileId, bytes);
      final previous = _avatarId;
      if (previous != null && previous != result.fileId) {
        await ProjectAvatarService.remove(previous);
      }
      if (mounted) setState(() => _avatarId = result.fileId);
      return result.fileId;
    } catch (e) {
      if (!silent && mounted) {
        showBeeToast(context, l.projectAvatarUploadFailed,
            tone: BeeTone.warning);
      }
      return null;
    }
  }

  void _removeAvatar() {
    if (_saving) return;
    final previous = _avatarId;
    setState(() {
      _avatarId = null;
      _pickedBytes = null;
    });
    if (previous != null) unawaited(ProjectAvatarService.remove(previous));
  }

  Future<void> _save() async {
    if (_saving) return;
    final l = AppLocalizations.of(context);
    // 「|」是账本钥匙的分隔符，名字里出现会把解析弄乱，直接剔除。
    final name = _name.text.trim().replaceAll(ProjectTags.scopeSeparator, '');
    if (name.isEmpty) {
      showBeeToast(context, l.projectNameRequired, tone: BeeTone.error);
      return;
    }
    setState(() => _saving = true);
    try {
      // 新建时把当前账本的钥匙编进名字（不同账本允许同名项目）；改名沿用
      // 原标签的钥匙，避免把项目「搬」到别的账本。
      final scope = widget.project == null
          ? await ref.read(currentProjectScopeProvider.future)
          : ProjectTags.parse(widget.project!.name).scope;
      // 本次新选了图但还没上传成功 → 再试一次（静默失败则保留原头像）。
      var avatarId = _avatarId;
      if (_pickedBytes != null) {
        avatarId = await _uploadAvatar(silent: true, l: l) ?? _avatarId;
      }
      final saved = await saveTagDraft(ref.read(repositoryProvider),
          name: ProjectTags.storageName(name,
              scope: scope, avatarId: avatarId),
          color: _color,
          existing: widget.project);
      if (!mounted) return;
      ref.read(tagListRefreshProvider.notifier).state++;
      final ledger = ref.read(currentLedgerIdProvider);
      if (ledger > 0) unawaited(PostProcessor.sync(ref, ledgerId: ledger));
      showBeeToast(context,
          widget.project == null ? l.projectCreateSuccess : l.projectUpdateSuccess,
          tone: BeeTone.success);
      Navigator.pop(context, saved);
    } on DuplicateTagName {
      if (mounted) {
        showBeeToast(context, l.tagNameDuplicate, tone: BeeTone.error);
      }
    } catch (e) {
      if (mounted) {
        showBeeToast(context, '${l.commonError}: $e', tone: BeeTone.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 头像方块：优先本次新选的文件，其次本地缓存；都没有则回退首字 + 颜色。
  Widget _avatarBox(
      {required double size,
      required double radius,
      required double fontSize}) {
    final picked = _pickedBytes;
    final cached =
        _avatarId == null ? null : ProjectAvatarService.cacheFileSync(_avatarId!);
    final file = (cached != null && cached.existsSync()) ? cached : null;
    final text = _name.text.trim();
    return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Container(
            width: size,
            height: size,
            color: tagDetailColor(_color, Colors.grey),
            alignment: Alignment.center,
            child: picked != null
                ? Image.memory(picked,
                    width: size, height: size, fit: BoxFit.cover)
                : file != null
                    ? Image.file(file,
                        width: size, height: size, fit: BoxFit.cover)
                    : Text(
                    text.isEmpty
                        ? ProjectTags.prefix
                        : text.substring(0, 1),
                    style: TextStyle(
                        fontSize: fontSize,
                        color: Colors.white,
                        fontWeight: FontWeight.w600))));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final colors = TagSeedService.getColorPalette();
    return BeeSheet(
        title: widget.project == null ? l.projectCreateTitle : l.projectEditTitle,
        footer: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: BeeButton(
                label: l.commonSave, onPressed: _saving ? null : _save)),
        child: SingleChildScrollView(
            // 色板三行，小屏 + 键盘时必须能滚，不能溢出到红黑条。
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
              BeeSurface(
                  child: Row(children: [
                _avatarBox(size: 34, radius: 10, fontSize: 15),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(
                        _name.text.trim().isEmpty
                            ? l.projectNameLabel
                            : _name.text.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)))
              ])),
              const SizedBox(height: 12),
              BeeSurface(
                  child: BeeField(
                      label: l.projectNameLabel,
                      hint: l.projectNameHint,
                      controller: _name,
                      maxLength: ProjectTags.maxNameLength,
                      onChanged: (_) => setState(() {}))),
              const SizedBox(height: 12),
              BeeSurface(
                  child: Row(children: [
                _avatarBox(size: 64, radius: 16, fontSize: 24),
                const SizedBox(width: 14),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                      Text(l.projectAvatarLabel,
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Text(l.projectAvatarHint,
                          style: TextStyle(
                              fontSize: 11, color: Theme.of(context).hintColor)),
                      const SizedBox(height: 8),
                      Row(children: [
                        BeeButton(
                            label: l.projectAvatarPick,
                            kind: BeeButtonKind.secondary,
                            compact: true,
                            onPressed:
                                (_avatarBusy || _saving) ? null : _pickAvatar),
                        if (_pickedBytes != null || _avatarId != null) ...[
                          const SizedBox(width: 8),
                          BeeButton(
                              label: l.projectAvatarRemove,
                              kind: BeeButtonKind.secondary,
                              compact: true,
                              onPressed: _saving ? null : _removeAvatar)
                        ]
                      ])
                    ]))
              ])),
              const SizedBox(height: 12),
              BeeSurface(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    Text(l.tagColorLabel,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),
                    BeeColorPalette<String>(
                        value: _color,
                        items: [
                          for (final hex in colors)
                            BeeColorOption(
                                value: hex,
                                color: tagDetailColor(hex, Colors.grey),
                                label: '${l.tagColorLabel} $hex')
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _color = value))
                  ])),
            ])));
  }
}
