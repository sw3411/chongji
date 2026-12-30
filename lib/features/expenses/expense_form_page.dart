import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/money.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';

/// 添加 / 编辑消费。
class ExpenseFormPage extends ConsumerStatefulWidget {
  const ExpenseFormPage({
    super.key,
    this.existingId,
    this.initialDate,
    this.initialAmount,
    this.initialCategory,
  });

  final String? existingId;

  /// 新建时预填的日期（日历页带入）。
  final DateTime? initialDate;

  /// 「记一笔」里已经填好的金额与分类。
  final String? initialAmount;
  final String? initialCategory;

  @override
  ConsumerState<ExpenseFormPage> createState() => _ExpenseFormPageState();
}

class _ExpenseFormPageState extends ConsumerState<ExpenseFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _notesController = TextEditingController();

  ExpenseCategory _category = ExpenseCategory.food;
  String? _petId;
  DateTime _date = DateTime.now();
  List<String> _imagePaths = [];
  bool _loading = true;
  String? _relatedRecordId;
  String _snapText = '';
  String _snapState = '';
  bool _saving = false;

  bool get _isEdit => widget.existingId != null;

  @override
  void initState() {
    super.initState();
    _date = widget.initialDate ?? DateTime.now();
    _load();
  }

  String _textSnap() => FormExitGuard.snapshot(
        [_titleController, _amountController, _notesController],
      );

  String _stateSnap() =>
      '${_category.name}|$_petId|${_date.year}-${_date.month}-${_date.day}|${_imagePaths.join('\u0000')}';

  Future<void> _load() async {
    if (widget.existingId != null) {
      final e = await ref.read(expenseRepoProvider).getById(widget.existingId!);
      if (e != null && mounted) {
        _category = e.category;
        _petId = e.petId;
        _date = e.date;
        _imagePaths = [...e.imagePaths];
        _titleController.text = e.title;
        _amountController.text = Money.toDecimalString(e.amount);
        _notesController.text = e.notes ?? '';
        _relatedRecordId = e.relatedRecordId;
      }
    } else {
      _petId = ref.read(currentPetProvider)?.id;
      _amountController.text = widget.initialAmount ?? '';
      if (widget.initialCategory != null) {
        _category = ExpenseCategory.fromName(widget.initialCategory);
      }
    }
    if (mounted) {
      _snapText = _textSnap();
      _snapState = _stateSnap();
      setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickImages() async {
    final paths =
        await ImageStore.pickFromGallery(maxCount: 3 - _imagePaths.length);
    if (paths.isNotEmpty && mounted) {
      setState(() => _imagePaths.addAll(paths));
    }
  }

  Future<void> _pickCamera() async {
    final path = await ImageStore.pickFromCamera();
    if (path != null && mounted) {
      setState(() => _imagePaths.add(path));
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;
    if (!await ensureWritable(ref, context, _petId)) return;
    if (!mounted) return;

    final amount = Money.parse(_amountController.text);
    if (amount == null) {
      showAutoToast(context, '请输入正确的金额');
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(expenseRepoProvider).upsert(
            Expense(
              id: widget.existingId ?? '',
              petId: _petId,
              category: _category,
              title: _titleController.text.trim().isEmpty
                  ? _category.label
                  : _titleController.text.trim(),
              amount: amount,
              date: DateTime(_date.year, _date.month, _date.day),
              notes: _notesController.text.trim().isEmpty
                  ? null
                  : _notesController.text.trim(),
              imagePaths: _imagePaths,
              relatedRecordId: _relatedRecordId,
              createdAt: DateTime.now(),
              updatedAt: DateTime.now(),
            ),
          );
      autoPushIfNeeded(ref, _petId);
      if (mounted) {
        HapticFeedback.mediumImpact();
        showAutoToast(context, '已记录 💰');
        context.pop();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    if (!await ensureWritable(ref, context, _petId)) return;
    if (!mounted) return;

    final confirmed = await showConfirmDialog(
      context,
      title: '删除这笔消费？',
      content: '删除后不可恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true) return;
    await ref.read(expenseRepoProvider).delete(widget.existingId!);
    autoPushIfNeeded(ref, _petId);
    if (mounted) {
      showAutoToast(context, '已删除');
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (_loading) return Scaffold(body: loadingView);
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];

    return FormExitGuard(
      dirty: () => _textSnap() != _snapText || _stateSnap() != _snapState,
      child: PageScaffold(
        title: _isEdit ? '编辑消费' : '记一笔消费',
        showBack: true,
        titleWidget: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: expenseCategoryColor(_category, p).withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Icon(
                expenseCategoryIcon(_category),
                size: 16,
                color: expenseCategoryColor(_category, p),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _isEdit ? '编辑消费' : '记一笔消费',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.largeTitle(p.textPrimary, size: 19),
              ),
            ),
          ],
        ),
        actions: [
          if (_isEdit)
            IconButton(
              icon: Icon(
                PhosphorIconsDuotone.trashSimple,
                color: p.danger,
              ),
              tooltip: '删除消费',
              onPressed: () {
                HapticFeedback.heavyImpact();
                _delete();
              },
            ),
        ],
        bottomNavigationBar: FormSaveBar(
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            children: [
              // 记账先记数：金额放第一位，新建时直接弹数字键盘。
              FormSection(
                label: '金额与事项',
                child: Column(
                  children: [
                    UnitInput(
                      controller: _amountController,
                      label: '金额',
                      hint: '0.00',
                      currencyPrefix: '¥ ',
                      autofocus: !_isEdit,
                      textInputAction: TextInputAction.next,
                      style: AppTheme.bigNumber(p.textPrimary, size: 26),
                      validator: (v) =>
                          Money.parse(v ?? '') == null ? '请输入金额' : null,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _titleController,
                      maxLength: 100,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        labelText: '事项（可选）',
                        hintText: '不填则记为「${_category.label}」',
                        counterText: '',
                      ),
                      style: AppTheme.body(p.textPrimary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FormSection(
                label: '分类',
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: ExpenseCategory.values
                      .map(
                        (c) => SelectChip(
                          c.label,
                          icon: expenseCategoryIcon(c),
                          selected: _category == c,
                          onSelected: (_) => setState(() => _category = c),
                        ),
                      )
                      .toList(),
                ),
              ),
              const SizedBox(height: 12),
              FormSection(
                label: '归属与日期',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SelectChip(
                          '全体',
                          selected: _petId == null,
                          onSelected: (_) => setState(() => _petId = null),
                        ),
                        ...pets.map(
                          (pet) => SelectChip(
                            pet.name,
                            selected: pet.id == _petId,
                            onSelected: (_) => setState(() => _petId = pet.id),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    FormDateField(
                      label: '日期',
                      value: _date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime.now().add(const Duration(days: 1)),
                      onChanged: (d) => setState(() => _date = d),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FormSection(
                label:
                    '备注与小票${_imagePaths.isEmpty ? '' : '（${_imagePaths.length}/3）'}',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFormField(
                      controller: _notesController,
                      maxLength: 2000,
                      maxLines: 2,
                      textInputAction: TextInputAction.newline,
                      decoration: const InputDecoration(
                        labelText: '备注（可选）',
                      ),
                      style: AppTheme.body(p.textPrimary),
                    ),
                    const SizedBox(height: 12),
                    PhotoPickerStrip(
                      paths: _imagePaths,
                      maxCount: 3,
                      itemSize: 72,
                      onPickGallery: _pickImages,
                      onPickCamera: _pickCamera,
                      onRemove: (path) =>
                          setState(() => _imagePaths.remove(path)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
