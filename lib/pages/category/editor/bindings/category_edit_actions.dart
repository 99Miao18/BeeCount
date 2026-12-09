part of '../../category_edit_page.dart';

mixin _CategoryEditActions on ConsumerState<CategoryEditPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  Timer? _debounce;
  bool _busy = false,
      _picking = false,
      _duplicate = false,
      _isSubCategory = false;
  String _icon = 'category';
  String? _customPath;
  bool _newImage = false;
  Future<String?>? _resolvedIcon;
  BeeCategoryIconSource _iconSource = BeeCategoryIconSource.preset;
  db.Category? _parent;
  bool get isEditing => widget.category != null;

  /// 定制：显式传入的账本优先（跨账本场景），否则用当前激活账本。
  int get _targetLedgerId =>
      widget.ledgerId ?? ref.read(currentLedgerIdProvider);
  @override
  void initState() {
    super.initState();
    final category = widget.category;
    _nameController = TextEditingController(text: category?.name ?? '');
    // 彩色图标（color:<Glyph>）也是合法值，不能因为查不到旧键就退回默认图标。
    final savedIcon = category?.icon;
    _icon = savedIcon != null &&
            (CategoryIconStyle.isColored(savedIcon) ||
                categoryLineIconNames.containsKey(savedIcon))
        ? savedIcon
        : 'category';
    _iconSource = category?.iconType == 'custom'
        ? BeeCategoryIconSource.custom
        : BeeCategoryIconSource.preset;
    _customPath = category?.customIconPath;
    _resolvePreview();
    _isSubCategory =
        category != null ? category.level == 2 : widget.parentCategory != null;
    _parent = widget.parentCategory;
    if (_isSubCategory && category?.parentId != null) {
      ref
          .read(repositoryProvider)
          .getCategoryById(category!.parentId!)
          .then((v) {
        if (mounted) setState(() => _parent = v);
      });
    }
    _nameController.addListener(() {
      _debounce?.cancel();
      if (_duplicate && mounted) setState(() => _duplicate = false);
      _debounce = Timer(const Duration(milliseconds: 500), _checkDuplicate);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _nameController.dispose();
    super.dispose();
  }

  void _resolvePreview() {
    final path = _customPath;
    _resolvedIcon = path == null
        ? null
        : path.startsWith('/')
            ? Future.value(path)
            : ref.read(categoryIconServiceProvider).resolveIconPath(path);
  }

  Future<void> _checkDuplicate() async {
    final name = _nameController.text.trim();
    if (name.isEmpty || _busy) return;
    try {
      final result = await ref.read(repositoryProvider).isCategoryNameDuplicate(
          name: name,
          kind: widget.kind,
          excludeId: widget.category?.id,
          ledgerId: _targetLedgerId);
      if (mounted && name == _nameController.text.trim()) {
        setState(() => _duplicate = result);
      }
    } catch (e, s) {
      logger.error('CategoryEditPage', '分类重名检查失败', e, s);
    }
  }

  Future<void> _message(String title, String message) =>
      showBeeDialog<void>(context,
          title: title,
          child: Text(message),
          actions: [
            BeeButton(
                label: AppLocalizations.of(context).commonOk,
                onPressed: () => Navigator.pop(context))
          ]);
  Future<void> _selectParent() async {
    final repo = ref.read(repositoryProvider), l = AppLocalizations.of(context);
    final future = () async {
      final categories = await repo.getAllCategories();
      final counts = await repo.getAllCategoryTransactionCounts();
      // 定制 v38：分类严格归属账本。每个账本都自带一整套模板分类，不过滤的话
      // 「餐饮」「大交通」会按账本数量重复堆成一长串，用户分不清哪个是本账本的。
      // （下面按当前账本 ledgerId 过滤，与上游的笔数统计并存。）
      var all = categories
          .where((c) =>
              c.kind == widget.kind && c.level == 1 && c.parentId == null)
          .toList();
      if (repo is LocalRepository) {
        final ledgerId = _targetLedgerId;
        all = all.where((c) => c.ledgerId == ledgerId).toList();
      }
      final parentsWithChildren = <int>{
        for (final item in categories)
          if (item.parentId != null) item.parentId!
      };
      return [
        for (final c in all)
          (
            category: c,
            count: counts[c.id] ?? 0,
            enabled:
                parentsWithChildren.contains(c.id) || (counts[c.id] ?? 0) == 0,
          )
      ];
    }();
    final selected = await showBeeSheet<db.Category>(context,
        title: l.categorySelectParentTitle,
        child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .6,
            child: FutureBuilder(
                future: future,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return BeeStatus(
                        label: l.v4RecordingCategoriesFailed,
                        tone: BeeTone.error,
                        action: BeeButton(
                            label: l.commonClose,
                            onPressed: () => Navigator.pop(context)));
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return BeeCategoryPicker(
                      immediate: true,
                      selected: _parent == null ? null : '${_parent!.id}',
                      items: [
                        for (final row in snapshot.data!)
                          BeeCategoryChoice(
                              id: '${row.category.id}',
                              label: CategoryUtils.getDisplayName(
                                  row.category.name, context),
                              icon: CategoryIconBadge(
                                  category: row.category, extent: 24),
                              enabled: row.enabled,
                              detail: row.count > 0
                                  ? l.tagTransactionCount(row.count)
                                  : null)
                      ],
                      searchLabel: l.searchCategoryHint,
                      emptyLabel: l.categoryEmpty,
                      confirmLabel: l.commonConfirm,
                      cancelLabel: l.commonCancel,
                      onConfirm: (id) => Navigator.pop(
                          context,
                          snapshot.data!
                              .firstWhere((row) => '${row.category.id}' == id)
                              .category),
                      onCancel: () => Navigator.pop(context));
                })));
    if (mounted && selected != null) setState(() => _parent = selected);
  }

  Future<void> _pickIcon() async {
    if (_picking || _busy) return;
    setState(() => _picking = true);
    final l = AppLocalizations.of(context);
    try {
      final file = await ref
          .read(categoryIconPickerProvider)
          .pick(context, ref.read(primaryColorProvider));
      if (file == null || !mounted) return;
      await ref.read(categoryIconServiceProvider).validateImage(file);
      if (!mounted) return;
      setState(() {
        _customPath = file.path;
        _newImage = true;
        _iconSource = BeeCategoryIconSource.custom;
        _resolvePreview();
      });
    } catch (e, s) {
      logger.error('CategoryEditPage', '选择自定义分类图标失败', e, s);
      if (mounted) await _message(l.categoryCustomIconError, '$e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _saveCategory() async {
    if (_busy || _picking || !(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final l = AppLocalizations.of(context);
    if (_isSubCategory && _parent == null) {
      await _message(l.categoryParentRequiredTitle, l.categoryParentRequired);
      return;
    }
    if (_iconSource == BeeCategoryIconSource.custom && _customPath == null) {
      await _message(l.categorySaveError, l.categoryCustomIconRequired);
      return;
    }
    // Guard before the first await, including the final uniqueness check.
    setState(() => _busy = true);
    final repo = ref.read(repositoryProvider),
        database = ref.read(databaseProvider);
    final service = ref.read(categoryIconServiceProvider);
    final name = _nameController.text.trim();
    try {
      if (await repo.isCategoryNameDuplicate(
          name: name,
          kind: widget.kind,
          excludeId: widget.category?.id,
          ledgerId: _targetLedgerId)) {
        if (mounted) {
          setState(() => _duplicate = true);
          await _message(l.categorySaveError, l.categoryNameDuplicate);
        }
        return;
      }
      if (!mounted) return;
      await database.transaction(() async {
        final id = widget.category?.id ??
            (_isSubCategory
                ? await repo.createSubCategory(
                    parentId: _parent!.id,
                    name: name,
                    kind: widget.kind,
                    icon: _icon,
                    ledgerId: _targetLedgerId)
                : await repo.createCategory(
                    name: name,
                    kind: widget.kind,
                    icon: _icon,
                    ledgerId: _targetLedgerId));
        if (_iconSource == BeeCategoryIconSource.custom && _newImage) {
          // Promotion may remove the temporary crop; retain its saved path for a
          // retry if a later database operation rolls back. Never remove old or
          // shared cached icons here; storage GC handles unreferenced files.
          _customPath = await service.saveCustomIcon(File(_customPath!), id);
          _newImage = false;
          _resolvePreview();
        }
        if (isEditing) {
          await repo.updateCategory(id,
              name: name,
              icon: _icon,
              parentId: _isSubCategory ? _parent?.id : null);
        }
        await repo.updateCategoryIcon(id,
            iconType: _iconSource == BeeCategoryIconSource.custom
                ? 'custom'
                : 'material',
            icon: _icon,
            customIconPath: _iconSource == BeeCategoryIconSource.custom
                ? _customPath
                : null);
      });
      if (!mounted) return;
      _refresh();
      showBeeToast(
          context,
          isEditing
              ? l.categoryUpdated(name)
              : _isSubCategory
                  ? l.categorySubCategoryCreated(name)
                  : l.categoryCreated(name),
          tone: BeeTone.success);
      Navigator.pop(context, true);
    } catch (e, s) {
      logger.error('CategoryEditPage', '保存分类失败', e, s);
      if (mounted) await _message(l.categorySaveError, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _refresh() {
    ref.read(categoryListRefreshProvider.notifier).state++;
    ref.invalidate(categoriesProvider);
    if (widget.kind == 'transfer') ref.invalidate(transferCategoryProvider);
    final ledgerId = _targetLedgerId;
    if (ledgerId > 0) unawaited(PostProcessor.sync(ref, ledgerId: ledgerId));
  }

  Future<void> _deleteCategory() async {
    if (!isEditing || _busy || _picking) return;
    setState(() => _busy = true);
    final l = AppLocalizations.of(context), repo = ref.read(repositoryProvider);
    try {
      var count = await repo.getTransactionCountByCategory(widget.category!.id);
      if (widget.category!.level == 1) {
        for (final c in await repo.getSubCategories(widget.category!.id)) {
          count += await repo.getTransactionCountByCategory(c.id);
        }
      }
      if (!mounted) return;
      if (count > 0) {
        await _message(
            l.categoryCannotDelete, l.categoryCannotDeleteMessage(count));
        return;
      }
      final confirmed = await showBeeConfirm(context,
          title: l.categoryDeleteConfirmTitle,
          message: l.categoryDeleteConfirmMessage(widget.category!.name),
          confirmLabel: l.commonDelete,
          cancelLabel: l.commonCancel,
          danger: true);
      if (!confirmed || !mounted) return;
      await repo.deleteCategory(widget.category!.id);
      if (!mounted) return;
      _refresh();
      showBeeToast(context, l.categoryDeleted(widget.category!.name),
          tone: BeeTone.success);
      Navigator.pop(context, true);
    } catch (e, s) {
      logger.error('CategoryEditPage', '删除分类失败', e, s);
      if (mounted) await _message(l.categoryDeleteError, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
