import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/bcs.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';

/// 添加 / 编辑健康记录。按类型动态展示字段。
class HealthRecordFormPage extends ConsumerStatefulWidget {
  const HealthRecordFormPage({
    super.key,
    this.existingId,
    this.initialType,
    this.initialDate,
    this.initialValue,
    this.initialSymptoms,
    this.initialSeverity,
  });

  final String? existingId;

  /// 「记一笔」里已经填好的内容。
  final String? initialValue;
  final String? initialSymptoms;
  final String? initialSeverity;

  /// 新建时预填的日期（日历页带入）。
  final DateTime? initialDate;
  final String? initialType;

  @override
  ConsumerState<HealthRecordFormPage> createState() =>
      _HealthRecordFormPageState();
}

class _HealthRecordFormPageState extends ConsumerState<HealthRecordFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _valueController = TextEditingController();
  final _textController = TextEditingController();
  final _diagnosisController = TextEditingController();
  final _costController = TextEditingController();
  final _notesController = TextEditingController();
  String? _linkedExpenseId;

  static const _kSymptomPresets = [
    '软便/腹泻',
    '呕吐',
    '食欲下降',
    '精神萎靡',
    '打喷嚏/咳嗽',
    '眼鼻分泌物',
    '排尿异常',
    '皮肤抓挠',
  ];
  static const _kSeverityPresets = ['轻度观察', '明显异常', '持续加重'];

  HealthRecordType _type = HealthRecordType.weight;
  DateTime _date = DateTime.now();
  int? _cycleDays;
  String _symptomSeverity = '';
  bool _showAllTypes = true;
  List<String> _imagePaths = [];
  bool _loading = true;
  bool _saving = false;
  String _snapText = '';
  String _snapState = '';
  String _petId = '';

  bool get _isEdit => widget.existingId != null;

  @override
  void initState() {
    super.initState();
    // 未指定类型时默认「体重」（最常记）；fromName(null) 会落到「其他」。
    if (widget.initialType != null) {
      _type = HealthRecordType.fromName(widget.initialType);
    }
    _date = widget.initialDate ?? DateTime.now();
    _showAllTypes = widget.initialType == null && widget.existingId == null;
    _load();
  }

  List<String> _parseSymptomTokens(String raw) => raw
      .split(RegExp(r'[、，,;；]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  void _toggleSymptomTag(String tag) {
    HapticFeedback.selectionClick();
    final tokens = _parseSymptomTokens(_diagnosisController.text);
    if (tokens.contains(tag)) {
      tokens.remove(tag);
    } else {
      tokens.add(tag);
    }
    final next = tokens.join('、');
    setState(() {
      _diagnosisController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    });
  }

  String _textSnap() => FormExitGuard.snapshot([
        _valueController,
        _textController,
        _diagnosisController,
        _costController,
        _notesController,
      ]);

  String _stateSnap() =>
      '${_type.name}|${_date.year}-${_date.month}-${_date.day}|$_cycleDays|$_symptomSeverity|${_imagePaths.join('\u0000')}';

  Future<void> _load() async {
    final pet = ref.read(currentPetProvider);
    _petId = pet?.id ?? '';
    if (!_isEdit) {
      _valueController.text = widget.initialValue ?? '';
      _diagnosisController.text = widget.initialSymptoms ?? '';
      _symptomSeverity = widget.initialSeverity ?? '';
    }
    if (widget.existingId != null) {
      final record =
          await ref.read(healthRepoProvider).getById(widget.existingId!);
      if (record != null && mounted) {
        _petId = record.petId;
        _type = record.type;
        _date = record.date;
        _cycleDays = record.cycleDays;
        _imagePaths = [...record.imagePaths];
        if (record.value != null) {
          _valueController.text = record.value! == record.value!.toInt()
              ? record.value!.toInt().toString()
              : record.value.toString();
        }
        if (record.type == HealthRecordType.symptom) {
          _symptomSeverity = record.textValue ?? '';
        } else {
          _textController.text = record.textValue ?? '';
        }
        _diagnosisController.text = record.diagnosis ?? '';
        _notesController.text = record.notes ?? '';
        final linked = (await ref.read(expenseRepoProvider).getAll())
            .where((e) => e.relatedRecordId == widget.existingId)
            .firstOrNull;
        if (linked != null) {
          _linkedExpenseId = linked.id;
          _costController.text =
              (linked.amount % 100 == 0 && linked.amount >= 100)
                  ? (linked.amount ~/ 100).toString()
                  : (linked.amount / 100).toString();
        }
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
    _valueController.dispose();
    _textController.dispose();
    _diagnosisController.dispose();
    _costController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickImages() async {
    final paths =
        await ImageStore.pickFromGallery(maxCount: 6 - _imagePaths.length);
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

    if (_petId.isEmpty) {
      showAutoToast(context, '请先添加宠物');
      return;
    }
    setState(() => _saving = true);
    final recordId = widget.existingId ?? const Uuid().v4();
    try {
      double? value;
      if (_type.hasValue) {
        value = double.tryParse(_valueController.text.trim());
        if (value == null) {
          showAutoToast(context, '请填写数值');
          return;
        }
      }
      final savedTextValue = _type == HealthRecordType.symptom
          ? (_symptomSeverity.trim().isEmpty ? null : _symptomSeverity.trim())
          : (_textController.text.trim().isEmpty
              ? null
              : _textController.text.trim());
      await ref.read(healthRepoProvider).upsert(
            HealthRecord(
              id: recordId,
              petId: _petId,
              type: _type,
              date: DateTime(_date.year, _date.month, _date.day),
              value: value,
              textValue: savedTextValue,
              diagnosis: _diagnosisController.text.trim().isEmpty
                  ? null
                  : _diagnosisController.text.trim(),
              cycleDays: _type.supportsCycle ? _cycleDays : null,
              notes: _notesController.text.trim().isEmpty
                  ? null
                  : _notesController.text.trim(),
              imagePaths: _imagePaths,
              createdAt: DateTime.now(),
              updatedAt: DateTime.now(),
            ),
          );
      if (_type == HealthRecordType.vetVisit) {
        await _syncLinkedExpense(recordId);
      }
      await _resyncReminders();
      autoPushIfNeeded(ref, _petId);
      if (mounted) {
        HapticFeedback.mediumImpact();
        showAutoToast(context, '已保存');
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
      title: '删除这条记录？',
      content: '删除后不可恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true) return;
    await ref.read(healthRepoProvider).delete(widget.existingId!);
    if (_linkedExpenseId != null) {
      try {
        await ref.read(expenseRepoProvider).delete(_linkedExpenseId!);
      } catch (_) {}
    }
    await _resyncReminders();
    autoPushIfNeeded(ref, _petId);
    if (mounted) {
      showAutoToast(context, '已删除');
      context.pop();
    }
  }

  Future<void> _syncLinkedExpense(String recordId) async {
    final repo = ref.read(expenseRepoProvider);
    final costYuan = double.tryParse(_costController.text.trim());
    if (costYuan != null && costYuan > 0) {
      final hospital = _textController.text.trim();
      final diag = _diagnosisController.text.trim();
      final title = diag.isEmpty
          ? (hospital.isEmpty ? '就诊' : '$hospital就诊')
          : (hospital.isEmpty ? '就诊 · $diag' : '$hospital · $diag');
      await repo.upsert(
        Expense(
          id: _linkedExpenseId ?? '',
          petId: _petId,
          category: ExpenseCategory.medical,
          title: title,
          amount: (costYuan * 100).round(),
          date: _date,
          relatedRecordId: recordId,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
    } else if (_linkedExpenseId != null) {
      await repo.delete(_linkedExpenseId!);
    }
  }

  Future<void> _resyncReminders() async {
    final pet = await ref.read(petRepoProvider).getById(_petId);
    if (pet == null) return;
    final settings = ref.read(appSettingsProvider);
    try {
      await NotificationService.syncPetReminders(
        pet,
        await ref.read(healthRepoProvider).getByPet(_petId),
        enabled: settings.reminderEnabled,
        daysBefore: settings.reminderDaysBefore,
      );
    } catch (_) {}
    try {
      await rescheduleDailyDigest(ref.read);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (_loading) return Scaffold(body: loadingView);
    final typeColor = recordTypeColor(_type, p);
    final petName = (ref.watch(petsProvider).valueOrNull ?? const <Pet>[])
        .where((e) => e.id == _petId)
        .firstOrNull
        ?.name;
    final activeSymptomTokens = _parseSymptomTokens(_diagnosisController.text);

    return FormExitGuard(
      dirty: () => _textSnap() != _snapText || _stateSnap() != _snapState,
      child: PageScaffold(
        showBack: true,
        title: _isEdit ? '编辑记录' : '健康记录',
        titleWidget: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: typeColor.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Icon(
                recordTypeIcon(_type),
                size: 16,
                color: typeColor,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _isEdit ? '编辑记录' : '健康记录',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.title(p.textPrimary),
                  ),
                  // 多宠家庭防记错：始终标明这条记到谁名下。
                  if (petName != null)
                    Text(
                      '记到 $petName 名下',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.captionSm(p.textSecondary),
                    ),
                ],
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
              tooltip: '删除记录',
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
              if (!_showAllTypes)
                Card(
                  margin: EdgeInsets.zero,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _showAllTypes = true);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: typeColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Icon(
                              recordTypeIcon(_type),
                              size: 15,
                              color: typeColor,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '记录类型：',
                            style: AppTheme.footnote(p.textSecondary),
                          ),
                          Text(
                            _type.label,
                            style: AppTheme.cardTitle(p.textPrimary).copyWith(
                              fontSize: 14,
                              color: typeColor,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '切换类型',
                            style: AppTheme.captionSm(p.textSecondary),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            PhosphorIconsBold.caretDown,
                            size: 14,
                            color: p.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                FormSection(
                  label: '记录类型',
                  subtitle: '选好后只显示这个类型要填的字段',
                  trailing: (widget.initialType != null || _isEdit)
                      ? GestureDetector(
                          onTap: () => setState(() => _showAllTypes = false),
                          child: Text(
                            '收起',
                            style: AppTheme.captionSm(p.accentText),
                          ),
                        )
                      : null,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: HealthRecordType.values
                        .map(
                          (t) => SelectChip(
                            t.label,
                            icon: recordTypeIcon(t),
                            selected: _type == t,
                            onSelected: (_) => setState(() {
                              _type = t;
                              if (widget.initialType != null) {
                                _showAllTypes = false;
                              }
                            }),
                          ),
                        )
                        .toList(),
                  ),
                ),
              const SizedBox(height: 12),
              if (_type == HealthRecordType.weight)
                FormSection(
                  label: '体重',
                  child: UnitInput(
                    controller: _valueController,
                    label: '数值',
                    hint: '如 5.2',
                    unit: 'kg',
                    textInputAction: TextInputAction.next,
                    validator: (v) =>
                        double.tryParse(v?.trim() ?? '') == null ? '请输入数字' : null,
                  ),
                ),
              if (_type == HealthRecordType.bcs)
                FormSection(
                  label: '体型评分（1-9 分）',
                  child: _BcsSelector(
                    initial: double.tryParse(_valueController.text)?.toInt(),
                    onChanged: (score) => setState(() {
                      _valueController.text = score.toString();
                    }),
                  ),
                ),
              if (_type.supportsCycle)
                FormSection(
                  label: _type == HealthRecordType.vaccine ? '疫苗信息' : '驱虫信息',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextFormField(
                        controller: _textController,
                        maxLength: 100,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: _type == HealthRecordType.vaccine
                              ? '疫苗名称'
                              : '驱虫药名称（可选）',
                          hintText: _type == HealthRecordType.vaccine
                              ? '如 狂犬疫苗 / 卫佳伍'
                              : '如 拜宠清 / 大宠爱',
                          counterText: '',
                        ),
                        style: AppTheme.body(p.textPrimary),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '下次间隔',
                        style: AppTheme.fieldLabel(p.textSecondary),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: const [
                          (30, '30天'),
                          (90, '3个月'),
                          (180, '6个月'),
                          (365, '1年'),
                        ]
                            .map(
                              (e) => SelectChip(
                                e.$2,
                                selected: _cycleDays == e.$1,
                                onSelected: (_) =>
                                    setState(() => _cycleDays = e.$1),
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _type == HealthRecordType.vaccine
                            ? '不选则默认 1 年'
                            : _type == HealthRecordType.dewormIn
                                ? '不选则默认 3 个月'
                                : '不选则默认 30 天',
                        style: AppTheme.captionSm(p.textSecondary),
                      ),
                    ],
                  ),
                ),
              if (_type == HealthRecordType.vetVisit)
                FormSection(
                  label: '就诊信息',
                  child: Column(
                    children: [
                      TextFormField(
                        controller: _textController,
                        maxLength: 100,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: '医院',
                          hintText: '如 安安宠医（万达店）',
                          counterText: '',
                        ),
                        style: AppTheme.body(p.textPrimary),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _diagnosisController,
                        maxLength: 100,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: '诊断 / 结论',
                          hintText: '如 轻度肠胃炎',
                          counterText: '',
                        ),
                        style: AppTheme.body(p.textPrimary),
                      ),
                      const SizedBox(height: 16),
                      UnitInput(
                        controller: _costController,
                        label: '本次花费',
                        hint: '如 260',
                        currencyPrefix: '¥',
                        helperText: '可选，填写后自动记入账本·医疗',
                      ),
                    ],
                  ),
                ),
              if (_type == HealthRecordType.medication)
                FormSection(
                  label: '用药信息',
                  child: TextFormField(
                    controller: _textController,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: '药品名称',
                      hintText: '如 益生菌 / 速诺',
                      counterText: '',
                    ),
                    style: AppTheme.body(p.textPrimary),
                  ),
                ),
              if (_type == HealthRecordType.symptom)
                FormSection(
                  label: '异常症状记录',
                  subtitle: '点击常见标签快速组合，同步呈现在就诊健康卡上',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '观察程度',
                        style: AppTheme.fieldLabel(p.textSecondary),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _kSeverityPresets.map((sev) {
                          return SelectChip(
                            sev,
                            selected: _symptomSeverity == sev,
                            onSelected: (_) {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _symptomSeverity =
                                    _symptomSeverity == sev ? '' : sev;
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '常见症状标签（可多选）',
                        style: AppTheme.fieldLabel(p.textSecondary),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _kSymptomPresets
                            .map(
                              (tag) => SelectChip(
                                tag,
                                selected: activeSymptomTokens.contains(tag),
                                onSelected: (_) => _toggleSymptomTag(tag),
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _diagnosisController,
                        maxLength: 200,
                        maxLines: 2,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: '症状描述',
                          hintText: '如 软便/腹泻、呕吐两次、精神不佳',
                          counterText: '',
                        ),
                        style: AppTheme.body(p.textPrimary),
                      ),
                    ],
                  ),
                ),
              // 「其他」类型没有专属字段，不留双倍间距。
              if (_type != HealthRecordType.other &&
                  _type != HealthRecordType.surgery)
                const SizedBox(height: 12),
              FormSection(
                label: '日期',
                child: FormDateField(
                  label: '记录日期',
                  value: _date,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now().add(const Duration(days: 1)),
                  onChanged: (d) => setState(() => _date = d),
                ),
              ),
              const SizedBox(height: 12),
              FormSection(
                label:
                    '备注与照片${_imagePaths.isEmpty ? '' : '（${_imagePaths.length}/6）'}',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFormField(
                      controller: _notesController,
                      maxLength: 2000,
                      maxLines: 3,
                      textInputAction: TextInputAction.newline,
                      decoration: const InputDecoration(labelText: '备注（可选）'),
                      style: AppTheme.body(p.textPrimary),
                    ),
                    const SizedBox(height: 12),
                    PhotoPickerStrip(
                      paths: _imagePaths,
                      maxCount: 6,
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

/// BCS 1-9 图解选择器：5 个健康分区着色 + 触诊描述卡。
class _BcsSelector extends StatelessWidget {
  const _BcsSelector({required this.initial, this.onChanged});

  final int? initial;
  final ValueChanged<int>? onChanged;

  Color _bandColor(ChongjiPalette p, int score) {
    if (score <= 2 || score >= 8) return p.danger;
    if (score == 5) return p.success;
    return p.warning;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var score = 1; score <= 9; score++)
              Expanded(
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onChanged?.call(score);
                  },
                  child: AspectRatio(
                    aspectRatio: 0.72,
                    child: AnimatedContainer(
                      duration: Motion.fast,
                      curve: Motion.curve,
                      margin: EdgeInsets.only(right: score == 9 ? 0 : 4),
                      decoration: BoxDecoration(
                        color: initial == score
                            ? _bandColor(p, score)
                            : p.surfaceAlt,
                        borderRadius: BorderRadius.circular(16),
                        border: initial == score
                            ? null
                            : Border.all(
                                color: score == 5
                                    ? p.success.withValues(alpha: 0.45)
                                    : p.divider,
                                width: score == 5 ? 1.2 : 0.8,
                              ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '$score',
                            style: AppTheme.bigNumber(
                              initial == score ? Colors.white : p.textPrimary,
                              size: 18,
                            ),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              bcsBand(score),
                              style: AppTheme.captionSm(
                                initial == score
                                    ? Colors.white.withValues(alpha: 0.92)
                                    : p.textSecondary,
                              ).copyWith(fontSize: 10),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (initial != null) ...[
          const SizedBox(height: 10),
          for (final level in kBcsLevels)
            if (level.score == initial)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _bandColor(p, level.score).withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(16),
                  border: Border(
                    left: BorderSide(
                      color: _bandColor(p, level.score),
                      width: 3,
                    ),
                  ),
                ),
                child: Text(
                  '${level.score}分（${level.band}）：${level.description}',
                  style: AppTheme.footnote(p.textPrimary),
                ),
              ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '摸肋骨 + 看腰线，选最接近的一档（5 分为理想体况）',
              style: AppTheme.captionSm(p.textSecondary),
            ),
          ),
      ],
    );
  }
}
