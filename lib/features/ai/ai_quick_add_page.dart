import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/ai/ai_client.dart';
import '../../core/ai/ai_service.dart';
import '../../core/ai/quick_add_local.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/money.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';

/// AI 一句话记录：自然语言（支持单事或复合多事）→ 可原位微调草稿卡 → 批量确认入库。
class AiQuickAddPage extends ConsumerStatefulWidget {
  const AiQuickAddPage({super.key, this.initialText});

  /// 从「记一笔」带来的一句话，打开后直接识别。
  final String? initialText;

  @override
  ConsumerState<AiQuickAddPage> createState() => _AiQuickAddPageState();
}

class _EditableDraftItem {
  _EditableDraftItem({
    required this.draft,
    required this.petId,
    required this.alsoCreateMedicalExpense,
  });

  QuickAddDraft draft;
  String? petId;
  bool alsoCreateMedicalExpense;
}

class _AiQuickAddPageState extends ConsumerState<AiQuickAddPage> {
  final _inputController = TextEditingController();
  bool _parsing = false;
  bool _saving = false;
  List<_EditableDraftItem> _items = [];
  String? _error;

  static const _uuid = Uuid();
  static const _examples = [
    '今天带豆豆打了狂犬疫苗花了200',
    '昨天称了体重5.4公斤，顺便买了180块猫粮',
    '上周六带它去海边玩了一下午',
    '体外驱虫了大宠爱',
  ];

  @override
  void initState() {
    super.initState();
    final text = widget.initialText?.trim() ?? '';
    if (text.isEmpty) return;
    _inputController.text = text;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _parse();
    });
  }

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  String? _resolveInitialPetId(QuickAddDraft draft, List<Pet> pets) {
    for (final pet in pets) {
      if (pet.name == draft.petName) return pet.id;
    }
    return ref.read(currentPetProvider)?.id ?? pets.firstOrNull?.id;
  }

  Future<void> _parse() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _parsing) return;
    setState(() {
      _parsing = true;
      _error = null;
      _items = [];
    });
    try {
      final pets = ref.read(petsProvider).valueOrNull ?? const <Pet>[];
      final names = pets.map((p) => p.name).toList();
      final localMulti = QuickAddLocalParser.parseMany(text, names);
      List<QuickAddDraft> drafts = const [];

      if (!ref.read(aiConfigProvider).isReady) {
        drafts = localMulti;
        if (drafts.isEmpty) {
          setState(
            () => _error = '这句话没认出来。本地模式支持：疫苗 / 驱虫 / 体重 / '
                '就诊 / 美容 / 游玩 / 生日 / 花费，也可用「，顺便」一次说多件事',
          );
          return;
        }
      } else if (localMulti.length > 1) {
        // 复合多事件句式：逐子句用 AI 解析（失败自动回退本地子句结果）。
        final clauses = text
            .split(
              RegExp(r'[；;\n]+|[，,]\s*(?:顺便|另外|同时|然后|又|还(?:有)?(?=\D))'),
            )
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        final resolved = <QuickAddDraft>[];
        for (var i = 0; i < clauses.length; i++) {
          try {
            final aiDraft =
                await ref.read(aiServiceProvider).quickAdd(clauses[i], names);
            resolved.add(aiDraft);
          } catch (_) {
            if (i < localMulti.length) resolved.add(localMulti[i]);
          }
        }
        drafts = resolved.isEmpty ? localMulti : resolved;
      } else {
        final single = await ref.read(aiServiceProvider).quickAdd(text, names);
        drafts = [single];
      }

      HapticFeedback.lightImpact();
      setState(() {
        _items = [
          for (final d in drafts)
            _EditableDraftItem(
              draft: d,
              petId: _resolveInitialPetId(d, pets),
              alsoCreateMedicalExpense:
                  d.kind == QuickAddKind.health && (d.amountYuan ?? 0) > 0,
            ),
        ];
      });
    } on AiException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '解析失败：$e');
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _confirm() async {
    if (_items.isEmpty || _saving) return;
    final pets = ref.read(petsProvider).valueOrNull ?? const <Pet>[];
    if (pets.isEmpty) {
      showAutoToast(context, '请先添加宠物');
      return;
    }

    setState(() => _saving = true);
    final syncedPets = <String>{};
    var needDigestResync = false;
    try {
      for (final item in _items) {
        final draft = item.draft;
        Pet? pet;
        for (final p in pets) {
          if (p.id == item.petId) {
            pet = p;
            break;
          }
        }
        pet ??= ref.read(currentPetProvider) ?? pets.first;
        if (!mounted) return;
        if (!await ensureWritable(ref, context, pet.id)) return;

        switch (draft.kind) {
          case QuickAddKind.health:
            final recordId = _uuid.v4();
            await ref
                .read(healthRepoProvider)
                .upsert(_draftToHealthRecord(draft, pet.id, id: recordId));
            final amountYuan = draft.amountYuan ?? 0;
            if (item.alsoCreateMedicalExpense && amountYuan > 0) {
              final now = DateTime.now();
              await ref.read(expenseRepoProvider).upsert(
                    Expense(
                      id: '',
                      petId: pet.id,
                      category: ExpenseCategory.medical,
                      title: draft.title.isEmpty
                          ? draft.healthType.label
                          : draft.title,
                      amount: (amountYuan * 100).round(),
                      date: DateTime(
                        draft.date.year,
                        draft.date.month,
                        draft.date.day,
                      ),
                      relatedRecordId: recordId,
                      notes: draft.notes.isEmpty ? null : draft.notes,
                      createdAt: now,
                      updatedAt: now,
                    ),
                  );
            }
            needDigestResync = true;
            break;
          case QuickAddKind.expense:
            await ref
                .read(expenseRepoProvider)
                .upsert(_draftToExpense(draft, pet.id));
            break;
          case QuickAddKind.moment:
            await ref
                .read(momentRepoProvider)
                .upsert(_draftToMoment(draft, pet.id));
            break;
        }
        syncedPets.add(pet.id);
      }

      if (needDigestResync) {
        await rescheduleDailyDigest(ref.read);
      }
      for (final pid in syncedPets) {
        await autoPushIfNeeded(ref, pid);
      }
      HapticFeedback.mediumImpact();
      if (mounted) {
        showAutoToast(
          context,
          _items.length > 1 ? '已批量保存 ${_items.length} 条记录 ✅' : '已保存 ✅',
        );
        context.pop();
      }
    } catch (e) {
      if (mounted) showAutoToast(context, '保存失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editDate(_EditableDraftItem item) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: item.draft.date.isAfter(now) ? now : item.draft.date,
      firstDate: DateTime(now.year - 20),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() => item.draft = item.draft.copyWith(date: picked));
    }
  }

  Future<void> _editCategoryOrType(_EditableDraftItem item) async {
    final d = item.draft;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) {
        final p = sheetCtx.palette;
        return StatefulBuilder(
          builder: (sheetCtx, setSheet) {
            final cur = item.draft;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('调整记录归类', style: AppTheme.title(p.textPrimary)),
                    const SizedBox(height: 12),
                    AppSegmentedControl<QuickAddKind>(
                      expand: true,
                      value: cur.kind,
                      items: const [
                        (
                          value: QuickAddKind.health,
                          label: '健康记录',
                          icon: PhosphorIconsDuotone.heartbeat,
                        ),
                        (
                          value: QuickAddKind.expense,
                          label: '消费账本',
                          icon: PhosphorIconsDuotone.wallet,
                        ),
                        (
                          value: QuickAddKind.moment,
                          label: '生活时刻',
                          icon: PhosphorIconsDuotone.camera,
                        ),
                      ],
                      onChanged: (k) {
                        setState(() {
                          item.draft = item.draft.copyWith(kind: k);
                        });
                        setSheet(() {});
                      },
                    ),
                    const SizedBox(height: 14),
                    if (cur.kind == QuickAddKind.health)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final t in HealthRecordType.values)
                            SelectChip(
                              t.label,
                              selected: cur.healthType == t,
                              onSelected: (_) {
                                setState(() {
                                  item.draft = item.draft.copyWith(
                                    healthType: t,
                                    title: cur.title == d.healthType.label
                                        ? t.label
                                        : cur.title,
                                  );
                                });
                                Navigator.pop(sheetCtx);
                              },
                            ),
                        ],
                      )
                    else if (cur.kind == QuickAddKind.expense)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final c in ExpenseCategory.values)
                            SelectChip(
                              c.label,
                              selected: cur.expenseCategory == c,
                              onSelected: (_) {
                                setState(() {
                                  item.draft =
                                      item.draft.copyWith(expenseCategory: c);
                                });
                                Navigator.pop(sheetCtx);
                              },
                            ),
                        ],
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final m in MomentType.values)
                            SelectChip(
                              m.label,
                              selected: cur.momentType == m,
                              onSelected: (_) {
                                setState(() {
                                  item.draft =
                                      item.draft.copyWith(momentType: m);
                                });
                                Navigator.pop(sheetCtx);
                              },
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _editFields(_EditableDraftItem item) async {
    final d = item.draft;
    final titleCtl = TextEditingController(text: d.title);
    final valueCtl = TextEditingController(
      text: d.value == null ? '' : d.value.toString(),
    );
    final amountCtl = TextEditingController(
      text: d.amountYuan == null ? '' : d.amountYuan.toString(),
    );
    final notesCtl = TextEditingController(text: d.notes);

    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('微调草稿内容'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtl,
                decoration: const InputDecoration(labelText: '标题 / 事项'),
              ),
              if (d.kind == QuickAddKind.health &&
                  (d.healthType == HealthRecordType.weight ||
                      d.healthType == HealthRecordType.bcs)) ...[
                const SizedBox(height: 12),
                UnitInput(
                  controller: valueCtl,
                  label: d.healthType == HealthRecordType.bcs ? '体型评分' : '体重',
                  unit: d.healthType == HealthRecordType.bcs ? '分' : 'kg',
                ),
              ],
              if (d.kind == QuickAddKind.expense ||
                  d.kind == QuickAddKind.health) ...[
                const SizedBox(height: 12),
                UnitInput(
                  controller: amountCtl,
                  label: '金额（可选）',
                  currencyPrefix: '¥',
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: notesCtl,
                maxLines: 2,
                decoration: const InputDecoration(labelText: '备注'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('应用修改'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      final parsedVal = double.tryParse(valueCtl.text.trim());
      final parsedAmt = double.tryParse(amountCtl.text.trim());
      setState(() {
        item.draft = d.copyWith(
          title: titleCtl.text.trim(),
          value: parsedVal,
          clearValue: valueCtl.text.trim().isEmpty,
          amountYuan: parsedAmt,
          clearAmount: amountCtl.text.trim().isEmpty,
          notes: notesCtl.text.trim(),
        );
        if (item.draft.kind == QuickAddKind.health &&
            (item.draft.amountYuan ?? 0) > 0) {
          item.alsoCreateMedicalExpense = true;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final config = ref.watch(aiConfigProvider);
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];

    return PageScaffold(
      title: 'AI 一句话记录',
      showBack: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          if (!config.isReady) ...[
            StatusBanner(
              message:
                  '未配置 AI，当前使用本地规则解析常见句式（疫苗 / 驱虫 / 体重 / 就诊 / 美容 / 游玩 / 生日 / 花费）。',
              tone: StatusBannerTone.info,
              icon: PhosphorIconsDuotone.sparkle,
              actionLabel: '配置 AI',
              onAction: () => context.push('/settings/ai'),
            ),
            const SizedBox(height: 14),
          ],
          Text('说说发生了什么', style: AppTheme.title(p.textPrimary)),
          const SizedBox(height: 4),
          Text(
            '支持一次说多件事；解析后点按卡片上的日期、分类或数值即可直接微调',
            style: AppTheme.subhead(p.textSecondary),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _inputController,
            maxLines: 3,
            minLines: 2,
            maxLength: 300,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _parse(),
            decoration: const InputDecoration(
              hintText: '例如：今天给豆豆称重5.4公斤，顺便买了180块猫粮',
              counterText: '',
            ),
            style: AppTheme.body(p.textPrimary),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _parsing ? null : _parse,
            icon: _parsing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(AppTheme.onFill),
                    ),
                  )
                : const Icon(PhosphorIconsDuotone.sparkle),
            label: Text(_parsing ? '解析中…' : '解析'),
          ),
          const SizedBox(height: 14),
          Text('试试这些句式', style: AppTheme.label(p.textSecondary)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in _examples)
                SelectChip(
                  e,
                  selected: _inputController.text.trim() == e,
                  onSelected: (_) {
                    _inputController.text = e;
                    _parse();
                  },
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            StatusBanner(message: _error!, tone: StatusBannerTone.danger),
          ],
          if (_items.isNotEmpty) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                Text(
                  '解析草稿（${_items.length} 条 · 点胶囊可原位修改）',
                  style: AppTheme.label(p.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < _items.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              _DraftCard(
                draft: _items[i].draft,
                pets: pets,
                selectedPetId: _items[i].petId,
                onSelectPet: (id) => setState(() => _items[i].petId = id),
                alsoCreateMedicalExpense: _items[i].alsoCreateMedicalExpense,
                onToggleLinkedExpense: (v) =>
                    setState(() => _items[i].alsoCreateMedicalExpense = v),
                onEditDate: () => _editDate(_items[i]),
                onEditType: () => _editCategoryOrType(_items[i]),
                onEditFields: () => _editFields(_items[i]),
                onRemove: _items.length > 1
                    ? () => setState(() => _items.removeAt(i))
                    : null,
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed:
                        _saving ? null : () => setState(() => _items = []),
                    child: const Text('清空重写'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _saving ? null : _confirm,
                    child: Text(
                      _saving
                          ? '保存中…'
                          : (_items.length > 1
                              ? '确认保存 (${_items.length})'
                              : '确认保存'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 可原位交互微调的解析草稿预览卡。
class _DraftCard extends StatelessWidget {
  const _DraftCard({
    required this.draft,
    required this.pets,
    required this.selectedPetId,
    required this.onSelectPet,
    required this.alsoCreateMedicalExpense,
    required this.onToggleLinkedExpense,
    required this.onEditDate,
    required this.onEditType,
    required this.onEditFields,
    this.onRemove,
  });

  final QuickAddDraft draft;
  final List<Pet> pets;
  final String? selectedPetId;
  final ValueChanged<String> onSelectPet;
  final bool alsoCreateMedicalExpense;
  final ValueChanged<bool> onToggleLinkedExpense;
  final VoidCallback onEditDate;
  final VoidCallback onEditType;
  final VoidCallback onEditFields;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (String kindLabel, Color kindColor) = switch (draft.kind) {
      QuickAddKind.health => (
          '健康 · ${draft.healthType.label}',
          recordTypeColor(draft.healthType, p),
        ),
      QuickAddKind.expense => (
          '消费 · ${draft.expenseCategory.label}',
          expenseCategoryColor(draft.expenseCategory, p),
        ),
      QuickAddKind.moment => (
          '时刻 · ${draft.momentType.label}',
          momentTypeColor(draft.momentType, p),
        ),
    };
    final hasHealthExpense =
        draft.kind == QuickAddKind.health && (draft.amountYuan ?? 0) > 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                InkWell(
                  onTap: onEditType,
                  borderRadius: BorderRadius.circular(16),
                  child: TypeChip(
                    '$kindLabel ▾',
                    color: kindColor,
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: onEditDate,
                  borderRadius: BorderRadius.circular(16),
                  child: DatePill(
                    '${Fmt.dateCn(draft.date)} ▾',
                    color: p.accentText,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '微调标题与数值',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    PhosphorIconsDuotone.pencilSimple,
                    size: 17,
                    color: p.accentText,
                  ),
                  onPressed: onEditFields,
                ),
                if (onRemove != null)
                  IconButton(
                    tooltip: '移除此条',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      PhosphorIconsDuotone.x,
                      size: 17,
                      color: p.textTertiary,
                    ),
                    onPressed: onRemove,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            InkWell(
              onTap: onEditFields,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  draft.title.isEmpty ? '（点击填写标题）' : draft.title,
                  style: AppTheme.cardTitle(p.textPrimary),
                ),
              ),
            ),
            const SizedBox(height: 6),
            if (draft.kind == QuickAddKind.health) ...[
              if (draft.value != null)
                InfoRow(
                  '数值',
                  draft.healthType == HealthRecordType.bcs
                      ? '${draft.value!.toInt()} 分'
                      : '${draft.value} kg',
                ),
              if (draft.textValue.isNotEmpty) InfoRow('名称', draft.textValue),
              if (draft.cycleDays != null) InfoRow('周期', '${draft.cycleDays} 天'),
              if (hasHealthExpense)
                InfoRow(
                  '识别花费',
                  Money.format((draft.amountYuan! * 100).round()),
                ),
            ],
            if (draft.kind == QuickAddKind.expense && draft.amountYuan != null)
              InfoRow('金额', Money.format((draft.amountYuan! * 100).round())),
            if (draft.kind == QuickAddKind.moment && draft.location.isNotEmpty)
              InfoRow('地点', draft.location),
            if (draft.notes.isNotEmpty) InfoRow('备注', draft.notes),
            if (hasHealthExpense) ...[
              const SizedBox(height: 8),
              Divider(height: 1, color: p.divider),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: alsoCreateMedicalExpense,
                onChanged: (v) => onToggleLinkedExpense(v ?? false),
                title: Text(
                  '同时记入账本 · 医疗',
                  style: AppTheme.subhead(p.textPrimary),
                ),
                subtitle: Text(
                  '生成 ${Money.format((draft.amountYuan! * 100).round())} 关联消费记录',
                  style: AppTheme.captionSm(p.textSecondary),
                ),
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
              ),
            ],
            if (pets.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('保存到宠物档案', style: AppTheme.captionSm(p.textTertiary)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final pet in pets)
                    SelectChip(
                      pet.name,
                      selected: selectedPetId == pet.id,
                      onSelected: (_) => onSelectPet(pet.id),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// —— 草稿 → 领域对象 —— //

HealthRecord _draftToHealthRecord(
  QuickAddDraft d,
  String petId, {
  String id = '',
}) =>
    HealthRecord(
      id: id,
      petId: petId,
      type: d.healthType,
      date: DateTime(d.date.year, d.date.month, d.date.day),
      value: d.value,
      textValue: d.textValue.isEmpty ? null : d.textValue,
      cycleDays: d.cycleDays,
      notes: d.notes.isEmpty ? null : d.notes,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

Expense _draftToExpense(QuickAddDraft d, String petId) => Expense(
      id: '',
      petId: petId,
      category: d.expenseCategory,
      title: d.title.isEmpty ? d.expenseCategory.label : d.title,
      amount: ((d.amountYuan ?? 0) * 100).round(),
      date: DateTime(d.date.year, d.date.month, d.date.day),
      notes: d.notes.isEmpty ? null : d.notes,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

Moment _draftToMoment(QuickAddDraft d, String petId) => Moment(
      id: '',
      petId: petId,
      type: d.momentType,
      date: DateTime(d.date.year, d.date.month, d.date.day),
      title: d.title.isEmpty ? d.momentType.label : d.title,
      notes: d.notes.isEmpty ? null : d.notes,
      location: d.location.isEmpty ? null : d.location,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
