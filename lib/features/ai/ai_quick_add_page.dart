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

/// AI 一句话记录：自然语言 → 结构化草稿 → 选择宠物与关联记账 → 确认入库。
class AiQuickAddPage extends ConsumerStatefulWidget {
  const AiQuickAddPage({super.key});

  @override
  ConsumerState<AiQuickAddPage> createState() => _AiQuickAddPageState();
}

class _AiQuickAddPageState extends ConsumerState<AiQuickAddPage> {
  final _inputController = TextEditingController();
  bool _parsing = false;
  bool _saving = false;
  QuickAddDraft? _draft;
  String? _selectedPetId;
  bool _alsoCreateMedicalExpense = true;
  String? _error;

  static const _uuid = Uuid();
  static const _examples = [
    '今天带豆豆打了狂犬疫苗花了200',
    '昨天称了体重5.4公斤',
    '上周六带它去海边玩了一下午',
    '体外驱虫了大宠爱',
  ];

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
      _draft = null;
    });
    try {
      final pets = ref.read(petsProvider).valueOrNull ?? const <Pet>[];
      final names = pets.map((p) => p.name).toList();
      final QuickAddDraft? parsed;
      if (!ref.read(aiConfigProvider).isReady) {
        parsed = QuickAddLocalParser.parse(text, names);
        if (parsed == null) {
          setState(
            () => _error = '这句话没认出来。本地模式支持：疫苗 / 驱虫 / 体重 / '
                '就诊 / 美容 / 游玩 / 生日 / 花费，加上「昨天 / N天前」等时间词更准',
          );
          return;
        }
      } else {
        parsed = await ref.read(aiServiceProvider).quickAdd(text, names);
      }
      HapticFeedback.lightImpact();
      setState(() {
        _draft = parsed;
        _selectedPetId = _resolveInitialPetId(parsed!, pets);
        _alsoCreateMedicalExpense =
            parsed.kind == QuickAddKind.health && (parsed.amountYuan ?? 0) > 0;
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
    final draft = _draft;
    if (draft == null || _saving) return;
    final pets = ref.read(petsProvider).valueOrNull ?? const <Pet>[];
    Pet? pet;
    for (final p in pets) {
      if (p.id == _selectedPetId) {
        pet = p;
        break;
      }
    }
    pet ??= ref.read(currentPetProvider) ?? pets.firstOrNull;
    if (pet == null) {
      showAutoToast(context, '请先添加宠物');
      return;
    }
    if (!await ensureWritable(ref, context, pet.id)) return;
    if (!mounted) return;

    setState(() => _saving = true);
    try {
      switch (draft.kind) {
        case QuickAddKind.health:
          final recordId = _uuid.v4();
          await ref
              .read(healthRepoProvider)
              .upsert(_draftToHealthRecord(draft, pet.id, id: recordId));
          final amountYuan = draft.amountYuan ?? 0;
          if (_alsoCreateMedicalExpense && amountYuan > 0) {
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
          await rescheduleDailyDigest(ref.read);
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
      await autoPushIfNeeded(ref, pet.id);
      HapticFeedback.mediumImpact();
      if (mounted) {
        showAutoToast(context, '已保存 ✅');
        context.pop();
      }
    } catch (e) {
      if (mounted) showAutoToast(context, '保存失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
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
            config.isReady ? 'AI 会解析成结构化记录，确认后保存' : '自动识别类型、日期与金额，确认后保存',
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
              hintText: '例如：今天带豆豆打了狂犬疫苗花了200',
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
                      valueColor: AlwaysStoppedAnimation(Colors.white),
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
          if (_draft != null) ...[
            const SizedBox(height: 18),
            _DraftCard(
              draft: _draft!,
              pets: pets,
              selectedPetId: _selectedPetId,
              onSelectPet: (id) => setState(() => _selectedPetId = id),
              alsoCreateMedicalExpense: _alsoCreateMedicalExpense,
              onToggleLinkedExpense: (v) =>
                  setState(() => _alsoCreateMedicalExpense = v),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed:
                        _saving ? null : () => setState(() => _draft = null),
                    child: const Text('不对，重新说'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _saving ? null : _confirm,
                    child: Text(_saving ? '保存中…' : '确认保存'),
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

/// 解析结果预览卡。
class _DraftCard extends StatelessWidget {
  const _DraftCard({
    required this.draft,
    required this.pets,
    required this.selectedPetId,
    required this.onSelectPet,
    required this.alsoCreateMedicalExpense,
    required this.onToggleLinkedExpense,
  });

  final QuickAddDraft draft;
  final List<Pet> pets;
  final String? selectedPetId;
  final ValueChanged<String> onSelectPet;
  final bool alsoCreateMedicalExpense;
  final ValueChanged<bool> onToggleLinkedExpense;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (String kindLabel, Color kindColor) = switch (draft.kind) {
      QuickAddKind.health => ('健康记录', p.success),
      QuickAddKind.expense => ('消费', p.goldText),
      QuickAddKind.moment => ('时刻', p.accentText),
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
                TypeChip(kindLabel, color: kindColor),
                const SizedBox(width: 8),
                Text(
                  Fmt.dateCn(draft.date),
                  style: AppTheme.footnote(p.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              draft.title.isEmpty ? '（未命名）' : draft.title,
              style: AppTheme.cardTitle(p.textPrimary),
            ),
            const SizedBox(height: 8),
            if (draft.kind == QuickAddKind.health) ...[
              InfoRow('类型', draft.healthType.label),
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
            if (draft.kind == QuickAddKind.expense) ...[
              InfoRow('分类', draft.expenseCategory.label),
              if (draft.amountYuan != null)
                InfoRow('金额', Money.format((draft.amountYuan! * 100).round())),
            ],
            if (draft.kind == QuickAddKind.moment) ...[
              InfoRow('类型', draft.momentType.label),
              if (draft.location.isNotEmpty) InfoRow('地点', draft.location),
            ],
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
