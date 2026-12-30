import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/breeds.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/utils/money.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/meal_plan.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/diet_calculator.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/tick_ruler.dart';
import '../diet/diet_page.dart' show dietPlansProvider;
import '../home/home_page.dart' show dailyWaterGoal;
import '../home/today_plan.dart' show splitMealName;

enum RecordKind {
  weight('体重'),
  expense('花费'),
  water('饮水'),
  meal('喂食'),
  symptom('不舒服'),
  photo('照片');

  const RecordKind(this.label);

  final String label;

  static RecordKind fromName(String? name) =>
      values.where((k) => k.name == name).firstOrNull ?? weight;
}

/// 记一笔：选一类、拨一个数、按一下。细节留给「填更多」。
class RecordPage extends ConsumerStatefulWidget {
  const RecordPage({super.key, this.initial = RecordKind.weight});

  final RecordKind initial;

  @override
  ConsumerState<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends ConsumerState<RecordPage> {
  static const _uuid = Uuid();
  static const _symptoms = [
    '呕吐',
    '软便/腹泻',
    '精神萎靡',
    '食欲下降',
    '打喷嚏/咳嗽',
    '皮肤抓挠',
    '眼鼻分泌物',
    '排尿异常',
  ];
  static const _severities = ['轻度观察', '明显异常', '持续加重'];

  late RecordKind _kind = widget.initial;
  final _amount = TextEditingController();
  final _sentence = TextEditingController();
  final _amountFocus = FocusNode();

  double? _weight;
  String? _weightPetId;
  int _water = 50;
  ExpenseCategory _category = ExpenseCategory.food;
  final Set<int> _meals = {};
  final Set<String> _symptomTags = {};
  String _severity = _severities.first;
  DateTime _date = DateTime.now();
  bool _saving = false;

  /// 还差什么没填：写在保存按钮上方，不用会挡住按钮的提示条。
  String? _problem;

  @override
  void initState() {
    super.initState();
    // 上一笔的提示条会盖住保存按钮，先收起来。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      if (_kind == RecordKind.expense) _amountFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _sentence.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  DateTime get _day => DateTime(_date.year, _date.month, _date.day);

  bool get _isToday {
    final n = DateTime.now();
    return _day == DateTime(n.year, n.month, n.day);
  }

  /// 每日照护只保留 30 天，更早的日期记了也留不住。
  bool get _isDailyCare =>
      _kind == RecordKind.water || _kind == RecordKind.meal;

  void _pick(RecordKind k) {
    if (k == _kind) return;
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _kind = k;
      _problem = null;
      if (_isDailyCare && DateTime.now().difference(_day).inDays > 29) {
        _date = DateTime.now();
      }
    });
    if (k == RecordKind.expense) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _amountFocus.requestFocus();
      });
    }
  }

  double _startWeight(Pet pet, List<HealthRecord> records) {
    final breed = findBreed(pet.breed, pet.species);
    final v =
        HealthCalculator.latestWeight(records)?.value ??
        pet.targetWeight ??
        (breed == null
            ? (pet.species == PetSpecies.cat ? 4.2 : 8.5)
            : (breed.minKg + breed.maxKg) / 2);
    return ((v * 10).round() / 10).clamp(0.2, 120.0);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: _isDailyCare
          ? now.subtract(const Duration(days: 29))
          : DateTime(now.year - 20),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() {
        _date = picked;
        _meals.clear();
      });
    }
  }

  Future<void> _typeWeight(double current) async {
    final ctl = TextEditingController(text: _fmtKg(current));
    final v = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('输入体重'),
        content: UnitInput(
          controller: ctl,
          autofocus: true,
          label: '体重',
          unit: '公斤',
          hint: '如 5.25',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, double.tryParse(ctl.text.trim())),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (!mounted || v == null) return;
    if (v < 0.1 || v > 120) {
      showAutoToast(context, '体重要在 0.1 到 120 公斤之间');
      return;
    }
    setState(() => _weight = (v * 100).round() / 100);
  }

  static String _fmtKg(double v) =>
      v.toStringAsFixed((v * 10 - (v * 10).round()).abs() < 1e-6 ? 1 : 2);

  void _openFullForm() {
    final date = 'date=${DailyCareNotifier.dateKey(_day)}';
    switch (_kind) {
      case RecordKind.weight:
        final w = _weight;
        context.pushReplacement(
          '/health/record/new?$date${w == null ? '' : '&value=${_fmtKg(w)}'}',
          extra: 'weight',
        );
      case RecordKind.symptom:
        context.pushReplacement(
          Uri(
            path: '/health/record/new',
            queryParameters: {
              'date': DailyCareNotifier.dateKey(_day),
              'severity': _severity,
              if (_symptomTags.isNotEmpty) 'symptoms': _symptomTags.join('、'),
            },
          ).toString(),
          extra: 'symptom',
        );
      case RecordKind.expense:
        context.pushReplacement(
          '/expense/new?$date&category=${_category.name}'
          '&amount=${_amount.text.trim()}',
        );
      case RecordKind.water || RecordKind.meal:
        context.pushReplacement('/diet');
      case RecordKind.photo:
        context.pushReplacement('/moment/new?$date');
    }
  }

  Future<void> _addPhotos(Future<List<String>> Function() pick) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final paths = await pick();
      if (paths.isEmpty || !mounted) return;
      context.pushReplacement(
        '/moment/new?date=${DailyCareNotifier.dateKey(_day)}',
        extra: paths,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _sendSentence() {
    final text = _sentence.text.trim();
    if (text.isEmpty) return;
    context.pushReplacement('/ai/quick-add', extra: text);
  }

  Future<void> _save(Pet pet, List<PlanMeal> meals) async {
    if (_saving) return;
    final amount = _kind == RecordKind.expense
        ? Money.parse(_amount.text)
        : null;
    final problem = switch (_kind) {
      RecordKind.weight when (_weight ?? 0) < 0.1 => '先拨到它的体重',
      RecordKind.expense when amount == null || amount <= 0 => '先填花了多少钱',
      RecordKind.water when _water <= 0 => '先拨到喝了多少',
      RecordKind.meal when _meals.isEmpty => '先选喂了哪一餐',
      RecordKind.symptom when _symptomTags.isEmpty => '先选哪里不舒服',
      _ => null,
    };
    if (problem != null) {
      HapticFeedback.heavyImpact();
      setState(() => _problem = problem);
      if (_kind == RecordKind.expense) _amountFocus.requestFocus();
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      if (!await ensureWritable(ref, context, pet.id) || !mounted) return;
      // 撤销发生在本页关闭之后，不能再用本页的 ref。
      final read = ProviderScope.containerOf(context, listen: false).read;
      final id = _uuid.v4();
      final now = DateTime.now();
      final String said;
      final Future<void> Function() undo;

      switch (_kind) {
        case RecordKind.weight || RecordKind.symptom:
          final isWeight = _kind == RecordKind.weight;
          final repo = read(healthRepoProvider);
          await repo.upsert(
            HealthRecord(
              id: id,
              petId: pet.id,
              type: isWeight
                  ? HealthRecordType.weight
                  : HealthRecordType.symptom,
              date: _day,
              value: isWeight ? _weight : null,
              textValue: isWeight ? null : _severity,
              diagnosis: isWeight ? null : _symptomTags.join('、'),
              createdAt: now,
              updatedAt: now,
            ),
          );
          await _resync(read, pet);
          said = isWeight
              ? '记下了，${pet.name} ${_fmtKg(_weight!)} 公斤'
              : '记下了，${_symptomTags.join('、')}';
          undo = () async {
            await repo.delete(id);
            await _resync(read, pet);
          };
        case RecordKind.expense:
          final repo = read(expenseRepoProvider);
          await repo.upsert(
            Expense(
              id: id,
              petId: pet.id,
              category: _category,
              title: _category.label,
              amount: amount!,
              date: _day,
              createdAt: now,
              updatedAt: now,
            ),
          );
          said = '记下了，${_category.label} ${Money.format(amount)}';
          undo = () => repo.delete(id);
        case RecordKind.water:
          final ml = _water, day = _day;
          final care = read(dailyCareProvider.notifier);
          await care.addWater(pet.id, ml, day);
          said = '记下了，喝水 $ml 毫升';
          undo = () => care.addWater(pet.id, -ml, day);
        case RecordKind.meal:
          final picked = {..._meals}, day = _day;
          final care = read(dailyCareProvider.notifier);
          for (final i in picked) {
            if (!care.ofPet(pet.id, day).checkedMeals.contains(i)) {
              await care.toggleMeal(pet.id, i, day);
            }
          }
          said =
              '记下了，${[for (final i in picked) splitMealName(meals[i].name).$1].join('、')}喂过了';
          undo = () async {
            for (final i in picked) {
              if (care.ofPet(pet.id, day).checkedMeals.contains(i)) {
                await care.toggleMeal(pet.id, i, day);
              }
            }
          };
        case RecordKind.photo:
          return;
      }
      scheduleAutoSync(read, pet.id, delay: const Duration(seconds: 1));
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      showAutoToast(
        context,
        said,
        actionLabel: '撤销',
        onAction: () async {
          await undo();
          scheduleAutoSync(read, pet.id, delay: const Duration(seconds: 1));
        },
      );
      context.pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static Future<void> _resync(ProviderReader read, Pet pet) async {
    try {
      final s = read(appSettingsProvider);
      await NotificationService.syncPetReminders(
        pet,
        await read(healthRepoProvider).getByPet(pet.id),
        enabled: s.reminderEnabled,
        daysBefore: s.reminderDaysBefore,
      );
      await rescheduleDailyDigest(read);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pet = ref.watch(currentPetProvider);
    if (pet == null) {
      return PageScaffold(
        title: '记一笔',
        showBack: true,
        body: EmptyView(
          icon: PhosphorIconsRegular.pawPrint,
          title: '先添加一只宠物',
          action: FilledButton(
            onPressed: () => context.pushReplacement('/pet/new'),
            child: const Text('添加宠物'),
          ),
        ),
      );
    }
    final records = ref.watch(currentPetRecordsProvider);
    if (_weightPetId != pet.id) {
      _weightPetId = pet.id;
      _weight = null;
      _meals.clear();
    }
    // 记录还在读取时先不落定，读到上次体重后再从那里起步。
    if (_weight == null && ref.watch(healthRecordsProvider(pet.id)).hasValue) {
      _weight = _startWeight(pet, records);
    }
    final plan = DietCalculator.effectivePlan(
      ref.watch(dietPlansProvider(pet.id)).valueOrNull ?? const <MealPlan>[],
      _day,
    );
    final meals = plan?.meals ?? const <PlanMeal>[];
    final care =
        ref.watch(dailyCareProvider)[DailyCareNotifier.entryKey(
          pet.id,
          _day,
        )] ??
        const DailyCareDay();

    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        child: Column(
          children: [
            _TopBar(pet: pet),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                          child: _KindGrid(value: _kind, onPick: _pick),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: SoftCard(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            children: [
                              switch (_kind) {
                                RecordKind.weight => _weightBody(pet, records),
                                RecordKind.expense => _expenseBody(),
                                RecordKind.water => _waterBody(
                                  care,
                                  dailyWaterGoal(pet, plan, records),
                                ),
                                RecordKind.meal => _mealBody(meals, care),
                                RecordKind.symptom => _symptomBody(),
                                RecordKind.photo => _photoBody(),
                              },
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Column(
                            children: [
                              TextField(
                                controller: _sentence,
                                textInputAction: TextInputAction.send,
                                onSubmitted: (_) => _sendSentence(),
                                decoration: InputDecoration(
                                  labelText: '或者说一句话，自动分好类',
                                  hintText: '今天 5.3 公斤，顺便花 459 买粮',
                                  suffixIcon: IconButton(
                                    tooltip: '识别这句话',
                                    onPressed: _sendSentence,
                                    icon: Icon(
                                      PhosphorIconsBold.arrowRight,
                                      size: 20,
                                      color: p.accentText,
                                    ),
                                  ),
                                ),
                                style: AppTheme.body(p.textPrimary),
                              ),
                              const SizedBox(height: 4),
                              LineRow(
                                '疫苗、驱虫、就诊',
                                onTap: () => context.pushReplacement(
                                  '/health/record/new',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_problem != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  child: Text(
                    _problem!,
                    style: AppTheme.body(
                      p.danger,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(72, 56),
                    ),
                    onPressed: _pickDate,
                    child: Text(
                      _isToday ? '今天' : '${_date.month}月${_date.day}日',
                    ),
                  ),
                  if (_kind != RecordKind.photo) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                          textStyle: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        onPressed:
                            _saving ||
                                (_kind == RecordKind.meal && meals.isEmpty) ||
                                (_kind == RecordKind.weight && _weight == null)
                            ? null
                            : () => _save(pet, meals),
                        child: Text(_saving ? '保存中…' : '记下${_kind.label}'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _more(String label) =>
      TextButton(onPressed: _openFullForm, child: Text(label));

  Widget _weightBody(Pet pet, List<HealthRecord> records) {
    final w = _weight;
    if (w == null) return const SizedBox(height: 240);
    final last = HealthCalculator.latestWeight(records)?.value;
    final diff = last == null ? 0.0 : ((w - last) * 100).round() / 100;
    return Column(
      children: [
        _BigNumber(
          value: _fmtKg(w),
          unit: '公斤',
          semanticLabel: '${_fmtKg(w)} 公斤，点按输入精确数字',
          onTap: () => _typeWeight(w),
        ),
        _Hint(
          last == null
              ? '第一次记体重'
              : '上次 ${_fmtKg(last)}，'
                    '${diff == 0 ? '没有变化' : '${diff > 0 ? '重' : '轻'}了 ${_fmtKg(diff.abs())}'}',
        ),
        const SizedBox(height: 16),
        TickRuler(
          value: w,
          min: 0,
          max: 120,
          step: 0.1,
          majorEvery: 5,
          unit: '公斤',
          semanticLabel: '体重',
          onChanged: (v) => setState(() => _weight = v),
        ),
        _more('加备注或照片'),
      ],
    );
  }

  Widget _expenseBody() {
    final p = context.palette;
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            SizedBox(
              width: 220,
              child: TextField(
                controller: _amount,
                focusNode: _amountFocus,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(
                    RegExp(r'^\d{0,7}(\.\d{0,2})?'),
                  ),
                ],
                textAlign: TextAlign.center,
                style: AppTheme.displayNumber(p.accentIcon, size: 72),
                cursorWidth: 3,
                decoration: InputDecoration(
                  hintText: '0',
                  hintStyle: AppTheme.displayNumber(
                    p.textTertiary.withValues(alpha: 0.4),
                    size: 72,
                  ),
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                  border: UnderlineInputBorder(
                    borderSide: BorderSide(color: p.divider, width: 3),
                  ),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: p.divider, width: 3),
                  ),
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: p.accent, width: 3),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text('元', style: AppTheme.title(p.accentText)),
          ],
        ),
        const SizedBox(height: 20),
        _Chips(
          children: [
            for (final c in ExpenseCategory.values)
              SelectChip(
                c.label,
                selected: _category == c,
                onSelected: (_) => setState(() => _category = c),
              ),
          ],
        ),
        const SizedBox(height: 4),
        _more('加名称、备注或小票'),
      ],
    );
  }

  Widget _waterBody(DailyCareDay care, int goal) {
    final total = care.waterMl + _water;
    return Column(
      children: [
        _BigNumber(value: '$_water', unit: '毫升'),
        _Hint(
          '记完${_isToday ? '今天' : '这天'}共 $total'
          '${goal > 0 ? ' / $goal' : ''} 毫升',
        ),
        const SizedBox(height: 16),
        TickRuler(
          value: _water.toDouble(),
          min: 0,
          max: 2000,
          step: 10,
          majorEvery: 5,
          unit: '毫升',
          semanticLabel: '饮水量',
          onChanged: (v) => setState(() => _water = v.round()),
        ),
      ],
    );
  }

  Widget _mealBody(List<PlanMeal> meals, DailyCareDay care) {
    if (meals.isEmpty) {
      return Column(
        children: [
          const _Hint('还没有饮食计划，排好后可以按餐打卡'),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => context.pushReplacement('/diet'),
            child: const Text('去安排饮食'),
          ),
        ],
      );
    }
    return Column(
      children: [
        for (var i = 0; i < meals.length; i++)
          _MealRow(
            meal: meals[i],
            fed: care.checkedMeals.contains(i),
            selected: _meals.contains(i),
            onTap: () {
              HapticFeedback.selectionClick();
              setState(
                () => _meals.contains(i) ? _meals.remove(i) : _meals.add(i),
              );
            },
          ),
        _more('改饮食计划'),
      ],
    );
  }

  Widget _symptomBody() => Column(
    children: [
      _Chips(
        children: [
          for (final s in _symptoms)
            SelectChip(
              s,
              selected: _symptomTags.contains(s),
              onSelected: (_) => setState(
                () => _symptomTags.contains(s)
                    ? _symptomTags.remove(s)
                    : _symptomTags.add(s),
              ),
            ),
        ],
      ),
      const SizedBox(height: 20),
      _Chips(
        children: [
          for (final s in _severities)
            SelectChip(
              s,
              selected: _severity == s,
              onSelected: (_) => setState(() => _severity = s),
            ),
        ],
      ),
      const SizedBox(height: 4),
      _more('写详细一点，或加照片'),
    ],
  );

  Widget _photoBody() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Column(
      children: [
        const _Hint('选好照片后，下一步写标题和地点'),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _PhotoButton(
                icon: PhosphorIconsRegular.images,
                label: '从相册选',
                onTap: () => _addPhotos(ImageStore.pickFromGallery),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _PhotoButton(
                icon: PhosphorIconsRegular.camera,
                label: '拍一张',
                onTap: () => _addPhotos(() async {
                  final path = await ImageStore.pickFromCamera();
                  return [if (path != null) path];
                }),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        _more('不选照片，只写文字'),
      ],
    ),
  );
}

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.pet});

  final Pet pet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final many = pets.length > 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 12, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: '关闭',
            onPressed: () => context.pop(),
            icon: Icon(PhosphorIconsBold.x, size: 22, color: p.textPrimary),
          ),
          const Spacer(),
          Semantics(
            button: many,
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: many
                  ? () => showPetPickerSheet(
                      context,
                      currentId: pet.id,
                      pets: pets,
                      onSelect: (id) =>
                          ref.read(currentPetIdProvider.notifier).select(id),
                    )
                  : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PetTag(pet, size: 36),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 170),
                      child: Text(
                        '记到${pet.name}名下',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.cardTitle(
                          p.textPrimary,
                        ).copyWith(fontSize: 15),
                      ),
                    ),
                    if (many) ...[
                      const SizedBox(width: 4),
                      Icon(
                        PhosphorIconsBold.caretDown,
                        size: 14,
                        color: p.textSecondary,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KindGrid extends StatelessWidget {
  const _KindGrid({required this.value, required this.onPick});

  final RecordKind value;
  final ValueChanged<RecordKind> onPick;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget cell(RecordKind k) {
      final on = k == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: Material(
            color: on ? p.buttonBg : p.surface,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onPick(k),
              child: Container(
                constraints: const BoxConstraints(minHeight: 72),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      switch (k) {
                        RecordKind.weight => PhosphorIconsFill.scales,
                        RecordKind.expense => PhosphorIconsFill.wallet,
                        RecordKind.water => PhosphorIconsFill.drop,
                        RecordKind.meal => PhosphorIconsFill.bowlFood,
                        RecordKind.symptom => PhosphorIconsFill.thermometer,
                        RecordKind.photo => PhosphorIconsFill.camera,
                      },
                      size: 26,
                      color: on ? AppTheme.onFill : p.accentIcon,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      k.label,
                      style: AppTheme.cardTitle(
                        on ? AppTheme.onFill : p.textPrimary,
                      ).copyWith(fontSize: 15),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    const kinds = RecordKind.values;
    return Column(
      children: [
        for (var r = 0; r < 2; r++) ...[
          if (r > 0) const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                cell(kinds[r * 3 + i]),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class _BigNumber extends StatelessWidget {
  const _BigNumber({
    required this.value,
    required this.unit,
    this.onTap,
    this.semanticLabel,
  });

  final String value;
  final String unit;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: onTap != null,
      onTap: onTap,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              value,
              // 本身已经足够大，不再随系统字号放大。
              textScaler: TextScaler.noScaling,
              style: AppTheme.displayNumber(p.accentIcon, size: 104),
            ),
            const SizedBox(width: 6),
            Text(unit, style: AppTheme.title(p.accentText)),
          ],
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: AppTheme.body(context.palette.textSecondary),
    ),
  );
}

class _Chips extends StatelessWidget {
  const _Chips({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: children,
    ),
  );
}

class _MealRow extends StatelessWidget {
  const _MealRow({
    required this.meal,
    required this.fed,
    required this.selected,
    required this.onTap,
  });

  final PlanMeal meal;
  final bool fed;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      checked: fed || selected,
      child: InkWell(
        onTap: fed ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 52),
                child: Text(
                  meal.time,
                  style: AppTheme.bigNumber(p.textSecondary, size: 18),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  meal.name,
                  style: AppTheme.cardTitle(
                    fed ? p.textSecondary : p.textPrimary,
                  ),
                ),
              ),
              if (fed)
                Text('喂过了', style: AppTheme.subhead(p.textSecondary))
              else
                Icon(
                  selected
                      ? PhosphorIconsFill.checkCircle
                      : PhosphorIconsDuotone.circle,
                  size: 30,
                  color: selected ? p.accent : p.textTertiary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoButton extends StatelessWidget {
  const _PhotoButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.surfaceAlt,
      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 132),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 34, color: p.accentIcon),
              const SizedBox(height: 8),
              Text(label, style: AppTheme.cardTitle(p.textPrimary)),
            ],
          ),
        ),
      ),
    );
  }
}
